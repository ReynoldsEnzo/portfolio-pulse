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
  static const int maxPropfindBytes = 10 * 1024 * 1024; // 10 MB XML listing cap
  final http.Client _http;

  WebDavSyncService({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  void close() => _http.close();

  Map<String, String> _authHeaders(String username, String password) {
    final token = base64Encode(utf8.encode('$username:$password'));
    return {
      'Authorization': 'Basic $token',
      'User-Agent': 'PortfolioPulse/1.9',
    };
  }

  /// Builds a clean, URL-encoded WebDAV filename without duplicate extensions.
  static String normalizeRemoteFileName(String rawName, {required String extension}) {
    final ext = extension.startsWith('.') ? extension : '.$extension';
    final cleanBase = rawName.trim().replaceAll(
          RegExp(r'\.(portfolio|xml)$', caseSensitive: false),
          '',
        );
    final finalName = '${cleanBase.isEmpty ? 'portfolio' : cleanBase}$ext';
    return Uri.encodeComponent(finalName);
  }

  void _validateHttpsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'Sécurité : seules les URLs WebDAV chiffrées (https://) sont autorisées.',
      );
    }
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
  </D:prop>
</D:propfind>''';

    final streamed = await _http.send(req).timeout(const Duration(seconds: 15));
    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      await streamed.stream.drain<void>();
      throw const FormatException(
        'Sécurité WebDAV : redirection HTTP bloquée lors du listage PROPFIND.',
      );
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      await streamed.stream.drain<void>();
      throw Exception('Erreur WebDAV PROPFIND (${streamed.statusCode})');
    }
    final builder = BytesBuilder(copy: false);
    int total = 0;
    await for (final chunk in streamed.stream) {
      total += chunk.length;
      if (total > maxPropfindBytes) {
        throw const FormatException('Réponse WebDAV PROPFIND trop volumineuse (> 10 Mo).');
      }
      builder.add(chunk);
    }
    final body = utf8.decode(builder.toBytes(), allowMalformed: true);

    final doc = XmlDocument.parse(body);
    final entries = <WebDavFileEntry>[];
    for (final resp in doc.findAllElements('response', namespace: '*')) {
      final href = resp.findAllElements('href', namespace: '*').firstOrNull?.innerText.trim();
      if (href == null || href.isEmpty) continue;
      final rawSegment = href.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
      String name;
      try {
        name = Uri.decodeComponent(rawSegment);
      } catch (_) {
        name = Uri.decodeFull(rawSegment);
      }
      final lower = name.toLowerCase();
      if (!lower.endsWith('.portfolio') && !lower.endsWith('.xml')) continue;

      final etag = resp.findAllElements('getetag', namespace: '*').firstOrNull?.innerText.trim();
      final lenStr =
          resp.findAllElements('getcontentlength', namespace: '*').firstOrNull?.innerText.trim();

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
    final streamed = await _http.send(req).timeout(const Duration(seconds: 25));
    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      await streamed.stream.drain<void>();
      throw const FormatException(
        'Sécurité WebDAV : redirection HTTP bloquée (protège vos identifiants).',
      );
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      await streamed.stream.drain<void>();
      throw Exception('Erreur téléchargement WebDAV (${streamed.statusCode})');
    }
    final builder = BytesBuilder(copy: false);
    int total = 0;
    await for (final chunk in streamed.stream) {
      total += chunk.length;
      if (total > maxDownloadBytes) {
        throw const FormatException(
          'Fichier WebDAV trop volumineux (> 100 Mo).',
        );
      }
      builder.add(chunk);
    }
    return (builder.toBytes(), streamed.headers['etag']);
  }

  /// Uploads a `.portfolio` file via HTTP PUT (with redirects strictly disabled).
  Future<String?> uploadFile({
    required String baseUrl,
    required String fileName,
    required Uint8List bytes,
    required String username,
    required String password,
    String? expectedEtag,
  }) async {
    _validateHttpsUrl(baseUrl);
    final targetUri = _resolveFileUri(baseUrl, fileName);
    final headers = <String, String>{
      ..._authHeaders(username, password),
      'Content-Type': 'application/octet-stream',
      if (expectedEtag != null && expectedEtag.isNotEmpty) 'If-Match': expectedEtag,
    };

    final req = http.Request('PUT', targetUri)
      ..followRedirects = false
      ..headers.addAll(headers)
      ..bodyBytes = bytes;
    final streamed = await _http.send(req).timeout(const Duration(seconds: 25));
    // Always drain response stream so the underlying TCP socket is returned to the pool.
    await streamed.stream.drain<void>();

    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      throw const FormatException(
        'Sécurité WebDAV : redirection HTTP bloquée lors de l\'envoi.',
      );
    }
    if (streamed.statusCode == 412) {
      throw const WebDavConflictException(
        'Conflit WebDAV (412) : le fichier distant a été modifié par un autre appareil.',
      );
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception('Erreur upload WebDAV (${streamed.statusCode})');
    }
    final putEtag = streamed.headers['etag'];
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

  /// Queries the latest ETag for [fileHrefOrName] via HTTP HEAD (redirects disabled).
  Future<String?> fetchEtag({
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
    try {
      final streamed = await _http.send(req).timeout(const Duration(seconds: 10));
      await streamed.stream.drain<void>();
      if (streamed.statusCode >= 200 && streamed.statusCode < 300) {
        final etag = streamed.headers['etag'];
        return (etag != null && etag.isNotEmpty) ? etag : null;
      }
    } catch (_) {
      // Server may not support HEAD or ETag — return null rather than a stale ETag.
    }
    return null;
  }

  Uri _resolveFileUri(String baseUrl, String hrefOrName) {
    final base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/');
    // RFC 3986 resolution via Uri.resolve preserves percent-encoding on leading-slash
    // PROPFIND <D:href> values (e.g., `/dav/My%20Portfolio.portfolio` stays `%20`,
    // never double-encoded to `%2520` as Uri.replace(path: ...) would do), while still
    // safely encoding unencoded spaces/UTF-8 accents and supporting full & relative URLs.
    final resolved = base.resolve(hrefOrName);

    // Strict SSRF & HTTP-downgrade protection: never send Basic Auth credentials
    // over cleartext HTTP or to a different host/port than the configured WebDAV server!
    if (resolved.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'Sécurité WebDAV : redirection vers un protocole non HTTPS bloquée.',
      );
    }
    if (resolved.host.toLowerCase() != base.host.toLowerCase() || resolved.port != base.port) {
      throw const FormatException(
        'Sécurité WebDAV : redirection vers un hôte externe bloquée.',
      );
    }
    return resolved;
  }
}
