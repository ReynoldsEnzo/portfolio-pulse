import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

class WebDavConflictException implements Exception {
  final String message;
  const WebDavConflictException(this.message);
  @override
  String toString() => message;
}

class WebDavFileEntry {
  final String href;
  final String name;
  final String? etag;
  final int? sizeBytes;

  WebDavFileEntry({
    required this.href,
    required this.name,
    this.etag,
    this.sizeBytes,
  });
}

/// HTTPS-enforced WebDAV client compatible with Nextcloud, OwnCloud, kDrive,
/// Synology NAS, and standard WebDAV servers.
class WebDavSyncService {
  static const int maxDownloadBytes = 100 * 1024 * 1024; // 100 MB safety cap
  static const int maxUploadBytes = maxDownloadBytes; // 100 MB safety cap
  static const int maxPropfindBytes = 10 * 1024 * 1024; // 10 MB XML listing cap
  static const Duration defaultStreamChunkTimeout = Duration(seconds: 30);
  static const Duration defaultTotalTransferTimeout = Duration(minutes: 10);
  static const Duration defaultUploadBaseTimeout = Duration(seconds: 30);
  static const int _uploadBytesPerSecondFloor = 256 * 1024; // ~4s per MB floor
  final http.Client _http;
  final Duration _streamChunkTimeout;
  final Duration _totalTransferTimeout;

  WebDavSyncService({
    http.Client? httpClient,
    Duration? streamChunkTimeout,
    Duration? totalTransferTimeout,
  })  : _http = httpClient ?? http.Client(),
        _streamChunkTimeout = streamChunkTimeout ?? defaultStreamChunkTimeout,
        _totalTransferTimeout = totalTransferTimeout ?? defaultTotalTransferTimeout;

  /// Computes a size-aware bounded upload timeout suitable for multi-MB encrypted
  /// portfolios (up to [maxUploadBytes]) while honoring caller-supplied caps.
  static Duration computeUploadTimeout(
    int byteLength, {
    Duration? maxTimeout,
  }) {
    final cap = maxTimeout ?? defaultTotalTransferTimeout;
    if (cap <= Duration.zero) return defaultUploadBaseTimeout;
    if (cap < defaultUploadBaseTimeout) return cap;
    final safeBytes = byteLength < 0 ? 0 : byteLength;
    final extraSeconds = (safeBytes / _uploadBytesPerSecondFloor).ceil();
    final computed = defaultUploadBaseTimeout + Duration(seconds: extraSeconds);
    return computed > cap ? cap : computed;
  }

