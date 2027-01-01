import 'dart:collection';
import '../l10n/l10n_ext.dart';

enum AppLogLevel { info, warn, error }

class AppLogEntry {
  final DateTime timestamp;
  final AppLogLevel level;
  final String tag;
  final String message;

  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
  });

  String format() {
    final ts = timestamp.toIso8601String().substring(0, 19);
    final lvl = level.name.toUpperCase().padRight(5);
    return '[$ts] $lvl [$tag] ${AppLogger.sanitizeMessage(message)}';
  }
}

/// Lightweight in-memory structured logger (ring buffer, strictly local).
/// Scrubs URLs, emails, filesystem paths, auth headers, and ISINs before export
/// so users can safely share diagnostic logs in GitHub bug reports.
class AppLogger {
  static const int _maxEntries = 200;
  static final Queue<AppLogEntry> _buffer = Queue<AppLogEntry>();

  static final RegExp _authHeaderRe = RegExp(
    r'(Authorization\s*:\s*)(Basic|Bearer)\s+[A-Za-z0-9\-._~+/]+=*',
    caseSensitive: false,
  );
  static final RegExp _quotedUriRe = RegExp(
    r'''(['"])(?:(?:https?|content|file|webdavs?|ftps?|davs?|smb|sftp)://[^'"\r\n]+)\1''',
    caseSensitive: false,
  );
  static final RegExp _spaceUriRe = RegExp(
    r'(?:content|file):///?'
    r'(?:(?:[^\s\)\]\[\x27",<>;/\\]+[/\\]|[^\s\)\]\[\x27",<>;./\\]+(?:[ ]+[^\s\)\]\[\x27",<>;./\\]+){1,6}[/\\])+'
    r'(?:[^\s\)\]\[\x27",<>;./\\]+(?:[ ]+[^\s\)\]\[\x27",<>;./\\]+){1,6}\.[A-Za-z0-9]{1,10}(?:\.[A-Za-z0-9]{1,10})*|[^\s\)\]\[\x27",<>]+)?'
    r'|[^\s\)\]\[\x27",<>;./\\]+(?:[ ]+[^\s\)\]\[\x27",<>;./\\]+){1,6}\.[A-Za-z0-9]{1,10}(?:\.[A-Za-z0-9]{1,10})*'
    r'|[^\s\)\]\[\x27",<>]+)',
    caseSensitive: false,
  );
  static final RegExp _urlRe = RegExp(
    r'(?:https?|webdavs?|ftps?|davs?|smb|sftp)://[^\s\)\]\[\x27",<>]+',
    caseSensitive: false,
  );
  static final RegExp _emailRe = RegExp(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}');
  static final RegExp _quotedPathRe = RegExp(
    r'''(['"])(?:(?:/(?:data|storage|sdcard|home|Users|var|tmp|mnt|private|Volumes)/|[A-Za-z]:\\)[^'"\r\n]+)\1''',
  );
  static final RegExp _pathRe = RegExp(
    r'(?:/(?:data|storage|sdcard|home|Users|var|tmp|mnt|private|Volumes)/|[A-Za-z]:\\)'
    r'(?:(?:[^\s\)\]\[\x27",<>;:/\\]+[/\\]|[^\s\)\]\[\x27",<>;:./\\]+(?:[ ]+[^\s\)\]\[\x27",<>;:./\\]+){1,6}[/\\])+'
    r'(?:[^\s\)\]\[\x27",<>;:./\\]+(?:[ ]+[^\s\)\]\[\x27",<>;:./\\]+){1,6}\.[A-Za-z0-9]{1,10}(?:\.[A-Za-z0-9]{1,10})*|[^\s\)\]\[\x27",<>;:]+)?'
    r'|[^\s\)\]\[\x27",<>;:./\\]+(?:[ ]+[^\s\)\]\[\x27",<>;:./\\]+){1,6}\.[A-Za-z0-9]{1,10}(?:\.[A-Za-z0-9]{1,10})*'
    r'|[^\s\)\]\[\x27",<>;:]+)',
  );
  static final RegExp _failedHostLookupRe = RegExp(
    r'''(Failed host lookup\s*:\s*['"]?)(?!\[(?:HOST|URL|PATH|EMAIL)_REDACTED\])([^\s'",)\]]+)(['"]?)''',
    caseSensitive: false,
  );
  static final RegExp _hostFieldRe = RegExp(
    r'''(\b(?:address|host|hostname|server)\s*[=:]\s*['"]?)(?!\[(?:HOST|URL|PATH|EMAIL)_REDACTED\])(\[[0-9A-Fa-f:]+\]|[A-Za-z0-9.\-:]+)(['"]?)''',
    caseSensitive: false,
  );
  static final RegExp _ipAddrRe = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b');
  static final RegExp _hostPortRe = RegExp(
    r'\b(?:[a-zA-Z0-9](?:[a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,24}:\d{1,5}\b',
  );
  static final RegExp _networkExceptionMarkerRe = RegExp(
    r'\b(?:SocketException|HandshakeException|TlsException|HttpException|ClientException)\b',
  );
  static final RegExp _bareHostRe = RegExp(
    r'\b(?:[a-zA-Z0-9](?:[a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,24}\b',
  );
  static const Set<String> _nonHostExtensions = {
    'dart',
    'portfolio',
    'xml',
    'json',
    'bak',
    'tmp',
    'pdf',
    'txt',
    'csv',
    'zip',
    'kt',
    'swift',
  };
  static final RegExp _isinRe = RegExp(r'\b[A-Z]{2}[A-Z0-9]{9}[0-9]\b');

