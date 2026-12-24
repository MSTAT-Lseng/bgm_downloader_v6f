// BgmLogger
// Structured log record persisted to disk and rendered in the log viewer.

import 'dart:math' as math;

import 'LogLevel.dart';

/// Single structured log event recorded by `BgmLogger`.
class LogEntry {
  static final math.Random _random = math.Random.secure();

  final String id;
  final DateTime timestamp;
  final LogLevel level;
  final String module;
  final String message;
  final String file;
  final String function;
  final int line;

  LogEntry({
    String? id,
    DateTime? timestamp,
    required this.level,
    required this.module,
    required this.message,
    required this.file,
    required this.function,
    required this.line,
  }) : id = id ?? generateId(),
       timestamp = timestamp ?? DateTime.now();

  /// Generates a random RFC 4122 version 4 UUID string.
  static String generateId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  factory LogEntry.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final rawTimestamp = json['timestamp'];
    final rawLevel = json['level'];
    final module = json['module'];
    final message = json['message'];
    final file = json['file'];
    final function = json['function'];
    final rawLine = json['line'];

    if (id is! String ||
        rawTimestamp is! num ||
        rawLevel is! num ||
        module is! String ||
        message is! String ||
        file is! String ||
        function is! String ||
        rawLine is! num) {
      throw const FormatException('Invalid LogEntry JSON payload.');
    }

    return LogEntry(
      id: id,
      timestamp: DateTime.fromMillisecondsSinceEpoch(rawTimestamp.toInt()),
      level: LogLevel.fromSeverity(rawLevel.toInt()),
      module: module,
      message: message,
      file: file,
      function: function,
      line: rawLine.toInt(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'timestamp': timestamp.millisecondsSinceEpoch,
    'level': level.severity,
    'module': module,
    'message': message,
    'file': file,
    'function': function,
    'line': line,
  };

  /// Source file name and line number, e.g. `CalendarClient.dart:63`.
  String get location => '$file:$line';

  /// Full local timestamp string (`yyyy-MM-dd HH:mm:ss.SSS`).
  String get formattedTimestamp => LogTimestampFormatter.fullString(timestamp);

  /// Compact local timestamp string (`MM-dd HH:mm:ss.SSS`) for list rows.
  String get compactTimestamp => LogTimestampFormatter.compactString(timestamp);

  /// Single-line textual representation suitable for plain-text export.
  String get formattedLine {
    final singleLineMessage = message
        .replaceAll('\r\n', '\n')
        .replaceAll('\n', r' \n ');
    return '$formattedTimestamp ${level.prefix} [$module] [$location] '
        '$singleLineMessage';
  }

  /// Multi-line representation suitable for copying or sharing a single entry.
  String get formattedDetail =>
      '时间：$formattedTimestamp\n'
      '级别：${level.displayName}\n'
      '模块：$module\n'
      '位置：$location\n'
      '函数：$function\n'
      '内容：\n'
      '$message';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LogEntry &&
            other.id == id &&
            other.timestamp.millisecondsSinceEpoch ==
                timestamp.millisecondsSinceEpoch &&
            other.level == level &&
            other.module == module &&
            other.message == message &&
            other.file == file &&
            other.function == function &&
            other.line == line;
  }

  @override
  int get hashCode => Object.hash(
    id,
    timestamp.millisecondsSinceEpoch,
    level,
    module,
    message,
    file,
    function,
    line,
  );
}

/// Timestamp formatting helpers used for log display and daily file naming.
abstract final class LogTimestampFormatter {
  static final RegExp _dayKeyPattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  /// Formats [date] in local time as `yyyy-MM-dd HH:mm:ss.SSS`.
  static String fullString(DateTime date) {
    final local = date.toLocal();
    return '${_pad4(local.year)}-${_pad2(local.month)}-${_pad2(local.day)} '
        '${_pad2(local.hour)}:${_pad2(local.minute)}:${_pad2(local.second)}.'
        '${_pad3(local.millisecond)}';
  }

  /// Formats [date] in local time as `MM-dd HH:mm:ss.SSS`.
  static String compactString(DateTime date) {
    final local = date.toLocal();
    return '${_pad2(local.month)}-${_pad2(local.day)} '
        '${_pad2(local.hour)}:${_pad2(local.minute)}:${_pad2(local.second)}.'
        '${_pad3(local.millisecond)}';
  }

  /// Formats [date] in local time as `yyyy-MM-dd`.
  static String dayKey(DateTime date) {
    final local = date.toLocal();
    return '${_pad4(local.year)}-${_pad2(local.month)}-${_pad2(local.day)}';
  }

  /// Parses a `yyyy-MM-dd` day key into a local [DateTime], or `null` when
  /// [text] is invalid.
  static DateTime? parseDayKey(String text) {
    final match = _dayKeyPattern.firstMatch(text);
    if (match == null) {
      return null;
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  /// Formats [date] in local time as `yyyyMMdd-HHmmss`.
  static String exportFileNameStamp(DateTime date) {
    final local = date.toLocal();
    return '${_pad4(local.year)}${_pad2(local.month)}${_pad2(local.day)}-'
        '${_pad2(local.hour)}${_pad2(local.minute)}${_pad2(local.second)}';
  }

  static String _pad2(int value) => value.toString().padLeft(2, '0');
  static String _pad3(int value) => value.toString().padLeft(3, '0');
  static String _pad4(int value) => value.toString().padLeft(4, '0');
}
