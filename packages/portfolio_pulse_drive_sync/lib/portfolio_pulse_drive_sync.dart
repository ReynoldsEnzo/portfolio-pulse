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

class DriveFileNotFoundException implements Exception {
  final String fileId;
  final String message;

  const DriveFileNotFoundException(
    this.fileId, [
    this.message = 'Google Drive file was deleted or moved to trash.',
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
  static const int _maxRedirects = 5;
  static const int _maxRequestBodyBytes = GoogleDriveTransport.maxDownloadBytes + 1024 * 1024;
  static const int _maxErrorBodyBytes = 64 * 1024;

  final Map<String, String> _headers;
  final Future<Map<String, String>?> Function()? _onRefreshAuthHeaders;
  final http.Client _inner;

  _GoogleAuthClient(
    Map<String, String> headers, {
    http.Client? inner,
    Future<Map<String, String>?> Function()? onRefreshAuthHeaders,
  })  : _headers = Map<String, String>.from(headers),
        _onRefreshAuthHeaders = onRefreshAuthHeaders,
        _inner = inner ?? http.Client();

  static bool _isRedirectStatus(int statusCode) =>
      statusCode == 301 ||
      statusCode == 302 ||
      statusCode == 303 ||
      statusCode == 307 ||
      statusCode == 308;

  static bool _isSensitiveAuthHeader(String name) {
    final lower = name.toLowerCase();
    return lower == 'authorization' || lower == 'x-goog-authuser';
  }

  Future<void> _drainSafely(Stream<List<int>> stream) async {
    try {
      await stream.drain<void>().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Best-effort drain on redirect/401 retry so sockets are returned cleanly.
    }
  }

  Future<Uint8List> _readSmallBody(Stream<List<int>> stream) async {
    final builder = BytesBuilder(copy: false);
    int total = 0;
    try {
      await for (final chunk in stream.timeout(const Duration(seconds: 5))) {
        if (total < _maxErrorBodyBytes) {
          final remaining = _maxErrorBodyBytes - total;
          if (chunk.length <= remaining) {
            builder.add(chunk);
            total += chunk.length;
          } else {
            builder.add(chunk.sublist(0, remaining));
            total = _maxErrorBodyBytes;
          }
        }
      }
    } catch (_) {}
    return builder.toBytes();
  }

  Future<Uint8List> _captureRequestBody(http.BaseRequest request) async {
    if (request is http.Request) {
      final bytes = request.bodyBytes;
      if (bytes.length > _maxRequestBodyBytes) {
        throw const FormatException('Google Drive request body exceeds safety limit.');
      }
      return bytes;
    }
    final stream = request.finalize();
    final builder = BytesBuilder(copy: false);
    int total = 0;
    await for (final chunk in stream) {
      total += chunk.length;
      if (total > _maxRequestBodyBytes) {
        throw const FormatException('Google Drive request body exceeds safety limit.');
      }
      builder.add(chunk);
    }
    return builder.toBytes();
  }

  http.Request _buildAttemptRequest(
    http.BaseRequest original,
    Uri targetUri,
    Uint8List bodyBytes, {
    required String method,
    required bool includeAuthHeaders,
    required bool includeBody,
  }) {
    final clone = http.Request(method, targetUri)
      ..followRedirects = false
      ..persistentConnection = original.persistentConnection;

    original.headers.forEach((key, value) {
      final lower = key.toLowerCase();
      if (_isSensitiveAuthHeader(lower) || lower == 'host' || lower == 'content-length') {
        return;
      }
      if (!includeBody && lower == 'content-type') return;
      clone.headers[key] = value;
    });

    if (includeAuthHeaders) {
      clone.headers.addAll(_headers);
    }
    if (includeBody && bodyBytes.isNotEmpty) {
      clone.bodyBytes = bodyBytes;
    }
    return clone;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bodyBytes = await _captureRequestBody(request);
    bool refreshedAfter401 = false;

    while (true) {
      Uri currentUri = request.url;
      String currentMethod = request.method;
      bool currentIncludeBody = true;
      bool currentIncludeAuth = true;

      if (!GoogleDriveTransport.isAllowedGoogleApisHost(currentUri)) {
        throw FormatException(
          'Google Drive security: blocked request to untrusted origin '
          '(${currentUri.scheme}://${currentUri.host}).',
        );
      }

      for (int redirects = 0;; redirects++) {
        final attemptReq = _buildAttemptRequest(
          request,
          currentUri,
          bodyBytes,
          method: currentMethod,
          includeAuthHeaders: currentIncludeAuth,
          includeBody: currentIncludeBody,
        );
        final res = await _inner.send(attemptReq);

        if (_isRedirectStatus(res.statusCode)) {
          await _drainSafely(res.stream);
          if (redirects >= _maxRedirects) {
            throw const FormatException('Google Drive security: too many HTTP redirects.');
          }
          final location = res.headers['location']?.trim();
          if (location == null || location.isEmpty) {
            throw const FormatException('Google Drive security: redirect missing Location header.');
          }
          final nextUri = currentUri.resolve(location);
          if (!GoogleDriveTransport.isAllowedGoogleApisHost(nextUri)) {
            throw FormatException(
              'Google Drive security: blocked redirect to untrusted origin '
              '(${nextUri.scheme}://${nextUri.host}).',
            );
          }
          final sameOrigin =
              nextUri.scheme.toLowerCase() == currentUri.scheme.toLowerCase() &&
              nextUri.host.toLowerCase() == currentUri.host.toLowerCase() &&
              nextUri.port == currentUri.port;
          if (!sameOrigin) {
            currentIncludeAuth = false;
          }
          if (res.statusCode == 303 ||
              ((res.statusCode == 301 || res.statusCode == 302) &&
                  currentMethod.toUpperCase() == 'POST')) {
            currentMethod = 'GET';
            currentIncludeBody = false;
          }
          currentUri = nextUri;
          continue;
        }

        if (res.statusCode == 401 &&
            !refreshedAfter401 &&
            _onRefreshAuthHeaders != null &&
            currentIncludeAuth) {
          final errBody = await _readSmallBody(res.stream);
          refreshedAfter401 = true;
          final freshHeaders = await _onRefreshAuthHeaders();
          if (freshHeaders != null && freshHeaders.isNotEmpty) {
            _headers
              ..clear()
              ..addAll(freshHeaders);
            break;
          }
          return http.StreamedResponse(
            Stream.value(errBody),
            res.statusCode,
            contentLength: errBody.length,
            request: res.request,
            headers: res.headers,
            isRedirect: res.isRedirect,
            persistentConnection: res.persistentConnection,
            reasonPhrase: res.reasonPhrase,
          );
        }

        return res;
      }
    }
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
            $fields: 'nextPageToken, files(id, name, md5Checksum, modifiedTime, size, version, trashed)',
            orderBy: 'modifiedTime desc',
            pageSize: 100,
            pageToken: pageToken,
          )
          .timeout(_requestTimeout);

      final files = res.files ?? const <drive.File>[];
      for (final f in files) {
        final id = f.id;
        final name = f.name;
        if (id == null || name == null || f.trashed == true || !seenIds.add(id)) continue;
        final lowerName = name.trim().toLowerCase();
        if (!lowerName.endsWith('.portfolio') && !lowerName.endsWith('.xml')) continue;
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
    final drive.File remoteMeta;
    try {
      remoteMeta = await api.files
          .get(
            fileId,
            $fields: 'id, name, md5Checksum, modifiedTime, size, version, trashed',
          )
          .timeout(_requestTimeout) as drive.File;
    } on drive.DetailedApiRequestError catch (e) {
      if (e.status == 404) {
        throw DriveFileNotFoundException(fileId);
      }
      rethrow;
    }
    if (remoteMeta.trashed == true) {
      throw DriveFileNotFoundException(fileId);
    }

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
      final drive.File meta;
      try {
        meta = await metaApi.files
            .get(
              fileId,
              $fields: 'id, name, md5Checksum, modifiedTime, size, version, trashed',
            )
            .timeout(_requestTimeout) as drive.File;
      } on drive.DetailedApiRequestError catch (e) {
        if (e.status == 404) {
          throw DriveFileNotFoundException(fileId);
        }
        rethrow;
      }
      if (meta.trashed == true) {
        throw DriveFileNotFoundException(fileId);
      }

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
      final drive.Media media;
      try {
        media = await _api.files
            .get(
              fileId,
              downloadOptions: drive.DownloadOptions.fullMedia,
            )
            .timeout(_requestTimeout) as drive.Media;
      } on drive.DetailedApiRequestError catch (e) {
        if (e.status == 404) {
          throw DriveFileNotFoundException(fileId);
        }
        rethrow;
      }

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
        final drive.File postMeta;
        try {
          postMeta = await _api.files
              .get(
                fileId,
                $fields: 'id, name, md5Checksum, modifiedTime, size, version, trashed',
              )
              .timeout(_requestTimeout) as drive.File;
        } on drive.DetailedApiRequestError catch (e) {
          if (e.status == 404) {
            throw DriveFileNotFoundException(fileId);
          }
          rethrow;
        }
        if (postMeta.trashed == true) {
          throw DriveFileNotFoundException(fileId);
        }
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
      if (e.status == 404) {
        throw DriveFileNotFoundException(fileId);
      }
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

  static bool isAllowedGoogleApisHost(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.port != 443) return false;
    final host = uri.host.toLowerCase();
    return host == 'googleapis.com' ||
        (host.endsWith('.googleapis.com') &&
            host.length > '.googleapis.com'.length &&
            !host.startsWith('.'));
  }

  final Future<bool> Function()? _iosConfigurationChecker;
  final bool? _platformSupportedOverride;
  final Future<DriveAccount?> Function()? _testSignIn;
  final Future<DriveAccount?> Function()? _testSignInSilently;
  final Future<void> Function()? _testSignOut;
  final Future<Map<String, String>> Function()? _testAuthHeaders;
  final Future<void> Function()? _testClearAuthCache;
  final http.Client Function()? _httpClientFactory;
  bool? _cachedIosConfigured;

  GoogleDriveTransport({
    Future<bool> Function()? iosConfigurationChecker,
  })  : _iosConfigurationChecker = iosConfigurationChecker,
        _platformSupportedOverride = null,
        _testSignIn = null,
        _testSignInSilently = null,
        _testSignOut = null,
        _testAuthHeaders = null,
        _testClearAuthCache = null,
        _httpClientFactory = null;

  GoogleDriveTransport._forTesting({
    required Future<DriveAccount?> Function() signInHandler,
    required Future<DriveAccount?> Function() signInSilentlyHandler,
    required Future<void> Function() signOutHandler,
    required Future<Map<String, String>> Function() authHeadersHandler,
    required Future<void> Function() clearAuthCacheHandler,
    http.Client Function()? httpClientFactory,
  })  : _iosConfigurationChecker = null,
        _platformSupportedOverride = true,
        _testSignIn = signInHandler,
        _testSignInSilently = signInSilentlyHandler,
        _testSignOut = signOutHandler,
        _testAuthHeaders = authHeadersHandler,
        _testClearAuthCache = clearAuthCacheHandler,
        _httpClientFactory = httpClientFactory;

  /// Creates a [GoogleDriveTransport] backed by injected auth delegates for
  /// hermetic concurrency/sign-out/token-refresh unit tests.
  static GoogleDriveTransport createForTesting({
    required Future<DriveAccount?> Function() signInHandler,
    required Future<DriveAccount?> Function() signInSilentlyHandler,
    required Future<void> Function() signOutHandler,
    required Future<Map<String, String>> Function() authHeadersHandler,
    required Future<void> Function() clearAuthCacheHandler,
    http.Client Function()? httpClientFactory,
  }) {
    return GoogleDriveTransport._forTesting(
      signInHandler: signInHandler,
      signInSilentlyHandler: signInSilentlyHandler,
      signOutHandler: signOutHandler,
      authHeadersHandler: authHeadersHandler,
      clearAuthCacheHandler: clearAuthCacheHandler,
      httpClientFactory: httpClientFactory,
    );
  }

  late final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: [drive.DriveApi.driveScope],
  );

  GoogleSignInAccount? _currentUser;
  DriveAccount? _testCurrentUser;
  int _authEpoch = 0;
  Future<void> _authQueue = Future<void>.value();

  Future<T> _enqueueAuth<T>(Future<T> Function() action) {
    final prev = _authQueue;
    final next = prev.catchError((_) {}).then((_) => action());
    _authQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  DriveAccount? get currentUser {
    if (_testSignIn != null) return _testCurrentUser;
    final u = _currentUser;
    if (u == null) return null;
    return DriveAccount(email: u.email, displayName: u.displayName);
  }

  bool get isSignedIn => currentUser != null;

  bool get isPlatformSupported =>
      _platformSupportedOverride ?? (Platform.isAndroid || Platform.isIOS);

  /// Verifies that native OAuth configuration is present before invoking
  /// `google_sign_in`. On iOS, fails closed (`false`) unless `GIDClientID` and
  /// its reversed `CFBundleURLTypes` scheme are verified present in `Info.plist`,
  /// preventing a fatal uncaught native `NSException`.
  Future<bool> isConfigurationReady() async {
    if (_platformSupportedOverride == true) return true;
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

  Future<DriveAccount?> _signInUnlocked({
    required bool silent,
    required int expectedEpoch,
  }) async {
    if (expectedEpoch != _authEpoch) return null;
    if (!await isConfigurationReady()) return null;
    if (expectedEpoch != _authEpoch) return null;
    try {
      if (_testSignIn != null) {
        final acc = silent ? await _testSignInSilently!() : await _testSignIn();
        if (expectedEpoch != _authEpoch) {
          _testCurrentUser = null;
          return null;
        }
        _testCurrentUser = acc;
        return acc;
      }
      final acc = silent ? await _googleSignIn.signInSilently() : await _googleSignIn.signIn();
      if (expectedEpoch != _authEpoch) {
        _currentUser = null;
        return null;
      }
      _currentUser = acc;
      return currentUser;
    } catch (_) {
      return null;
    }
  }

  Future<DriveAccount?> signIn({bool silent = false}) {
    final myEpoch = _authEpoch;
    return _enqueueAuth(
      () => _signInUnlocked(silent: silent, expectedEpoch: myEpoch),
    );
  }

  Future<void> signOut() {
    // Synchronously bump the auth epoch and clear cached user BEFORE queuing so
    // any in-flight signIn()/openSession() immediately detects sign-out and can
    // never re-populate `_currentUser` or hand out a session after sign-out.
    _authEpoch++;
    _currentUser = null;
    _testCurrentUser = null;
    return _enqueueAuth(() async {
      _currentUser = null;
      _testCurrentUser = null;
      if (!await isConfigurationReady()) return;
      if (_testSignOut != null) {
        await _testSignOut();
      } else {
        await _googleSignIn.signOut();
      }
      _currentUser = null;
      _testCurrentUser = null;
    });
  }

  Future<DriveApiSession?> openSession() {
    final myEpoch = _authEpoch;
    return _enqueueAuth(() async {
      if (myEpoch != _authEpoch) return null;
      if (!await isConfigurationReady()) return null;
      if (myEpoch != _authEpoch) return null;

      if (_testSignIn != null) {
        if (_testCurrentUser == null) {
          await _signInUnlocked(silent: true, expectedEpoch: myEpoch);
        }
        if (myEpoch != _authEpoch || _testCurrentUser == null) return null;
        final headers = await _testAuthHeaders!();
        if (myEpoch != _authEpoch) return null;
        final client = _GoogleAuthClient(
          headers,
          inner: _httpClientFactory?.call(),
          onRefreshAuthHeaders: () async {
            if (myEpoch != _authEpoch) return null;
            await _testClearAuthCache!();
            if (myEpoch != _authEpoch) return null;
            final refreshed = await _testAuthHeaders();
            if (myEpoch != _authEpoch) return null;
            return refreshed;
          },
        );
        return _GoogleDriveApiSession(client, drive.DriveApi(client));
      }

      var user = _currentUser;
      if (user == null) {
        await _signInUnlocked(silent: true, expectedEpoch: myEpoch);
        user = _currentUser;
      }
      if (myEpoch != _authEpoch || user == null) return null;
      final activeUser = user;
      final headers = await activeUser.authHeaders;
      if (myEpoch != _authEpoch) return null;

      final client = _GoogleAuthClient(
        headers,
        onRefreshAuthHeaders: () async {
          if (myEpoch != _authEpoch) return null;
          try {
            await activeUser.clearAuthCache();
            if (myEpoch != _authEpoch) return null;
            final refreshed = await activeUser.authHeaders;
            if (myEpoch != _authEpoch) return null;
            return refreshed;
          } catch (_) {
            return null;
          }
        },
      );
      return _GoogleDriveApiSession(client, drive.DriveApi(client));
    });
  }

  /// Creates a [DriveApiSession] backed by a caller-supplied [http.Client] for tests.
  static DriveApiSession createSessionForClient(
    http.Client client, {
    Map<String, String> initialAuthHeaders = const {},
    Future<Map<String, String>?> Function()? onRefreshAuthHeaders,
    Duration requestTimeout = defaultRequestTimeout,
    Duration streamChunkTimeout = defaultStreamChunkTimeout,
    Duration totalTransferTimeout = defaultTotalTransferTimeout,
  }) {
    final guardedClient = _GoogleAuthClient(
      initialAuthHeaders,
      inner: client,
      onRefreshAuthHeaders: onRefreshAuthHeaders,
    );
    return _GoogleDriveApiSession(
      guardedClient,
      drive.DriveApi(guardedClient),
      requestTimeout: requestTimeout,
      streamChunkTimeout: streamChunkTimeout,
      totalTransferTimeout: totalTransferTimeout,
    );
  }
}
