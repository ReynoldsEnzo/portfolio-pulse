import 'dart:collection';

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
  static final RegExp _urlRe = RegExp(r'https?://[^\s\)\]\x27",<>]+', caseSensitive: false);
  static final RegExp _emailRe = RegExp(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}');
  static final RegExp _pathRe = RegExp(
    r'(?:/(?:data|storage|home|Users|var|tmp|mnt)/|[A-Za-z]:\\)[^\s\)\]\x27",<>]+',
  );
  static final RegExp _isinRe = RegExp(r'\b[A-Z]{2}[A-Z0-9]{9}[0-9]\b');

  static List<AppLogEntry> get entries => List<AppLogEntry>.unmodifiable(_buffer);

  /// Scrubs sensitive data (URLs/hosts, emails, local paths, Authorization headers, ISINs).
  static String sanitizeMessage(String raw) {
    return raw
        .replaceAllMapped(_authHeaderRe, (m) => '${m.group(1)}[REDACTED]')
        .replaceAll(_urlRe, '[URL_REDACTED]')
        .replaceAll(_emailRe, '[EMAIL_REDACTED]')
        .replaceAll(_pathRe, '[PATH_REDACTED]')
        .replaceAll(_isinRe, '[ISIN_REDACTED]');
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

  static String exportAnonymizedText() {
    if (_buffer.isEmpty) return 'Aucun événement journalisé.';
    return _buffer.map((e) => e.format()).join('\n');
  }
}
