// BgmLogger
// Log severity levels: v (verbose), i (info), w (warning), e (error).

/// Log severity levels ordered by increasing severity.
enum LogLevel implements Comparable<LogLevel> {
  verbose(0, tag: 'v', shortCode: 'V', displayName: 'V · 详细'),
  info(1, tag: 'i', shortCode: 'I', displayName: 'I · 信息'),
  warning(2, tag: 'w', shortCode: 'W', displayName: 'W · 警告'),
  error(3, tag: 'e', shortCode: 'E', displayName: 'E · 错误');

  const LogLevel(
    this.severity, {
    required this.tag,
    required this.shortCode,
    required this.displayName,
  });

  /// Numeric severity rank (`0` verbose through `3` error).
  final int severity;

  /// Lowercase single-letter tag (`v`, `i`, `w`, `e`).
  final String tag;

  /// Uppercase single-letter badge (`V`, `I`, `W`, `E`).
  final String shortCode;

  /// Localized Chinese label for UI presentation.
  final String displayName;

  /// Bracketed prefix used in formatted log lines.
  String get prefix => '[$shortCode]';

  /// Parses a serialized numeric [value] back into a [LogLevel].
  static LogLevel fromSeverity(int value) => switch (value) {
    0 => LogLevel.verbose,
    1 => LogLevel.info,
    2 => LogLevel.warning,
    3 => LogLevel.error,
    _ => throw FormatException('Unknown LogLevel severity: $value'),
  };

  @override
  int compareTo(LogLevel other) => severity.compareTo(other.severity);

  bool operator <(LogLevel other) => severity < other.severity;
  bool operator <=(LogLevel other) => severity <= other.severity;
  bool operator >(LogLevel other) => severity > other.severity;
  bool operator >=(LogLevel other) => severity >= other.severity;
}
