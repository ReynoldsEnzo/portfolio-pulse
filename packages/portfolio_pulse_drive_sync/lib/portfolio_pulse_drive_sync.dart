import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

/// Compile-time flag indicating this build includes the Google Drive transport.
const bool kGoogleDriveSupportedBuild = true;

class DrivePreconditionFailedException implements Exception {
  final String message;

  const DrivePreconditionFailedException([
    this.message = 'Google Drive precondition failed (HTTP 412): remote file changed concurrently.',
  ]);

  @override
  String toString() => message;
}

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
  final String? etag;
  final String? version;

  const DriveFileSummary({
    required this.id,
    required this.name,
    this.md5Checksum,
    this.modifiedTime,
    this.sizeBytes,
    this.etag,
    this.version,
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
  Future<DriveFileSummary> updateExistingFile(
    String fileId,
    Uint8List bytes, {
    String? ifMatchEtag,
    String? expectedMd5,
    String? expectedVersion,
  });
  void close();
}

class _GoogleAuthClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _inner;

  _GoogleAuthClient(this._headers, [http.Client? inner]) : _inner = inner ?? http.Client();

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

/// Lightweight per-request wrapper that injects conditional headers (e.g. `If-Match`)
/// and records the response `ETag` without owning the underlying client's lifecycle.
class _HeaderInterceptClient extends http.BaseClient {
  final http.Client _inner;
  final Map<String, String> _extraHeaders;
  String? lastResponseEtag;

  _HeaderInterceptClient(this._inner, {Map<String, String> extraHeaders = const {}})
      : _extraHeaders = extraHeaders;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_extraHeaders.isNotEmpty) {
      request.headers.addAll(_extraHeaders);
    }
    final res = await _inner.send(request);
    final etag = res.headers['etag'];
    if (etag != null && etag.isNotEmpty) {
      lastResponseEtag = etag;
    }
    return res;
  }
}

bool _isStrongEtag(String? etag) {
  final t = etag?.trim();
  return t != null && t.isNotEmpty && !t.startsWith('W/') && !t.startsWith('w/');
}

bool _etagsMatchWeak(String a, String b) {
  String opaque(String raw) {
    final t = raw.trim();
    return (t.startsWith('W/') || t.startsWith('w/')) ? t.substring(2).trim() : t;
  }

  return opaque(a) == opaque(b);
}

class _GoogleDriveApiSession implements DriveApiSession {
  final http.Client _authClient;
  final drive.DriveApi _api;
  final Duration _requestTimeout;
  final Duration _streamChunkTimeout;
  final Duration _totalTransferTimeout;

  _GoogleDriveApiSession(
    this._authClient,
    this._api, {
    Duration requestTimeout = GoogleDriveTransport.defaultRequestTimeout,
    Duration streamChunkTimeout = GoogleDriveTransport.defaultStreamChunkTimeout,
    Duration totalTransferTimeout = GoogleDriveTransport.defaultTotalTransferTimeout,
  })  : _requestTimeout = requestTimeout,
        _streamChunkTimeout = streamChunkTimeout,
        _totalTransferTimeout = totalTransferTimeout;

  @override
  Future<List<DriveFileSummary>> listPortfolioFiles() async {
    const int maxPages = 20;
    final summaries = <DriveFileSummary>[];
    final seenIds = <String>{};
    String? pageToken;
    int pagesFetched = 0;

    do {
      final res = await _api.files
          .list(
            q: "trashed = false and mimeType != 'application/vnd.google-apps.folder' "
                "and (name contains '.portfolio' or name contains '.xml')",
            $fields: 'nextPageToken, files(id, name, md5Checksum, modifiedTime, size, version)',
            orderBy: 'modifiedTime desc',
            pageSize: 100,
            pageToken: pageToken,
          )
          .timeout(_requestTimeout);

      final files = res.files ?? const <drive.File>[];
      for (final f in files) {
        final id = f.id;
        final name = f.name;
        if (id == null || name == null || !seenIds.add(id)) continue;
        summaries.add(
          DriveFileSummary(
            id: id,
            name: name,
            md5Checksum: f.md5Checksum,
            modifiedTime: f.modifiedTime,
            sizeBytes: int.tryParse(f.size ?? ''),
            version: f.version,
          ),
        );
      }
      pageToken = res.nextPageToken;
      pagesFetched++;
    } while (pageToken != null && pageToken.isNotEmpty && pagesFetched < maxPages);

    return summaries;
  }