  Future<Uint8List> _readBoundedStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    required String tooLargeMessage,
  }) async {
    final builder = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(_totalTransferTimeout);
    int total = 0;
    await for (final chunk in stream.timeout(_streamChunkTimeout)) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'WebDAV transfer timed out.',
          _totalTransferTimeout,
        );
      }
      total += chunk.length;
      if (total > maxBytes) {
        throw FormatException(tooLargeMessage);
      }
      builder.add(chunk);
    }
    return builder.toBytes();
  }

  Future<void> _drainSafely(Stream<List<int>> stream) async {
    try {
      await stream.drain<void>().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Best-effort drain on error/redirect/upload completion; never hang indefinitely.
    }
  }

  void close() => _http.close();

  Map<String, String> _authHeaders(String username, String password) {
    final token = base64Encode(utf8.encode('$username:$password'));
    return {
      'Authorization': 'Basic $token',
      'User-Agent': 'PortfolioPulse/1.12.0',
    };
  }

  /// Builds a clean, URL-encoded WebDAV filename without duplicate extensions
  /// or path-separator/traversal characters.
  static String normalizeRemoteFileName(String rawName, {required String extension}) {
    final ext = extension.startsWith('.') ? extension : '.$extension';
    var cleanBase = rawName
        .trim()
        .replaceAll(RegExp(r'[\/\\\x00]+'), '_')
        .replaceAll(RegExp(r'\.(portfolio|xml)$', caseSensitive: false), '')
        .trim();
    if (cleanBase.isEmpty || cleanBase == '.' || cleanBase == '..') {
      cleanBase = 'portfolio';
    }
    final finalName = '$cleanBase$ext';
    return Uri.encodeComponent(finalName);
  }

  /// Validates that [raw] is a well-formed HTTPS WebDAV URL with a non-empty host,
  /// no whitespace, no embedded `user:pass@` credentials, no query/fragment, and a
  /// valid port (if present).
  static bool isValidHttpsWebDavUrl(String raw) {
    if (raw.isEmpty || raw.contains(RegExp(r'\s'))) return false;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        !uri.hasAuthority ||
        uri.host.trim().isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return false;
    }
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      return false;
    }
    return true;
  }

  void _validateHttpsUrl(String url) {
    if (url.isEmpty || url.contains(RegExp(r'\s'))) {
      throw const FormatException(
        'Security: only valid encrypted WebDAV URLs (https://host/...) are permitted.',
      );
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        !uri.hasAuthority ||
        uri.host.trim().isEmpty ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      throw const FormatException(
        'Security: only valid encrypted WebDAV URLs (https://host/...) are permitted.',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      throw const FormatException(
        'Security: embedded credentials (userInfo) in WebDAV URLs are forbidden.',
      );
    }
    if (uri.hasQuery || uri.hasFragment) {
      throw const FormatException(
        'Security: query strings and fragments are not permitted in WebDAV URLs.',
      );
    }
  }

  static String _safeDecodeUriSegment(String rawSegment) {
    try {
      return Uri.decodeComponent(rawSegment);
    } catch (_) {
      final escapedStrayPercent = rawSegment.replaceAllMapped(
        RegExp(r'%(?![0-9A-Fa-f]{2})'),
        (_) => '%25',
      );
      try {
        return Uri.decodeComponent(escapedStrayPercent);
      } catch (_) {
        return rawSegment;
      }
    }
  }

  static int? _parseDavStatusCode(String? rawStatus) {
    if (rawStatus == null) return null;
    final match = RegExp(r'HTTP/\d+(?:\.\d+)?\s+(\d{3})').firstMatch(rawStatus.trim());
    return match != null ? int.tryParse(match.group(1)!) : null;
  }

  static Iterable<XmlElement> _directChildElements(XmlElement parent, String localName) {
    return parent.childElements.where((el) => el.name.local == localName);
  }

  static bool isWeakEtag(String? etag) {
    final trimmed = etag?.trim();
    if (trimmed == null || trimmed.isEmpty) return false;
    return trimmed.startsWith('W/') || trimmed.startsWith('w/');
  }

  static bool isStrongEtag(String? etag) {
    final trimmed = etag?.trim();
    return trimmed != null && trimmed.isNotEmpty && !isWeakEtag(trimmed);
  }

  /// RFC 9110 §8.8.3.2 weak ETag comparison (strips optional `W/` prefix and compares opaque-tag).
  static bool etagsMatchWeak(String a, String b) => _etagsMatchWeak(a, b);

  static bool _etagsMatchWeak(String a, String b) {
    String opaque(String raw) {
      final t = raw.trim();
      return (t.startsWith('W/') || t.startsWith('w/')) ? t.substring(2).trim() : t;
    }

    return opaque(a) == opaque(b);
  }

  /// Lists `.portfolio` and `.xml` files in the target WebDAV folder using PROPFIND.
  Future<List<WebDavFileEntry>> listPortfolioFiles({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    _validateHttpsUrl(baseUrl);
    final cleanBase = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final req = http.Request('PROPFIND', Uri.parse(cleanBase))
      ..followRedirects = false
      ..headers.addAll({
        ..._authHeaders(username, password),
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      })
      ..body = '''<?xml version="1.0" encoding="utf-8" ?>
<D:propfind xmlns:D="DAV:">
  <D:prop>
    <D:displayname/>
    <D:getetag/>
    <D:getcontentlength/>
    <D:resourcetype/>
  </D:prop>
</D:propfind>''';

    final streamed = await _http.send(req).timeout(const Duration(seconds: 15));
    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      await _drainSafely(streamed.stream);
      throw const FormatException(
        'WebDAV security: HTTP redirect blocked during PROPFIND listing.',
      );
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      await _drainSafely(streamed.stream);
      throw Exception('WebDAV PROPFIND error (HTTP ${streamed.statusCode})');
    }
    final rawBytes = await _readBoundedStream(
      streamed.stream,
      maxBytes: maxPropfindBytes,
      tooLargeMessage: 'WebDAV PROPFIND response too large (> 10 MB).',
    );
    final body = utf8.decode(rawBytes, allowMalformed: true);

    final doc = XmlDocument.parse(body);
    final entries = <WebDavFileEntry>[];
    for (final resp in doc.findAllElements('response', namespace: '*')) {
      final respStatusEl = _directChildElements(resp, 'status').firstOrNull;
      final respStatusCode = _parseDavStatusCode(respStatusEl?.innerText);
      if (respStatusCode != null && (respStatusCode < 200 || respStatusCode >= 300)) {
        continue;
      }

      final href = _directChildElements(resp, 'href').firstOrNull?.innerText.trim() ??
          resp.findAllElements('href', namespace: '*').firstOrNull?.innerText.trim();
      if (href == null || href.isEmpty) continue;
      // Filter out WebDAV collections (directories) even if named `*.portfolio/` or `*.xml/`.
      if (href.endsWith('/')) continue;

      final propstats = _directChildElements(resp, 'propstat').toList();
      final validProps = <XmlElement>[];
      if (propstats.isNotEmpty) {
        for (final ps in propstats) {
          final psStatusEl = _directChildElements(ps, 'status').firstOrNull;
          final psStatusCode = _parseDavStatusCode(psStatusEl?.innerText);
          if (psStatusCode != null && (psStatusCode < 200 || psStatusCode >= 300)) {
            continue;
          }
          validProps.addAll(_directChildElements(ps, 'prop'));
        }
        // If every propstat on this response was non-2xx (e.g. 404/403), skip the entry.
        if (validProps.isEmpty) continue;
      } else {
        validProps.add(resp);
      }

      final isCollection = validProps.any(
        (prop) => prop
            .findAllElements('resourcetype', namespace: '*')
            .any((rt) => rt.findAllElements('collection', namespace: '*').isNotEmpty),
      );
      if (isCollection) continue;

      // Validate that the PROPFIND <D:href> stays strictly within `baseUrl` with no
      // query/fragment smuggling or traversal before exposing it to callers.
      final Uri validatedUri;
      try {
        validatedUri = _resolveFileUri(baseUrl, href);
      } catch (_) {
        continue;
      }

      final rawSegment =
          validatedUri.path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
      final name = _safeDecodeUriSegment(rawSegment);
      final lower = name.toLowerCase();
      if (!lower.endsWith('.portfolio') && !lower.endsWith('.xml')) continue;

      String? etag;
      String? lenStr;
      for (final prop in validProps) {
        if (etag == null) {
          final rawEtag =
              prop.findAllElements('getetag', namespace: '*').firstOrNull?.innerText.trim();
          if (rawEtag != null && rawEtag.isNotEmpty) {
            etag = rawEtag;
          }
        }
        if (lenStr == null) {
          final rawLen = prop
              .findAllElements('getcontentlength', namespace: '*')
              .firstOrNull
              ?.innerText
              .trim();
          if (rawLen != null && rawLen.isNotEmpty) {
            lenStr = rawLen;
          }
        }
      }

      entries.add(
        WebDavFileEntry(
          href: href,
          name: name,
          etag: etag,
          sizeBytes: int.tryParse(lenStr ?? ''),
        ),
      );
    }
    return entries;
  }

  /// Downloads a file from WebDAV (with redirects disabled so Basic Auth is never
  /// leaked to an HTTP downgrade or external host) and returns `(bytes, etag)`.
  Future<(Uint8List, String?)> downloadFile({
    required String baseUrl,
    required String fileHrefOrName,
    required String username,
    required String password,
  }) async {
    _validateHttpsUrl(baseUrl);
    final targetUri = _resolveFileUri(baseUrl, fileHrefOrName);
    final req = http.Request('GET', targetUri)
      ..followRedirects = false
      ..headers.addAll(_authHeaders(username, password));
    final streamed = await _http.send(req).timeout(_streamChunkTimeout);
    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      await _drainSafely(streamed.stream);
      throw const FormatException(
        'WebDAV security: HTTP redirect blocked to protect credentials.',
      );
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      await _drainSafely(streamed.stream);
      throw Exception('WebDAV download error (HTTP ${streamed.statusCode})');
    }
    final downloadedBytes = await _readBoundedStream(
      streamed.stream,
      maxBytes: maxDownloadBytes,
      tooLargeMessage: 'WebDAV file too large (> 100 MB).',
    );
    final rawGetEtag = streamed.headers['etag']?.trim();
    if (rawGetEtag != null && rawGetEtag.isNotEmpty) {
      return (downloadedBytes, rawGetEtag);
    }
    // Some WebDAV servers omit ETag on GET (e.g., compressed/chunked responses) but return it on HEAD.
    final headEtag = await fetchEtag(
      baseUrl: baseUrl,
      fileHrefOrName: fileHrefOrName,
      username: username,
      password: password,
    );
    return (downloadedBytes, headEtag);
  }

  /// Uploads a `.portfolio` file via HTTP PUT (with redirects strictly disabled).
  ///
  /// Precondition handling (RFC 9110 §13.1):
  /// - When [forceOverwrite] is `true`, no conditional headers are sent.
  /// - When [expectedEtag] is a strong ETag, sends `If-Match: <etag>`.
  /// - When [expectedEtag] is a weak ETag (`W/"..."`), NEVER sends `If-Match` with a weak
  ///   tag (RFC 9110 strong comparison would guarantee a permanent HTTP 412 loop on
  ///   Nginx/Apache/Synology); instead validates the remote ETag via fail-closed preflight
  ///   `HEAD` with weak comparison first. Any HEAD failure (timeout, network error, redirect,
  ///   non-2xx, or missing ETag) aborts instead of failing open into an unconditional PUT.
  /// - When [expectedEtag] is absent and [forceOverwrite] is `false`, sends `If-None-Match: *`
  ///   so first upload never blindly overwrites an existing remote file.
  Future<String?> uploadFile({
    required String baseUrl,
    required String fileName,
    required Uint8List bytes,
    required String username,
    required String password,
    String? expectedEtag,
    bool forceOverwrite = false,
  }) async {
    _validateHttpsUrl(baseUrl);
    if (bytes.length > maxUploadBytes) {
      throw const FormatException('WebDAV upload file too large (> 100 MB).');
    }
    final targetUri = _resolveFileUri(baseUrl, fileName);
    final headers = <String, String>{
      ..._authHeaders(username, password),
      'Content-Type': 'application/octet-stream',
    };

    if (!forceOverwrite) {
      final trimmedEtag = expectedEtag?.trim();
      if (trimmedEtag != null && trimmedEtag.isNotEmpty) {
        if (isStrongEtag(trimmedEtag)) {
          headers['If-Match'] = trimmedEtag;
        } else {
          // Weak ETag (W/"..."): verify via fail-closed preflight HEAD weak comparison
          // without sending a weak If-Match. Any HEAD failure/non-2xx/missing ETag MUST
          // abort instead of failing open into an unconditional PUT.
          final currentRemoteEtag = await fetchEtag(
            baseUrl: baseUrl,
            fileHrefOrName: fileName,
            username: username,
            password: password,
            throwOnError: true,
          );
          if (currentRemoteEtag == null) {
            throw const WebDavConflictException(
              'WebDAV conflict (412): unable to verify remote ETag before upload.',
            );
          }
          if (!_etagsMatchWeak(currentRemoteEtag, trimmedEtag)) {
            throw const WebDavConflictException(
              'WebDAV conflict (412): remote file was modified by another device.',
            );
          }
          if (isStrongEtag(currentRemoteEtag)) {
            headers['If-Match'] = currentRemoteEtag.trim();
          }
        }
      } else {
        headers['If-None-Match'] = '*';
      }
    }

    final req = http.Request('PUT', targetUri)
      ..followRedirects = false
      ..headers.addAll(headers)
      ..bodyBytes = bytes;
    final uploadTimeout = computeUploadTimeout(
      bytes.length,
      maxTimeout: _totalTransferTimeout,
    );
    final streamed = await _http.send(req).timeout(uploadTimeout);
    // Always drain response stream with a bounded timeout so the socket is returned safely.
    await _drainSafely(streamed.stream);

    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      throw const FormatException(
        'WebDAV security: HTTP redirect blocked during upload.',
      );
    }
    if (streamed.statusCode == 412) {
      throw const WebDavConflictException(
        'WebDAV conflict (412): remote file was modified by another device.',
      );
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception('WebDAV upload error (HTTP ${streamed.statusCode})');
    }
    final putEtag = streamed.headers['etag']?.trim();
    if (putEtag != null && putEtag.isNotEmpty) {
      return putEtag;
    }
    // Many WebDAV servers (Synology, Apache mod_dav, Nginx) return 204 No Content without ETag.
    // Query fresh ETag via HEAD so the next upload never sends a stale ETag (avoids HTTP 412 loops).
    return fetchEtag(
      baseUrl: baseUrl,
      fileHrefOrName: fileName,
      username: username,
      password: password,
    );
  }

  /// Probes whether [fileHrefOrName] exists on the WebDAV server and returns its
  /// current ETag (if any) via HTTP HEAD (redirects disabled).
  ///
  /// Returns `(exists: false, etag: null, statusCode: 404/410)` when absent, and
  /// throws on redirects, server errors (5xx/401/403), or network/timeout failures.
  Future<({bool exists, String? etag, int statusCode})> probeRemoteFile({
    required String baseUrl,
    required String fileHrefOrName,
    required String username,
    required String password,
  }) async {
    _validateHttpsUrl(baseUrl);
    final targetUri = _resolveFileUri(baseUrl, fileHrefOrName);
    final req = http.Request('HEAD', targetUri)
      ..followRedirects = false
      ..headers.addAll(_authHeaders(username, password));
    final streamed = await _http.send(req).timeout(const Duration(seconds: 10));
    await _drainSafely(streamed.stream);
    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      throw const FormatException(
        'WebDAV security: HTTP redirect blocked during HEAD check.',
      );
    }
    if (streamed.statusCode == 404 || streamed.statusCode == 410) {
      return (exists: false, etag: null, statusCode: streamed.statusCode);
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception('WebDAV HEAD error (HTTP ${streamed.statusCode})');
    }
    final etag = streamed.headers['etag']?.trim();
    return (
      exists: true,
      etag: (etag != null && etag.isNotEmpty) ? etag : null,
      statusCode: streamed.statusCode,
    );
  }

  /// Queries the latest ETag for [fileHrefOrName] via HTTP HEAD (redirects disabled).
  ///
  /// When [throwOnError] is `true` (used for fail-closed weak-ETag precondition checks),
  /// redirects, non-2xx responses, and network/timeout exceptions throw instead of returning `null`.
  Future<String?> fetchEtag({
    required String baseUrl,
    required String fileHrefOrName,
    required String username,
    required String password,
    bool throwOnError = false,
  }) async {
    _validateHttpsUrl(baseUrl);
    final targetUri = _resolveFileUri(baseUrl, fileHrefOrName);
    final req = http.Request('HEAD', targetUri)
      ..followRedirects = false
      ..headers.addAll(_authHeaders(username, password));
    try {
      final streamed = await _http.send(req).timeout(const Duration(seconds: 10));
      await _drainSafely(streamed.stream);
      if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
        if (throwOnError) {
          throw const FormatException(
            'WebDAV security: HTTP redirect blocked during HEAD check.',
          );
        }
        return null;
      }
      if (streamed.statusCode == 404 || streamed.statusCode == 410) {
        if (throwOnError) {
          throw const WebDavConflictException(
            'WebDAV conflict (412): remote file was deleted or moved by another device.',
          );
        }
        return null;
      }
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        if (throwOnError) {
          throw Exception('WebDAV HEAD error (HTTP ${streamed.statusCode})');
        }
        return null;
      }
      final etag = streamed.headers['etag']?.trim();
      return (etag != null && etag.isNotEmpty) ? etag : null;
    } catch (_) {
      if (throwOnError) rethrow;
      // Server may not support HEAD or ETag — return null rather than a stale ETag.
      return null;
    }
  }

  Uri _resolveFileUri(String baseUrl, String hrefOrName) {
    _validateHttpsUrl(baseUrl);
    final base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/');
    final sanitizedHref = hrefOrName.replaceAllMapped(
      RegExp(r'%(?![0-9A-Fa-f]{2})'),
      (_) => '%25',
    );
    // RFC 3986 resolution via Uri.resolve preserves percent-encoding on leading-slash
    // PROPFIND <D:href> values (e.g., `/dav/My%20Portfolio.portfolio` stays `%20`,
    // never double-encoded to `%2520` as Uri.replace(path: ...) would do), while still
    // safely encoding unencoded spaces/UTF-8 accents and supporting full & relative URLs.
    final resolved = base.resolve(sanitizedHref);

    // Strict SSRF, credential-injection, and HTTP-downgrade protection: never send
    // Basic Auth credentials over cleartext HTTP, with embedded userInfo, or to a
    // different host/port than the configured WebDAV server!
    if (resolved.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'WebDAV security: redirect to non-HTTPS protocol blocked.',
      );
    }
    if (base.userInfo.isNotEmpty || resolved.userInfo.isNotEmpty) {
      throw const FormatException(
        'WebDAV security: embedded credentials (userInfo) in target URI blocked.',
      );
    }
    if (resolved.host.toLowerCase() != base.host.toLowerCase() || resolved.port != base.port) {
      throw const FormatException(
        'WebDAV security: redirect to external host blocked.',
      );
    }
    if (resolved.hasQuery || resolved.hasFragment) {
      throw const FormatException(
        'WebDAV security: query strings and fragments in target URI blocked.',
      );
    }

    // Enforce strict base-path containment after canonicalizing dot-segments and
    // decoding path segments so `..`, sibling prefixes (`/dav-evil/`), and
    // percent-encoded traversal (`%2e%2e`, `%2f`, `%5c`) can never escape the
    // configured WebDAV folder.
    final normBase = base.normalizePath();
    final normResolved = resolved.normalizePath();
    final baseSegs = normBase.pathSegments.where((s) => s.isNotEmpty).toList();
    final resolvedSegs = normResolved.pathSegments.where((s) => s.isNotEmpty).toList();

    for (final seg in [...baseSegs, ...resolvedSegs]) {
      if (seg == '.' ||
          seg == '..' ||
          seg.contains('/') ||
          seg.contains('\\') ||
          seg.contains('\x00')) {
        throw const FormatException(
          'WebDAV security: path traversal segment blocked.',
        );
      }
    }
    if (resolvedSegs.length <= baseSegs.length || normResolved.path.endsWith('/')) {
      throw const FormatException(
        'WebDAV security: target path must stay inside the configured WebDAV base directory.',
      );
    }
    for (int i = 0; i < baseSegs.length; i++) {
      if (resolvedSegs[i] != baseSegs[i]) {
        throw const FormatException(
          'WebDAV security: cross-directory traversal outside base path blocked.',
        );
      }
    }
    return normResolved;
  }
}