  static List<AppLogEntry> get entries => List<AppLogEntry>.unmodifiable(_buffer);

  /// Scrubs sensitive data (URLs/SAF URIs/hosts, emails, local paths, Authorization headers, ISINs).
  static String sanitizeMessage(String raw) {
    var out = raw
        .replaceAllMapped(_authHeaderRe, (m) => '${m.group(1)}[REDACTED]')
        .replaceAllMapped(_quotedUriRe, (m) => '${m.group(1)}[URL_REDACTED]${m.group(1)}')
        .replaceAll(_spaceUriRe, '[URL_REDACTED]')
        .replaceAll(_urlRe, '[URL_REDACTED]')
        .replaceAll(_emailRe, '[EMAIL_REDACTED]')
        .replaceAllMapped(_quotedPathRe, (m) => '${m.group(1)}[PATH_REDACTED]${m.group(1)}')
        .replaceAll(_pathRe, '[PATH_REDACTED]')
        .replaceAllMapped(
          _failedHostLookupRe,
          (m) => '${m.group(1)}[HOST_REDACTED]${m.group(3)}',
        )
        .replaceAllMapped(
          _hostFieldRe,
          (m) => '${m.group(1)}[HOST_REDACTED]${m.group(3)}',
        )
        .replaceAll(_ipAddrRe, '[HOST_REDACTED]')
        .replaceAll(_hostPortRe, '[HOST_REDACTED]');

    if (_networkExceptionMarkerRe.hasMatch(out)) {
      out = out.replaceAllMapped(_bareHostRe, (m) {
        final token = m.group(0)!;
        final lower = token.toLowerCase();
        final ext = lower.substring(lower.lastIndexOf('.') + 1);
        if (_nonHostExtensions.contains(ext) || lower.startsWith('com.portfoliopulse')) {
          return token;
        }
        return '[HOST_REDACTED]';
      });
    }

    return out.replaceAll(_isinRe, '[ISIN_REDACTED]');
  }

  static void info(String tag, String message) => _add(AppLogLevel.info, tag, message);

  static void warn(String tag, String message, [Object? error]) => _add(
        AppLogLevel.warn,
        tag,
        error != null ? '$message (${error.runtimeType}: $error)' : message,
      );

  static void error(String tag, String message, [Object? error]) => _add(
        AppLogLevel.error,
        tag,
        error != null ? '$message (${error.runtimeType}: $error)' : message,
      );

  static void _add(AppLogLevel level, String tag, String message) {
    if (_buffer.length >= _maxEntries) {
      _buffer.removeFirst();
    }
    _buffer.addLast(
      AppLogEntry(
        timestamp: DateTime.now(),
        level: level,
        tag: tag,
        message: sanitizeMessage(message),
      ),
    );
  }

  static void clear() => _buffer.clear();

  static String exportAnonymizedText({String? emptyPlaceholder}) {
    if (_buffer.isEmpty) {
      return emptyPlaceholder ?? currentAppL10n.diagEmptyLogPlaceholder;
    }
    return _buffer.map((e) => e.format()).join('\n');
  }
}
