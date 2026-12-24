// BgmLogger
// Unified 4-level (v/i/w/e) logging facade backed by console output and local
// file persistence.

import 'dart:developer' as developer;

import 'LogEntry.dart';
import 'LogFileStore.dart';
import 'LogLevel.dart';

/// Application logger supporting `v` (verbose), `i` (info), `w` (warning),
/// and `e` (error) levels.
///
/// Logs are written both to the Dart developer console and to [LogFileStore]
/// for inspection and export from Settings.
class BgmLogger {
  /// Unified logging subsystem identifier.
  static const String subsystem = 'm20.bgm.downloader.v5';

  /// Default application-level logger (`moduleName == "App"`).
  static final BgmLogger shared = BgmLogger(moduleName: 'App');

  static final RegExp _stackFramePattern = RegExp(
    r'^#\d+\s+([^\s(]+)(?:\s+[^\s(]+)?\s+\(([^()]+):(\d+)(?::\d+)?\)$',
  );

  /// Module or component tag recorded on every log entry.
  final String moduleName;

  /// Minimum level recorded; messages below this level are ignored.
  final LogLevel minimumLevel;

  final LogFileStore _store;

  factory BgmLogger({
    String moduleName = 'App',
    LogLevel minimumLevel = LogLevel.verbose,
    LogFileStore? store,
  }) {
    final trimmed = moduleName.trim();
    return BgmLogger._(
      moduleName: trimmed.isEmpty ? 'App' : trimmed,
      minimumLevel: minimumLevel,
      store: store ?? LogFileStore.shared,
    );
  }

  /// Creates a logger tagged with the given module name.
  factory BgmLogger.module(
    String name, {
    LogLevel minimumLevel = LogLevel.verbose,
    LogFileStore? store,
  }) {
    return BgmLogger(
      moduleName: name,
      minimumLevel: minimumLevel,
      store: store,
    );
  }

  const BgmLogger._({
    required this.moduleName,
    required this.minimumLevel,
    required this._store,
  });

  /// Initializes persistence and runs retention cleanup on the shared store.
  static Future<void> prepareStorage() => LogFileStore.shared.prepare();

  /// Logs a verbose (`v`) message.
  void v(String message, {String? file, String? function, int? line}) => log(
    LogLevel.verbose,
    message,
    file: file,
    function: function,
    line: line,
  );

  /// Logs an info (`i`) message.
  void i(String message, {String? file, String? function, int? line}) =>
      log(LogLevel.info, message, file: file, function: function, line: line);

  /// Logs a warning (`w`) message, optionally appending an [error].
  void w(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    String? file,
    String? function,
    int? line,
  }) => log(
    LogLevel.warning,
    message,
    error: error,
    stackTrace: stackTrace,
    file: file,
    function: function,
    line: line,
  );

  /// Logs an error (`e`) message, optionally appending an [error].
  void e(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    String? file,
    String? function,
    int? line,
  }) => log(
    LogLevel.error,
    message,
    error: error,
    stackTrace: stackTrace,
    file: file,
    function: function,
    line: line,
  );

  /// Descriptive alias for [v].
  void verbose(String message, {String? file, String? function, int? line}) =>
      log(
        LogLevel.verbose,
        message,
        file: file,
        function: function,
        line: line,
      );

  /// Descriptive alias for [i].
  void info(String message, {String? file, String? function, int? line}) =>
      log(LogLevel.info, message, file: file, function: function, line: line);

  /// Descriptive alias for [w].
  void warning(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    String? file,
    String? function,
    int? line,
  }) => log(
    LogLevel.warning,
    message,
    error: error,
    stackTrace: stackTrace,
    file: file,
    function: function,
    line: line,
  );

  /// Descriptive alias for [e].
  void error(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    String? file,
    String? function,
    int? line,
  }) => log(
    LogLevel.error,
    message,
    error: error,
    stackTrace: stackTrace,
    file: file,
    function: function,
    line: line,
  );

  /// Logs [message] at [level] when `level >= minimumLevel`.
  void log(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    String? file,
    String? function,
    int? line,
  }) {
    if (level < minimumLevel) {
      return;
    }

    var resolvedMessage = message;
    if (error != null) {
      final description = error.toString().trim();
      resolvedMessage += description.isNotEmpty
          ? ' | $description'
          : ' | $error';
    }

    final caller = (file != null && function != null && line != null)
        ? (file: file, function: function, line: line)
        : _resolveCaller(StackTrace.current);

    final entry = LogEntry(
      level: level,
      module: moduleName,
      message: resolvedMessage,
      file: file ?? caller.file,
      function: function ?? caller.function,
      line: line ?? caller.line,
    );

    developer.log(
      '${entry.level.prefix} [${entry.module}] [${entry.location}] '
      '${entry.message}',
      name: '$subsystem.${entry.module}',
      level: _developerLevel(entry.level),
      error: error,
      stackTrace: stackTrace,
    );
    _store.append(entry);
  }

  static ({String file, String function, int line}) _resolveCaller(
    StackTrace stackTrace,
  ) {
    final lines = stackTrace.toString().split('\n');
    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      final match = _stackFramePattern.firstMatch(trimmed);
      if (match == null) {
        continue;
      }
      final uri = match.group(2)!;
      if (uri.endsWith('BgmLogger.dart')) {
        continue;
      }
      final slashIndex = uri.lastIndexOf('/');
      final fileName = slashIndex == -1 ? uri : uri.substring(slashIndex + 1);
      final lineNumber = int.tryParse(match.group(3)!) ?? 0;
      return (file: fileName, function: match.group(1)!, line: lineNumber);
    }
    return (file: 'unknown', function: '', line: 0);
  }

  static int _developerLevel(LogLevel level) => switch (level) {
    LogLevel.verbose => 500,
    LogLevel.info => 800,
    LogLevel.warning => 900,
    LogLevel.error => 1000,
  };
}
