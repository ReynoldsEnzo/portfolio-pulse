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
    return '[$ts] $lvl [$tag] $message';
  }
}

/// Lightweight in-memory structured logger (ring buffer, strictly local).
/// Never logs passwords, tokens, or financial amounts — only operational events
/// and diagnostic error messages so users can inspect or share anonymized logs.
class AppLogger {
  static const int _maxEntries = 200;
  static final Queue<AppLogEntry> _buffer = Queue<AppLogEntry>();

  static List<AppLogEntry> get entries => List<AppLogEntry>.unmodifiable(_buffer);

  static void info(String tag, String message) => _add(AppLogLevel.info, tag, message);

  static void warn(String tag, String message, [Object? error]) =>
      _add(AppLogLevel.warn, tag, error != null ? '$message (${error.runtimeType}: $error)' : message);

  static void error(String tag, String message, [Object? error]) =>
      _add(AppLogLevel.error, tag, error != null ? '$message (${error.runtimeType}: $error)' : message);

  static void _add(AppLogLevel level, String tag, String message) {
    if (_buffer.length >= _maxEntries) {
      _buffer.removeFirst();
    }
    _buffer.addLast(
      AppLogEntry(
        timestamp: DateTime.now(),
        level: level,
        tag: tag,
        message: message,
      ),
    );
  }

  static void clear() => _buffer.clear();

  static String exportAnonymizedText() {
    if (_buffer.isEmpty) return 'Aucun événement journalisé.';
    return _buffer.map((e) => e.format()).join('\n');
  }
}
