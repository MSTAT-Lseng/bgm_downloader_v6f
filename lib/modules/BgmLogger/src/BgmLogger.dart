// BgmLogger
// Unified 4-level (v/i/w/e) logging facade backed by console output.
// TODO: Persist structured entries to LogFileStore once file persistence is implemented.

import 'dart:developer' as developer;

import 'LogLevel.dart';

/// Application logger supporting `v` (verbose), `i` (info), `w` (warning),
/// and `e` (error) levels.
class BgmLogger {
  /// Unified logging subsystem identifier.
  static const String subsystem = 'm20.bgm.downloader.v5';

  /// Default application-level logger (`moduleName == "App"`).
  static final BgmLogger shared = BgmLogger(moduleName: 'App');

  /// Module or component tag recorded on every log entry.
  final String moduleName;

  /// Minimum level recorded; messages below this level are ignored.
  final LogLevel minimumLevel;

  factory BgmLogger({
    String moduleName = 'App',
    LogLevel minimumLevel = LogLevel.verbose,
  }) {
    final trimmed = moduleName.trim();
    return BgmLogger._(
      moduleName: trimmed.isEmpty ? 'App' : trimmed,
      minimumLevel: minimumLevel,
    );
  }

  /// Creates a logger tagged with the given module name.
  factory BgmLogger.module(
    String name, {
    LogLevel minimumLevel = LogLevel.verbose,
  }) {
    return BgmLogger(moduleName: name, minimumLevel: minimumLevel);
  }

  const BgmLogger._({required this.moduleName, required this.minimumLevel});

  /// Triggers asynchronous retention cleanup on the shared log store.
  static void prepareStorage() {
    // TODO: Trigger retention cleanup on LogFileStore once file persistence is implemented.
  }

  /// Logs a verbose (`v`) message.
  void v(String message) => log(LogLevel.verbose, message);

  /// Logs an info (`i`) message.
  void i(String message) => log(LogLevel.info, message);

  /// Logs a warning (`w`) message, optionally appending an [error].
  void w(String message, {Object? error, StackTrace? stackTrace}) =>
      log(LogLevel.warning, message, error: error, stackTrace: stackTrace);

  /// Logs an error (`e`) message, optionally appending an [error].
  void e(String message, {Object? error, StackTrace? stackTrace}) =>
      log(LogLevel.error, message, error: error, stackTrace: stackTrace);

  /// Descriptive alias for [v].
  void verbose(String message) => log(LogLevel.verbose, message);

  /// Descriptive alias for [i].
  void info(String message) => log(LogLevel.info, message);

  /// Descriptive alias for [w].
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      log(LogLevel.warning, message, error: error, stackTrace: stackTrace);

  /// Descriptive alias for [e].
  void error(String message, {Object? error, StackTrace? stackTrace}) =>
      log(LogLevel.error, message, error: error, stackTrace: stackTrace);

  /// Logs [message] at [level] when `level >= minimumLevel`.
  void log(
    LogLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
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

    developer.log(
      '${level.prefix} [$moduleName] $resolvedMessage',
      name: '$subsystem.$moduleName',
      level: _developerLevel(level),
      error: error,
      stackTrace: stackTrace,
    );

    // TODO: Persist LogEntry to LogFileStore once file persistence is implemented.
  }

  static int _developerLevel(LogLevel level) => switch (level) {
    LogLevel.verbose => 500,
    LogLevel.info => 800,
    LogLevel.warning => 900,
    LogLevel.error => 1000,
  };
}
