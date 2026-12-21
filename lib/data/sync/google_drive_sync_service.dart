import 'dart:io';
import 'dart:typed_data';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import '../storage/portfolio_storage.dart';

class DriveFileSummary {
  final String id;
  final String name;
  final String? md5Checksum;
  final DateTime? modifiedTime;
  final int? sizeBytes;

  DriveFileSummary({
    required this.id,
    required this.name,
    this.md5Checksum,
    this.modifiedTime,
    this.sizeBytes,
  });
}

enum SyncStatus {
  upToDate,
  uploaded,
  downloaded,
  conflict,
  notConnected,
  error,
}

class SyncResult {
  final SyncStatus status;
  final String message;
  final DriveFileSummary? remoteInfo;
  final Uint8List? downloadedBytes;

  SyncResult({
    required this.status,
    required this.message,
    this.remoteInfo,
    this.downloadedBytes,
  });
}

class _GoogleAuthClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _inner = http.Client();

  _GoogleAuthClient(this._headers);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}

/// Google Drive v3 synchronization service with MD5 & modifiedTime conflict detection.
class GoogleDriveSyncService {
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: [drive.DriveApi.driveScope],
  );

  GoogleSignInAccount? _currentUser;

  GoogleSignInAccount? get currentUser => _currentUser;
  bool get isSignedIn => _currentUser != null;

  bool get isPlatformSupported => Platform.isAndroid || Platform.isIOS;

  Future<GoogleSignInAccount?> signIn({bool silent = false}) async {
    if (!isPlatformSupported) return null;
    try {
      _currentUser =
          silent ? await _googleSignIn.signInSilently() : await _googleSignIn.signIn();
      return _currentUser;
    } catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    if (!isPlatformSupported) return;
    await _googleSignIn.signOut();
    _currentUser = null;
  }

  Future<(_GoogleAuthClient, drive.DriveApi)?> _openApi() async {
    final user = _currentUser ?? await signIn(silent: true);
    if (user == null) return null;
    final headers = await user.authHeaders;
    final client = _GoogleAuthClient(headers);
    return (client, drive.DriveApi(client));
  }

  /// Lists all `.portfolio` and `.xml` files stored on the user's Google Drive.
  Future<List<DriveFileSummary>> listPortfolioFiles() async {
    final session = await _openApi();
    if (session == null) return [];
    final (authClient, api) = session;
    try {
      final res = await api.files.list(
        q: "trashed = false and (name contains '.portfolio' or name contains '.xml')",
        $fields: 'files(id, name, md5Checksum, modifiedTime, size)',
        orderBy: 'modifiedTime desc',
        pageSize: 50,
      );

      final files = res.files ?? [];
      return files
          .where((f) => f.id != null && f.name != null)
          .map(
            (f) => DriveFileSummary(
              id: f.id!,
              name: f.name!,
              md5Checksum: f.md5Checksum,
              modifiedTime: f.modifiedTime,
              sizeBytes: int.tryParse(f.size ?? ''),
            ),
          )
          .toList();
    } finally {
      authClient.close();
    }
  }

  Future<(DriveFileSummary, Uint8List)> downloadFile(String fileId) async {
    final session = await _openApi();
    if (session == null) {
      throw StateError('Not connected to Google Drive');
    }
    final (authClient, api) = session;
    try {
      return await _downloadFileWithApi(api, fileId);
    } finally {
      authClient.close();
    }
  }

  static const int maxDownloadBytes = 100 * 1024 * 1024; // 100 MB safety cap

  Future<(DriveFileSummary, Uint8List)> _downloadFileWithApi(
    drive.DriveApi api,
    String fileId,
  ) async {
    final meta = await api.files.get(
      fileId,
      $fields: 'id, name, md5Checksum, modifiedTime, size',
    ) as drive.File;

    final declaredSize = int.tryParse(meta.size ?? '');
    if (declaredSize != null && declaredSize > maxDownloadBytes) {
      throw const FormatException('Sécurité : fichier Google Drive supérieur à 100 Mo refusé.');
    }

    final media = await api.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;

    final builder = BytesBuilder(copy: false);
    int received = 0;
    await for (final chunk in media.stream) {
      received += chunk.length;
      if (received > maxDownloadBytes) {
        throw const FormatException('Sécurité : téléchargement Google Drive limité à 100 Mo.');
      }
      builder.add(chunk);
    }
    final bytes = builder.toBytes();

    final summary = DriveFileSummary(
      id: meta.id ?? fileId,
      name: meta.name ?? 'portfolio.portfolio',
      md5Checksum: meta.md5Checksum,
      modifiedTime: meta.modifiedTime,
      sizeBytes: bytes.length,
    );
    return (summary, bytes);
  }

  /// Smart bidirectional sync with MD5/modifiedTime conflict detection.
  Future<SyncResult> syncEntry(
    PortfolioFileEntry entry, {
    required String localMd5,
    bool forceOverwriteRemote = false,
  }) async {
    if (!isPlatformSupported) {
      return SyncResult(
        status: SyncStatus.notConnected,
        message: 'Google Sign-In natif est disponible sur Android & iOS (utilisez l\'import/export local sur Linux).',
      );
    }

    final session = await _openApi();
    if (session == null) {
      return SyncResult(
        status: SyncStatus.notConnected,
        message: 'Veuillez vous connecter à Google Drive.',
      );
    }
    final (authClient, api) = session;
    try {
      final localBytes = await File(entry.localPath).readAsBytes();

      // Case 1: New file never uploaded to Drive -> upload & link (avoid double .portfolio.portfolio)
      if (entry.driveFileId == null) {
        final targetName = entry.name.toLowerCase().endsWith('.portfolio') ||
                entry.name.toLowerCase().endsWith('.xml')
            ? entry.name
            : '${entry.name}.portfolio';
        final created = await _uploadNewFile(api, targetName, localBytes);
        return SyncResult(
          status: SyncStatus.uploaded,
          message: 'Fichier envoyé sur Google Drive (${created.name}).',
          remoteInfo: created,
        );
      }

      // Case 2: Linked file -> fetch remote metadata first
      final remoteMeta = await api.files.get(
        entry.driveFileId!,
        $fields: 'id, name, md5Checksum, modifiedTime, size',
      ) as drive.File;

      final remoteSummary = DriveFileSummary(
        id: remoteMeta.id ?? entry.driveFileId!,
        name: remoteMeta.name ?? entry.name,
        md5Checksum: remoteMeta.md5Checksum,
        modifiedTime: remoteMeta.modifiedTime,
        sizeBytes: int.tryParse(remoteMeta.size ?? ''),
      );

      final remoteChanged =
          entry.lastSyncedMd5 != null && remoteSummary.md5Checksum != entry.lastSyncedMd5;
      final localChanged = entry.hasUnsyncedChanges ||
          (entry.lastSyncedMd5 != null && localMd5 != entry.lastSyncedMd5);

      if (!remoteChanged && !localChanged) {
        return SyncResult(
          status: SyncStatus.upToDate,
          message: 'Déjà à jour avec Google Drive.',
          remoteInfo: remoteSummary,
        );
      }

      if (remoteChanged && localChanged && !forceOverwriteRemote) {
        return SyncResult(
          status: SyncStatus.conflict,
          message:
              'Conflit détecté : le fichier a été modifié à la fois sur PC (Google Drive) et sur ce téléphone.',
          remoteInfo: remoteSummary,
        );
      }

      if (remoteChanged && !localChanged) {
        final (summary, bytes) = await _downloadFileWithApi(api, entry.driveFileId!);
        return SyncResult(
          status: SyncStatus.downloaded,
          message: 'Version plus récente téléchargée depuis Google Drive.',
          remoteInfo: summary,
          downloadedBytes: bytes,
        );
      }

      // Upload local version to existing Drive file
      final updated = await _updateExistingFile(api, entry.driveFileId!, localBytes);
      return SyncResult(
        status: SyncStatus.uploaded,
        message: 'Modifications enregistrées sur Google Drive.',
        remoteInfo: updated,
      );
    } finally {
      authClient.close();
    }
  }

  Future<DriveFileSummary> saveAsNewCopyOnDrive(String name, Uint8List bytes) async {
    final session = await _openApi();
    if (session == null) throw StateError('Not signed in');
    final (authClient, api) = session;
    try {
      return await _uploadNewFile(api, name, bytes);
    } finally {
      authClient.close();
    }
  }

  Future<DriveFileSummary> _uploadNewFile(
    drive.DriveApi api,
    String fileName,
    Uint8List bytes,
  ) async {
    final file = drive.File()..name = fileName;
    final media = drive.Media(Stream.value(bytes), bytes.length);
    final res = await api.files.create(
      file,
      uploadMedia: media,
      $fields: 'id, name, md5Checksum, modifiedTime, size',
    );
    return DriveFileSummary(
      id: res.id!,
      name: res.name ?? fileName,
      md5Checksum: res.md5Checksum,
      modifiedTime: res.modifiedTime,
      sizeBytes: bytes.length,
    );
  }

  Future<DriveFileSummary> _updateExistingFile(
    drive.DriveApi api,
    String fileId,
    Uint8List bytes,
  ) async {
    final media = drive.Media(Stream.value(bytes), bytes.length);
    final res = await api.files.update(
      drive.File(),
      fileId,
      uploadMedia: media,
      $fields: 'id, name, md5Checksum, modifiedTime, size',
    );
    return DriveFileSummary(
      id: res.id ?? fileId,
      name: res.name ?? '',
      md5Checksum: res.md5Checksum,
      modifiedTime: res.modifiedTime,
      sizeBytes: bytes.length,
    );
  }
}
