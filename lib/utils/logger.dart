import 'package:flutter/foundation.dart';

/// Centralized application logger.
///
/// All debug/trace output goes through here so it can be disabled in
/// production builds with a single flag. By default output is enabled only
/// when [kDebugMode] is true, meaning release/prod builds emit no debug or
/// log messages to the console. Override [enabled] at runtime if needed.
class Logger {
  /// Whether debug output is enabled. Defaults to [kDebugMode], so debug
  /// messages are shown in debug/profile builds and hidden in release.
  static bool enabled = kDebugMode;

  static void _write(String message) {
    if (enabled) {
      debugPrint(message);
    }
  }

  /// Log a debug message. Only printed when [enabled] is true.
  static void d(Object? object, {String? name}) {
    if (enabled) {
      final tag = name == null ? '' : '$name ';
      _write('$tag$object');
    }
  }

  /// Log an informational message. Only printed when [enabled] is true.
  static void i(Object? object, {String? name}) => d(object, name: name);

  /// Log a warning message. Only printed when [enabled] is true.
  static void w(Object? object, {String? name}) => d(object, name: name);

  /// Log an error message with an optional stack trace. Only printed when
  /// [enabled] is true.
  static void e(Object? object, {String? name, StackTrace? stackTrace}) {
    if (enabled) {
      final tag = name == null ? '' : '$name ';
      _write('$tag$object');
      if (stackTrace != null) {
        _write(stackTrace.toString());
      }
    }
  }
}