  @override
  Future<DriveFileSummary> getFileMetadata(String fileId, {String fallbackName = ''}) async {
    final capture = _HeaderInterceptClient(_authClient);
    final api = drive.DriveApi(capture);
    final remoteMeta = await api.files
        .get(
          fileId,
          $fields: 'id, name, md5Checksum, modifiedTime, size, version',
        )
        .timeout(_requestTimeout) as drive.File;

    return DriveFileSummary(
      id: remoteMeta.id ?? fileId,
      name: remoteMeta.name ?? fallbackName,
      md5Checksum: remoteMeta.md5Checksum,
      modifiedTime: remoteMeta.modifiedTime,
      sizeBytes: int.tryParse(remoteMeta.size ?? ''),
      etag: capture.lastResponseEtag,
      version: remoteMeta.version,
    );
  }

  @override
  Future<(DriveFileSummary, Uint8List)> downloadFile(
    String fileId, {
    int maxBytes = GoogleDriveTransport.maxDownloadBytes,
  }) async {
    const maxAttempts = 3;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      final metaCapture = _HeaderInterceptClient(_authClient);
      final metaApi = drive.DriveApi(metaCapture);
      final meta = await metaApi.files
          .get(
            fileId,
            $fields: 'id, name, md5Checksum, modifiedTime, size, version',
          )
          .timeout(_requestTimeout) as drive.File;

      final declaredSize = int.tryParse(meta.size ?? '');
      if (declaredSize != null && declaredSize > maxBytes) {
        throw const FormatException('Sécurité : fichier Google Drive supérieur à 100 Mo refusé.');
      }

      // Google Drive API v3 JSON metadata projections (?fields=...) and binary
      // streams (?alt=media) are distinct representations whose ETags need not
      // match (and media responses may emit weak ETags or omit them entirely).
      // Do NOT send the metadata ETag as If-Match on ?alt=media or compare
      // cross-representation ETags; verify content integrity via md5Checksum
      // (with size/post-metadata verification when md5Checksum is absent).
      final metaEtag = metaCapture.lastResponseEtag;
      final media = await _api.files
          .get(
            fileId,
            downloadOptions: drive.DownloadOptions.fullMedia,
          )
          .timeout(_requestTimeout) as drive.Media;

      final bytes = await GoogleDriveTransport.readBoundedStream(
        media.stream,
        maxBytes: maxBytes,
        chunkTimeout: _streamChunkTimeout,
        totalTimeout: _totalTransferTimeout,
      );

      final expectedMd5 = meta.md5Checksum?.trim().toLowerCase();
      final hasExpectedMd5 = expectedMd5 != null && expectedMd5.isNotEmpty;
      final sizeSkew = declaredSize != null && bytes.length != declaredSize;
      final md5Skew = hasExpectedMd5 &&
          md5.convert(bytes).toString().toLowerCase() != expectedMd5;

      bool postMetaSkew = false;
      if (!hasExpectedMd5 && !sizeSkew) {
        final postMeta = await _api.files
            .get(
              fileId,
              $fields: 'id, name, md5Checksum, modifiedTime, size, version',
            )
            .timeout(_requestTimeout) as drive.File;
        final postMd5 = postMeta.md5Checksum?.trim().toLowerCase();
        postMetaSkew = postMeta.version != meta.version ||
            postMeta.modifiedTime != meta.modifiedTime ||
            postMeta.size != meta.size ||
            (postMd5 != null && postMd5.isNotEmpty);
      }

      if (sizeSkew || md5Skew || postMetaSkew) {
        if (attempt < maxAttempts - 1) continue;
        throw const DrivePreconditionFailedException(
          'Google Drive file changed concurrently during download (metadata/content mismatch).',
        );
      }

      final summary = DriveFileSummary(
        id: meta.id ?? fileId,
        name: meta.name ?? 'portfolio.portfolio',
        md5Checksum: meta.md5Checksum,
        modifiedTime: meta.modifiedTime,
        sizeBytes: bytes.length,
        etag: metaEtag,
        version: meta.version,
      );
      return (summary, bytes);
    }

