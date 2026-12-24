import 'dart:io';
import 'dart:typed_data';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

/// Compile-time flag indicating this build includes the Google Drive transport.
const bool kGoogleDriveSupportedBuild = true;

class DriveAccount {
  final String email;
  final String? displayName;

  const DriveAccount({
    required this.email,
    this.displayName,
  });
}

class DriveFileSummary {
  final String id;
  final String name;
  final String? md5Checksum;
  final DateTime? modifiedTime;
  final int? sizeBytes;

  const DriveFileSummary({
    required this.id,
    required this.name,
    this.md5Checksum,
    this.modifiedTime,
    this.sizeBytes,
  });
}

abstract interface class DriveApiSession {
  Future<List<DriveFileSummary>> listPortfolioFiles();
  Future<DriveFileSummary> getFileMetadata(String fileId, {String fallbackName = ''});
  Future<(DriveFileSummary, Uint8List)> downloadFile(
    String fileId, {
    int maxBytes = GoogleDriveTransport.maxDownloadBytes,
  });
  Future<DriveFileSummary> uploadNewFile(String fileName, Uint8List bytes);
  Future<DriveFileSummary> updateExistingFile(String fileId, Uint8List bytes);
  void close();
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

class _GoogleDriveApiSession implements DriveApiSession {
  final _GoogleAuthClient _authClient;
  final drive.DriveApi _api;

  _GoogleDriveApiSession(this._authClient, this._api);

  @override
  Future<List<DriveFileSummary>> listPortfolioFiles() async {
    final res = await _api.files.list(
      q: "trashed = false and (name contains '.portfolio' or name contains '.xml')",
      $fields: 'files(id, name, md5Checksum, modifiedTime, size)',
      orderBy: 'modifiedTime desc',
      pageSize: 50,
    );

    final files = res.files ?? const <drive.File>[];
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
  }

  @override
  Future<DriveFileSummary> getFileMetadata(String fileId, {String fallbackName = ''}) async {
    final remoteMeta = await _api.files.get(
      fileId,
      $fields: 'id, name, md5Checksum, modifiedTime, size',
    ) as drive.File;

    return DriveFileSummary(
      id: remoteMeta.id ?? fileId,
      name: remoteMeta.name ?? fallbackName,
      md5Checksum: remoteMeta.md5Checksum,
      modifiedTime: remoteMeta.modifiedTime,
      sizeBytes: int.tryParse(remoteMeta.size ?? ''),
    );
  }

  @override
  Future<(DriveFileSummary, Uint8List)> downloadFile(
    String fileId, {
    int maxBytes = GoogleDriveTransport.maxDownloadBytes,
  }) async {
    final meta = await _api.files.get(
      fileId,
      $fields: 'id, name, md5Checksum, modifiedTime, size',
    ) as drive.File;

    final declaredSize = int.tryParse(meta.size ?? '');
    if (declaredSize != null && declaredSize > maxBytes) {
      throw const FormatException('Sécurité : fichier Google Drive supérieur à 100 Mo refusé.');
    }

    final media = await _api.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;

    final builder = BytesBuilder(copy: false);
    int received = 0;
    await for (final chunk in media.stream) {
      received += chunk.length;
      if (received > maxBytes) {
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

  @override
  Future<DriveFileSummary> uploadNewFile(String fileName, Uint8List bytes) async {
    final file = drive.File()..name = fileName;
    final media = drive.Media(Stream.value(bytes), bytes.length);
    final res = await _api.files.create(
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

  @override
  Future<DriveFileSummary> updateExistingFile(String fileId, Uint8List bytes) async {
    final media = drive.Media(Stream.value(bytes), bytes.length);
    final res = await _api.files.update(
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

  @override
  void close() {
    _authClient.close();
  }
}

class GoogleDriveTransport {
  static const int maxDownloadBytes = 100 * 1024 * 1024; // 100 MB safety cap

  late final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: [drive.DriveApi.driveScope],
  );

  GoogleSignInAccount? _currentUser;

  DriveAccount? get currentUser {
    final u = _currentUser;
    if (u == null) return null;
    return DriveAccount(email: u.email, displayName: u.displayName);
  }

  bool get isSignedIn => _currentUser != null;

  bool get isPlatformSupported => Platform.isAndroid || Platform.isIOS;

  Future<DriveAccount?> signIn({bool silent = false}) async {
    if (!isPlatformSupported) return null;
    try {
      _currentUser =
          silent ? await _googleSignIn.signInSilently() : await _googleSignIn.signIn();
      return currentUser;
    } catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    if (!isPlatformSupported) return;
    await _googleSignIn.signOut();
    _currentUser = null;
  }

  Future<DriveApiSession?> openSession() async {
    if (!isPlatformSupported) return null;
    var user = _currentUser;
    if (user == null) {
      await signIn(silent: true);
      user = _currentUser;
    }
    if (user == null) return null;
    final headers = await user.authHeaders;
    final client = _GoogleAuthClient(headers);
    return _GoogleDriveApiSession(client, drive.DriveApi(client));
  }
}