    throw const DrivePreconditionFailedException(
      'Google Drive file changed concurrently during download.',
    );
  }

  @override
  Future<DriveFileSummary> uploadNewFile(String fileName, Uint8List bytes) async {
    final capture = _HeaderInterceptClient(_authClient);
    final api = drive.DriveApi(capture);
    final file = drive.File()..name = fileName;
    final media = drive.Media(Stream.value(bytes), bytes.length);
    final res = await api.files
        .create(
          file,
          uploadMedia: media,
          $fields: 'id, name, md5Checksum, modifiedTime, size, version',
        )
        .timeout(_totalTransferTimeout);
    return DriveFileSummary(
      id: res.id!,
      name: res.name ?? fileName,
      md5Checksum: res.md5Checksum,
      modifiedTime: res.modifiedTime,
      sizeBytes: bytes.length,
      etag: capture.lastResponseEtag,
      version: res.version,
    );
  }

  @override
  Future<DriveFileSummary> updateExistingFile(
    String fileId,
    Uint8List bytes, {
    String? ifMatchEtag,
    String? expectedMd5,
    String? expectedVersion,
  }) async {
    final trimmedEtag = ifMatchEtag?.trim();
    final hasIfMatchEtag = trimmedEtag != null && trimmedEtag.isNotEmpty;
    final trimmedExpectedMd5 = expectedMd5?.trim().toLowerCase();
    final hasExpectedMd5 = trimmedExpectedMd5 != null && trimmedExpectedMd5.isNotEmpty;
    final trimmedExpectedVersion = expectedVersion?.trim();
    final hasExpectedVersion =
        trimmedExpectedVersion != null && trimmedExpectedVersion.isNotEmpty;

    String? effectiveIfMatch;
    if (hasIfMatchEtag && _isStrongEtag(trimmedEtag)) {
      effectiveIfMatch = trimmedEtag;
    } else if (hasIfMatchEtag || hasExpectedMd5 || hasExpectedVersion) {
      // RFC 9110 §13.1.1 mandates strong comparison for `If-Match`, so sending
      // a weak ETag (`W/"..."`) directly risks a permanent HTTP 412 loop.
      // Rather than silently dropping precondition checks when Drive returns a
      // weak or omitted ETag, verify current remote metadata (weak ETag, MD5,
      // and Drive version) via preflight GET before patching.
      final currentMeta = await getFileMetadata(fileId);
      final currentEtag = currentMeta.etag?.trim();
      final currentMd5 = currentMeta.md5Checksum?.trim().toLowerCase();
      final currentVersion = currentMeta.version?.trim();

      final checkedEtag = hasIfMatchEtag && currentEtag != null && currentEtag.isNotEmpty;
      final checkedMd5 = hasExpectedMd5 && currentMd5 != null && currentMd5.isNotEmpty;
      final checkedVersion =
          hasExpectedVersion && currentVersion != null && currentVersion.isNotEmpty;

      final etagMismatch = checkedEtag && !_etagsMatchWeak(currentEtag, trimmedEtag);
      final md5Mismatch = checkedMd5 && currentMd5 != trimmedExpectedMd5;
      final versionMismatch = checkedVersion && currentVersion != trimmedExpectedVersion;
      final verifiedAny = checkedEtag || checkedMd5 || checkedVersion;

      if (!verifiedAny || etagMismatch || md5Mismatch || versionMismatch) {
        throw const DrivePreconditionFailedException();
      }
      if (_isStrongEtag(currentEtag)) {
        effectiveIfMatch = currentEtag;
      }
    }

    final capture = _HeaderInterceptClient(
      _authClient,
      extraHeaders: effectiveIfMatch != null ? {'If-Match': effectiveIfMatch} : const {},
    );
    final api = drive.DriveApi(capture);
    final media = drive.Media(Stream.value(bytes), bytes.length);
    try {
      final res = await api.files
          .update(
            drive.File(),
            fileId,
            uploadMedia: media,
            $fields: 'id, name, md5Checksum, modifiedTime, size, version',
          )
          .timeout(_totalTransferTimeout);
      return DriveFileSummary(
        id: res.id ?? fileId,
        name: res.name ?? '',
        md5Checksum: res.md5Checksum,
        modifiedTime: res.modifiedTime,
        sizeBytes: bytes.length,
        etag: capture.lastResponseEtag,
        version: res.version,
      );
    } on drive.DetailedApiRequestError catch (e) {
      if (e.status == 412) {
        throw const DrivePreconditionFailedException();
      }
      rethrow;
    }
  }

  @override
  void close() {
    _authClient.close();
  }
}

class GoogleDriveTransport {
  static const int maxDownloadBytes = 100 * 1024 * 1024; // 100 MB safety cap
  static const Duration defaultRequestTimeout = Duration(seconds: 25);
  static const Duration defaultStreamChunkTimeout = Duration(seconds: 30);
  static const Duration defaultTotalTransferTimeout = Duration(minutes: 3);

  /// Reads [stream] with a hard byte cap, per-chunk stall timeout, and total deadline.
  static Future<Uint8List> readBoundedStream(
    Stream<List<int>> stream, {
    int maxBytes = maxDownloadBytes,
    Duration chunkTimeout = defaultStreamChunkTimeout,
    Duration totalTimeout = defaultTotalTransferTimeout,
  }) async {
    final builder = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(totalTimeout);
    int received = 0;
    await for (final chunk in stream.timeout(chunkTimeout)) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'Téléchargement Google Drive expiré.',
          totalTimeout,
        );
      }
      received += chunk.length;
      if (received > maxBytes) {
        throw const FormatException('Sécurité : téléchargement Google Drive limité à 100 Mo.');
      }
      builder.add(chunk);
    }
    return builder.toBytes();
  }

  final Future<bool> Function()? _iosConfigurationChecker;
  bool? _cachedIosConfigured;

  GoogleDriveTransport({
    Future<bool> Function()? iosConfigurationChecker,
  }) : _iosConfigurationChecker = iosConfigurationChecker;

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

  /// Verifies that native OAuth configuration is present before invoking
  /// `google_sign_in`. On iOS, fails closed (`false`) unless `GIDClientID` and
  /// its reversed `CFBundleURLTypes` scheme are verified present in `Info.plist`,
  /// preventing a fatal uncaught native `NSException`.
  Future<bool> isConfigurationReady() async {
    if (!isPlatformSupported) return false;
    if (Platform.isAndroid) return true;
    if (_cachedIosConfigured == true) return true;
    final checker = _iosConfigurationChecker;
    if (checker == null) return false;
    try {
      final ok = await checker();
      if (ok) _cachedIosConfigured = true;
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<DriveAccount?> signIn({bool silent = false}) async {
    if (!await isConfigurationReady()) return null;
    try {
      _currentUser =
          silent ? await _googleSignIn.signInSilently() : await _googleSignIn.signIn();
      return currentUser;
    } catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    if (!await isConfigurationReady()) {
      _currentUser = null;
      return;
    }
    await _googleSignIn.signOut();
    _currentUser = null;
  }

  Future<DriveApiSession?> openSession() async {
    if (!await isConfigurationReady()) return null;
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

  /// Creates a [DriveApiSession] backed by a caller-supplied [http.Client] for tests.
  static DriveApiSession createSessionForClient(
    http.Client client, {
    Duration requestTimeout = defaultRequestTimeout,
    Duration streamChunkTimeout = defaultStreamChunkTimeout,
    Duration totalTransferTimeout = defaultTotalTransferTimeout,
  }) {
    return _GoogleDriveApiSession(
      client,
      drive.DriveApi(client),
      requestTimeout: requestTimeout,
      streamChunkTimeout: streamChunkTimeout,
      totalTransferTimeout: totalTransferTimeout,
    );
  }
}
