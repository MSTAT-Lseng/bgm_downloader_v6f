// BgmLogger
// Daily JSON-Lines local log store with automatic age and total-size retention.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'LogEntry.dart';
import 'LogLevel.dart';

/// Automatic retention limits applied to persisted log files.
class LogRetentionPolicy {
  /// Maximum age of individual log entries, in hours (clamped to at least 1).
  final int maxAgeHours;

  /// Maximum combined size (in bytes) of all retained log files (clamped to at
  /// least 64 KiB).
  final int maxTotalBytes;

  static const int minAgeHours = 1;
  static const int minTotalBytes = 64 * 1024;
  static const int defaultAgeHours = 24;
  static const int defaultTotalBytes = 5 * 1024 * 1024;

  static const LogRetentionPolicy defaultPolicy = LogRetentionPolicy();

  const LogRetentionPolicy({
    int maxAgeHours = defaultAgeHours,
    int maxTotalBytes = defaultTotalBytes,
  }) : maxAgeHours = maxAgeHours < minAgeHours ? minAgeHours : maxAgeHours,
       maxTotalBytes = maxTotalBytes < minTotalBytes
           ? minTotalBytes
           : maxTotalBytes;

  LogRetentionPolicy copyWith({int? maxAgeHours, int? maxTotalBytes}) {
    return LogRetentionPolicy(
      maxAgeHours: maxAgeHours ?? this.maxAgeHours,
      maxTotalBytes: maxTotalBytes ?? this.maxTotalBytes,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LogRetentionPolicy &&
            other.maxAgeHours == maxAgeHours &&
            other.maxTotalBytes == maxTotalBytes;
  }

  @override
  int get hashCode => Object.hash(maxAgeHours, maxTotalBytes);
}

/// Filter parameters captured with a log read or export request.
class LogEntryQuery {
  final LogLevel? level;
  final String? module;
  final String keyword;

  const LogEntryQuery({this.level, this.module, this.keyword = ''});

  bool matches(LogEntry entry) {
    if (level != null && entry.level != level) {
      return false;
    }
    if (module != null && entry.module != module) {
      return false;
    }
    if (keyword.isEmpty) {
      return true;
    }
    final query = keyword.toLowerCase();
    return entry.message.toLowerCase().contains(query) ||
        entry.module.toLowerCase().contains(query) ||
        entry.file.toLowerCase().contains(query) ||
        entry.function.toLowerCase().contains(query);
  }
}

/// One decoded page returned by [LogReadSnapshot.loadPage].
class LogReadPage {
  final List<LogEntry> entries;
  final int? nextOffset;

  const LogReadPage({required this.entries, required this.nextOffset});
}

/// Immutable JSONL file bytes and a compact index shared across page requests.
///
/// The index preserves newest-first timestamp/UUID ordering and the full module
/// filter menu without holding every decoded log message in memory.
class LogReadSnapshot {
  final List<Uint8List> _files;
  final List<_SnapshotRecord> _records;
  final int _retentionHours;

  /// Sorted unique module names present in the snapshot.
  final List<String> availableModules;

  /// Combined byte size of all snapshotted files.
  final int totalDiskBytes;

  /// Total indexed entry count at snapshot capture time.
  int get totalCount => _records.length;

  LogReadSnapshot._({
    required this._files,
    required this._records,
    required this._retentionHours,
    required this.availableModules,
    required this.totalDiskBytes,
  });

  /// Builds an immutable snapshot from raw daily JSONL file payloads.
  factory LogReadSnapshot.fromFiles({
    required List<Uint8List> files,
    required int retentionHours,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final cutoffMs =
        reference.millisecondsSinceEpoch -
        retentionHours * Duration.millisecondsPerHour;

    var totalBytes = 0;
    final records = <_SnapshotRecord>[];
    final modules = <String>{};

    for (var fileIndex = 0; fileIndex < files.length; fileIndex++) {
      final data = files[fileIndex];
      totalBytes += data.length;
      var start = 0;

      void indexLine(int end) {
        if (start >= end) {
          return;
        }
        final header = _decodeHeader(data, start, end);
        if (header == null || header.timestampMs < cutoffMs) {
          return;
        }
        records.add(
          _SnapshotRecord(
            fileIndex: fileIndex,
            start: start,
            end: end,
            id: header.id,
            timestampMs: header.timestampMs,
            level: header.level,
            module: header.module,
          ),
        );
        modules.add(header.module);
      }

      for (var i = 0; i < data.length; i++) {
        if (data[i] == 0x0A) {
          indexLine(i);
          start = i + 1;
        }
      }
      indexLine(data.length);
    }

    records.sort((a, b) {
      if (a.timestampMs != b.timestampMs) {
        return b.timestampMs.compareTo(a.timestampMs);
      }
      return b.id.compareTo(a.id);
    });

    final sortedModules = modules.toList()..sort();
    return LogReadSnapshot._(
      files: List<Uint8List>.unmodifiable(files),
      records: List<_SnapshotRecord>.unmodifiable(records),
      retentionHours: retentionHours,
      availableModules: List<String>.unmodifiable(sortedModules),
      totalDiskBytes: totalBytes,
    );
  }

  /// Counts retained entries whose timestamp is at or after [since].
  int retainedCount({required DateTime since}) {
    final cutoffMs = since.millisecondsSinceEpoch;
    // Records are newest-first; binary search keeps viewer summaries cheap.
    var lower = 0;
    var upper = _records.length;
    while (lower < upper) {
      final middle = lower + ((upper - lower) >> 1);
      if (_records[middle].timestampMs >= cutoffMs) {
        lower = middle + 1;
      } else {
        upper = middle;
      }
    }
    return lower;
  }

  /// Decodes up to [limit] entries matching [query] starting at [after].
  LogReadPage loadPage({
    int after = 0,
    required int limit,
    required LogEntryQuery query,
    DateTime? now,
  }) {
    final effectiveLimit = math.max(1, limit);
    final reference = now ?? DateTime.now();
    final cutoffMs =
        reference.millisecondsSinceEpoch -
        _retentionHours * Duration.millisecondsPerHour;

    final entries = <LogEntry>[];
    var next = after;
    while (next < _records.length && entries.length < effectiveLimit) {
      final record = _records[next];
      next++;
      if (record.timestampMs < cutoffMs) {
        continue;
      }
      if (query.level != null && record.level != query.level) {
        continue;
      }
      if (query.module != null && record.module != query.module) {
        continue;
      }
      final entry = _decodeEntry(
        _files[record.fileIndex],
        record.start,
        record.end,
      );
      if (entry != null && query.matches(entry)) {
        entries.add(entry);
      }
    }

    return LogReadPage(
      entries: entries,
      nextOffset: next < _records.length ? next : null,
    );
  }

  /// Collects all entries matching [query] across the entire snapshot.
  List<LogEntry> matchingEntries(LogEntryQuery query, {DateTime? now}) {
    final reference = now ?? DateTime.now();
    final entries = <LogEntry>[];
    int? offset = 0;
    while (offset != null) {
      final page = loadPage(
        after: offset,
        limit: 100,
        query: query,
        now: reference,
      );
      entries.addAll(page.entries);
      offset = page.nextOffset;
    }
    return entries;
  }

  static _RecordHeader? _decodeHeader(Uint8List bytes, int start, int end) {
    try {
      final raw = utf8.decode(Uint8List.sublistView(bytes, start, end));
      final json = jsonDecode(raw);
      if (json is! Map) {
        return null;
      }
      final id = json['id'];
      final timestamp = json['timestamp'];
      final level = json['level'];
      final module = json['module'];
      if (id is! String ||
          timestamp is! num ||
          level is! num ||
          module is! String) {
        return null;
      }
      return _RecordHeader(
        id: id,
        timestampMs: timestamp.toInt(),
        level: LogLevel.fromSeverity(level.toInt()),
        module: module,
      );
    } on FormatException {
      return null;
    }
  }

  static LogEntry? _decodeEntry(Uint8List bytes, int start, int end) {
    try {
      final raw = utf8.decode(Uint8List.sublistView(bytes, start, end));
      final json = jsonDecode(raw);
      if (json is Map<String, dynamic>) {
        return LogEntry.fromJson(json);
      }
      if (json is Map) {
        return LogEntry.fromJson(json.cast<String, dynamic>());
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// Serialized, append-only local file store for [LogEntry] records.
///
/// Entries are persisted as daily UTF-8 JSON Lines files (`bgm-YYYY-MM-DD.jsonl`)
/// under `<applicationCacheDirectory>/BgmDownloader/Logs` by default.
class LogFileStore {
  static final LogFileStore shared = LogFileStore(useSharedPreferences: true);

  static const String filePrefix = 'bgm-';
  static const String fileExtension = '.jsonl';
  static const int _retentionCheckInterval = 50;
  static const String _retentionHoursKey = 'BgmLogger.retentionHours';
  static const String _loggingEnabledKey = 'BgmLogger.loggingEnabled';

  final Directory? _configuredDirectory;
  final Directory? _exportDirectory;
  final bool _useSharedPreferences;

  SharedPreferences? _preferences;
  Directory? _resolvedDirectory;
  LogRetentionPolicy _currentRetentionPolicy;
  bool _currentLoggingEnabled;
  bool _initialized = false;
  bool _disposed = false;

  Future<void> _queueTail = Future<void>.value();
  Timer? _retentionTimer;
  int _writesSinceLastPrune = 0;
  String? _lastWrittenDayKey;

  final StreamController<void> _didClearController =
      StreamController<void>.broadcast();
  final StreamController<void> _didPruneController =
      StreamController<void>.broadcast();

  LogFileStore({
    Directory? directory,
    LogRetentionPolicy retentionPolicy = LogRetentionPolicy.defaultPolicy,
    SharedPreferences? preferences,
    this._useSharedPreferences = false,
    this._exportDirectory,
  }) : _configuredDirectory = directory,
       _preferences = preferences,
       _currentRetentionPolicy = retentionPolicy,
       _currentLoggingEnabled = true {
    if (preferences != null) {
      _applyPreferences(preferences);
    }
  }

  /// Emits after [clearAll] or disabling logging removes persisted log files.
  Stream<void> get onDidClear => _didClearController.stream;

  /// Emits after retention cleanup removes expired or oversized log data.
  Stream<void> get onDidPrune => _didPruneController.stream;

  /// Active retention policy.
  LogRetentionPolicy get retentionPolicy => _currentRetentionPolicy;

  /// Whether new entries are persisted to disk.
  bool get isLoggingEnabled => _currentLoggingEnabled;

  /// Resolves and returns the directory storing daily `.jsonl` log files.
  Future<Directory> resolveDirectory() => _enqueue(() async {
    await _ensureInitializedLocked();
    return _resolvedDirectory!;
  });

  /// Initializes storage/preferences, starts the periodic 60-second retention
  /// timer, and runs an immediate retention pass.
  Future<void> prepare() => _enqueue(() async {
    await _ensureInitializedLocked();
    if (!_disposed && _retentionTimer == null) {
      _retentionTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => unawaited(pruneIfNeeded()),
      );
    }
    await _enforceRetentionLocked(DateTime.now());
  });

  /// Saves the hour limit (clamped to at least 1) and runs immediate cleanup.
  Future<void> setRetentionHours(int hours) => _enqueue(() async {
    await _ensureInitializedLocked();
    final clamped = math.max(LogRetentionPolicy.minAgeHours, hours);
    _currentRetentionPolicy = _currentRetentionPolicy.copyWith(
      maxAgeHours: clamped,
    );
    await _preferences?.setInt(_retentionHoursKey, clamped);
    await _enforceRetentionLocked(DateTime.now());
  });

  /// Enables or disables persistence of new entries.
  ///
  /// Disabling deletes every persisted log file in the same queued operation
  /// and notifies listeners on [onDidClear].
  Future<void> setLoggingEnabled(bool enabled) => _enqueue(() async {
    await _ensureInitializedLocked();
    _currentLoggingEnabled = enabled;
    await _preferences?.setBool(_loggingEnabledKey, enabled);
    if (enabled) {
      return;
    }
    await _deleteAllLogFilesLocked();
    _emitDidClear();
  });

  /// Asynchronously appends [entry] to the current day's log file.
  void append(LogEntry entry) {
    if (_disposed) {
      return;
    }
    unawaited(_enqueue(() => _appendLocked(entry)));
  }

  /// Waits until all previously enqueued operations have completed.
  Future<void> flush() => _enqueue(() async {});

  /// Enforces age and disk-size retention limits immediately.
  Future<void> pruneIfNeeded({DateTime? referenceDate}) => _enqueue(() async {
    await _ensureInitializedLocked();
    await _enforceRetentionLocked(referenceDate ?? DateTime.now());
  });

  /// Loads persisted log entries ordered newest-first.
  Future<List<LogEntry>> loadEntries({int? limit, DateTime? referenceDate}) =>
      _enqueue(() async {
        await _ensureInitializedLocked();
        final now = referenceDate ?? DateTime.now();
        await _enforceRetentionLocked(now);
        final cutoffMs = _retentionCutoffMs(now);
        final files = await _listLogFilesLocked();
        if (files.isEmpty) {
          return const <LogEntry>[];
        }

        final entries = <LogEntry>[];
        for (final file in files) {
          final Uint8List data;
          try {
            data = await file.readAsBytes();
          } on FileSystemException {
            continue;
          }
          if (data.isEmpty) {
            continue;
          }
          var start = 0;
          for (var i = 0; i < data.length; i++) {
            if (data[i] == 0x0A) {
              final entry = LogReadSnapshot._decodeEntry(data, start, i);
              if (entry != null &&
                  entry.timestamp.millisecondsSinceEpoch >= cutoffMs) {
                entries.add(entry);
              }
              start = i + 1;
            }
          }
          if (start < data.length) {
            final entry = LogReadSnapshot._decodeEntry(
              data,
              start,
              data.length,
            );
            if (entry != null &&
                entry.timestamp.millisecondsSinceEpoch >= cutoffMs) {
              entries.add(entry);
            }
          }
        }

        entries.sort((lhs, rhs) {
          final lhsMs = lhs.timestamp.millisecondsSinceEpoch;
          final rhsMs = rhs.timestamp.millisecondsSinceEpoch;
          if (lhsMs != rhsMs) {
            return rhsMs.compareTo(lhsMs);
          }
          return rhs.id.compareTo(lhs.id);
        });

        if (limit != null && limit > 0 && entries.length > limit) {
          return entries.sublist(0, limit);
        }
        return entries;
      });

  /// Captures immutable file bytes and an index so paging is unaffected by
  /// concurrent appends or retention pruning.
  Future<LogReadSnapshot> makeReadSnapshot({DateTime? referenceDate}) =>
      _enqueue(() async {
        await _ensureInitializedLocked();
        final now = referenceDate ?? DateTime.now();
        await _enforceRetentionLocked(now);
        final files = await _listLogFilesLocked();
        final payloads = <Uint8List>[];
        for (final file in files) {
          try {
            payloads.add(await file.readAsBytes());
          } on FileSystemException {
            continue;
          }
        }
        return LogReadSnapshot.fromFiles(
          files: payloads,
          retentionHours: _currentRetentionPolicy.maxAgeHours,
          now: now,
        );
      });

  /// Returns total disk usage in bytes across all retained log files.
  Future<int> totalDiskBytes({DateTime? referenceDate}) => _enqueue(() async {
    await _ensureInitializedLocked();
    await _enforceRetentionLocked(referenceDate ?? DateTime.now());
    final files = await _listLogFilesLocked();
    var total = 0;
    for (final file in files) {
      total += await _fileSize(file);
    }
    return total;
  });

  /// Deletes all persisted log files and emits [onDidClear].
  Future<void> clearAll() => _enqueue(() async {
    await _ensureInitializedLocked();
    await _deleteAllLogFilesLocked();
    _emitDidClear();
  });

  /// Writes [entries] to a temporary plain-text `.log` file ready for export.
  /// Entries are filtered against the active retention window and sorted
  /// chronologically (oldest-first).
  Future<File> exportPlainTextFile({
    required List<LogEntry> entries,
    String fileNamePrefix = 'BgmDownloader-logs',
    DateTime? now,
    Directory? exportDirectory,
  }) async {
    final reference = now ?? DateTime.now();
    final cutoffMs = _retentionCutoffMs(reference);
    final chronological =
        entries
            .where(
              (entry) => entry.timestamp.millisecondsSinceEpoch >= cutoffMs,
            )
            .toList()
          ..sort((lhs, rhs) {
            final lhsMs = lhs.timestamp.millisecondsSinceEpoch;
            final rhsMs = rhs.timestamp.millisecondsSinceEpoch;
            if (lhsMs != rhsMs) {
              return lhsMs.compareTo(rhsMs);
            }
            return lhs.id.compareTo(rhs.id);
          });

    final lines = <String>[
      '# BgmDownloader Logs',
      '# Exported: ${LogTimestampFormatter.fullString(reference)}',
      '# Entries: ${chronological.length}',
      '',
      for (final entry in chronological) entry.formattedLine,
    ];
    final text = '${lines.join('\n')}\n';

    final directory = exportDirectory ?? await _resolveExportDirectory();
    await directory.create(recursive: true);

    final stamp = LogTimestampFormatter.exportFileNameStamp(reference);
    final fileName = '$fileNamePrefix-$stamp-${LogEntry.generateId()}.log';
    final destination = File(
      '${directory.path}${Platform.pathSeparator}$fileName',
    );
    await _writeBytesAtomically(
      destination,
      Uint8List.fromList(utf8.encode(text)),
    );
    return destination;
  }

  /// Cancels the periodic retention timer and closes notification streams.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _retentionTimer?.cancel();
    _retentionTimer = null;
    unawaited(_didClearController.close());
    unawaited(_didPruneController.close());
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queueTail = _queueTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _ensureInitializedLocked() async {
    if (_initialized) {
      return;
    }
    _initialized = true;

    if (_preferences == null && _useSharedPreferences) {
      try {
        _preferences = await SharedPreferences.getInstance();
      } on MissingPluginException {
        _preferences = null;
      } on PlatformException {
        _preferences = null;
      }
    }
    if (_preferences != null) {
      _applyPreferences(_preferences!);
    }

    _resolvedDirectory =
        _configuredDirectory ?? await _resolveDefaultDirectory();
  }

  void _applyPreferences(SharedPreferences preferences) {
    final savedHours = preferences.getInt(_retentionHoursKey);
    if (savedHours != null && savedHours > 0) {
      _currentRetentionPolicy = _currentRetentionPolicy.copyWith(
        maxAgeHours: savedHours,
      );
    }
    final savedEnabled = preferences.getBool(_loggingEnabledKey);
    if (savedEnabled != null) {
      _currentLoggingEnabled = savedEnabled;
    }
  }

  Future<Directory> _resolveDefaultDirectory() async {
    Directory base;
    try {
      base = await getApplicationCacheDirectory();
    } on MissingPluginException {
      base = Directory.systemTemp;
    } on PlatformException {
      base = Directory.systemTemp;
    }
    return Directory(
      '${base.path}${Platform.pathSeparator}BgmDownloader'
      '${Platform.pathSeparator}Logs',
    );
  }

  Future<Directory> _resolveExportDirectory() async {
    if (_exportDirectory != null) {
      return _exportDirectory;
    }
    try {
      return await getTemporaryDirectory();
    } on MissingPluginException {
      return Directory.systemTemp;
    } on PlatformException {
      return Directory.systemTemp;
    }
  }

  Future<void> _appendLocked(LogEntry entry) async {
    await _ensureInitializedLocked();
    if (!_currentLoggingEnabled) {
      return;
    }
    final now = DateTime.now();
    if (entry.timestamp.millisecondsSinceEpoch < _retentionCutoffMs(now)) {
      return;
    }

    final directory = _resolvedDirectory!;
    try {
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      final dayKey = LogTimestampFormatter.dayKey(entry.timestamp);
      final file = File(
        '${directory.path}${Platform.pathSeparator}'
        '$filePrefix$dayKey$fileExtension',
      );
      final encoded = '${jsonEncode(entry.toJson())}\n';
      await file.writeAsString(encoded, mode: FileMode.append, flush: false);

      _writesSinceLastPrune++;
      final dayChanged =
          _lastWrittenDayKey != null && _lastWrittenDayKey != dayKey;
      _lastWrittenDayKey = dayKey;

      if (dayChanged || _writesSinceLastPrune >= _retentionCheckInterval) {
        _writesSinceLastPrune = 0;
        await _enforceRetentionLocked(now);
      }
    } on FileSystemException {
      // Avoid recursively logging store failures.
    }
  }

  Future<void> _deleteAllLogFilesLocked() async {
    final files = await _listLogFilesLocked();
    for (final file in files) {
      await file.delete();
    }
    _writesSinceLastPrune = 0;
    _lastWrittenDayKey = null;
  }

  Future<List<File>> _listLogFilesLocked() async {
    final directory = _resolvedDirectory;
    if (directory == null) {
      return const <File>[];
    }
    try {
      if (!await directory.exists()) {
        return const <File>[];
      }
      final files = <File>[];
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) {
          continue;
        }
        final name = _basename(entity.path);
        if (name.startsWith(filePrefix) &&
            name.toLowerCase().endsWith(fileExtension)) {
          files.add(entity);
        }
      }
      files.sort((a, b) => _basename(a.path).compareTo(_basename(b.path)));
      return files;
    } on FileSystemException {
      return const <File>[];
    }
  }

  int _retentionCutoffMs(DateTime now) {
    return now.millisecondsSinceEpoch -
        _currentRetentionPolicy.maxAgeHours * Duration.millisecondsPerHour;
  }

  Future<void> _enforceRetentionLocked(DateTime now) async {
    var files = await _listLogFilesLocked();
    if (files.isEmpty) {
      return;
    }

    // 1. Filter individual timestamps, including partially expired daily files.
    final cutoffMs = _retentionCutoffMs(now);
    var didPrune = false;
    for (final file in files) {
      Uint8List data;
      try {
        data = await file.readAsBytes();
      } on FileSystemException {
        continue;
      }

      final retained = BytesBuilder(copy: false);
      var removedLine = false;
      var start = 0;

      void processLine(int end) {
        if (start >= end) {
          return;
        }
        final timestampMs = _decodeTimestampMs(data, start, end);
        if (timestampMs == null || timestampMs < cutoffMs) {
          removedLine = true;
          return;
        }
        retained.add(Uint8List.sublistView(data, start, end));
        retained.addByte(0x0A);
      }

      for (var i = 0; i < data.length; i++) {
        if (data[i] == 0x0A) {
          processLine(i);
          start = i + 1;
        }
      }
      processLine(data.length);

      if (!removedLine) {
        continue;
      }

      try {
        final retainedBytes = retained.takeBytes();
        if (retainedBytes.isEmpty) {
          await file.delete();
        } else {
          await _writeBytesAtomically(file, retainedBytes);
        }
        didPrune = true;
      } on FileSystemException {
        // Retry on the next retention pass; do not recursively log failures.
      }
    }

    // 2. Enforce total disk size cap by dropping oldest files first, then
    // trimming oldest lines from the remaining file if needed.
    files = await _listLogFilesLocked();
    var totalSize = 0;
    for (final file in files) {
      totalSize += await _fileSize(file);
    }

    while (totalSize > _currentRetentionPolicy.maxTotalBytes &&
        files.length > 1) {
      final oldest = files.removeAt(0);
      final size = await _fileSize(oldest);
      try {
        await oldest.delete();
        totalSize = math.max(0, totalSize - size);
        didPrune = true;
      } on FileSystemException {
        break;
      }
    }

    if (totalSize > _currentRetentionPolicy.maxTotalBytes && files.isNotEmpty) {
      final singleFile = files.first;
      final targetBytes = (_currentRetentionPolicy.maxTotalBytes * 3) ~/ 4;
      final trimmed = await _trimOversizedFileLocked(singleFile, targetBytes);
      if (trimmed) {
        didPrune = true;
      }
    }

    if (didPrune) {
      _emitDidPrune();
    }
  }

  Future<bool> _trimOversizedFileLocked(File file, int targetBytes) async {
    try {
      final data = await file.readAsBytes();
      if (data.length <= targetBytes) {
        return false;
      }
      final startIndex = math.max(0, data.length - targetBytes);
      // Advance past the first newline so only complete JSON lines remain.
      var alignedStart = startIndex;
      final newlineIndex = data.indexOf(0x0A, startIndex);
      if (newlineIndex != -1) {
        alignedStart = newlineIndex + 1;
      }
      final aligned = Uint8List.sublistView(data, alignedStart);
      if (aligned.isEmpty) {
        await file.delete();
      } else {
        await _writeBytesAtomically(file, aligned);
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static int? _decodeTimestampMs(Uint8List bytes, int start, int end) {
    try {
      final raw = utf8.decode(Uint8List.sublistView(bytes, start, end));
      final json = jsonDecode(raw);
      if (json is Map) {
        final timestamp = json['timestamp'];
        if (timestamp is num) {
          return timestamp.toInt();
        }
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeBytesAtomically(File target, Uint8List bytes) async {
    final temp = File('${target.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(target.path);
  }

  Future<int> _fileSize(File file) async {
    try {
      return await file.length();
    } on FileSystemException {
      return 0;
    }
  }

  static String _basename(String path) {
    final separatorIndex = math.max(
      path.lastIndexOf('/'),
      path.lastIndexOf(r'\'),
    );
    return separatorIndex == -1 ? path : path.substring(separatorIndex + 1);
  }

  void _emitDidClear() {
    if (!_disposed && !_didClearController.isClosed) {
      _didClearController.add(null);
    }
  }

  void _emitDidPrune() {
    if (!_disposed && !_didPruneController.isClosed) {
      _didPruneController.add(null);
    }
  }
}

class _RecordHeader {
  final String id;
  final int timestampMs;
  final LogLevel level;
  final String module;

  const _RecordHeader({
    required this.id,
    required this.timestampMs,
    required this.level,
    required this.module,
  });
}

class _SnapshotRecord {
  final int fileIndex;
  final int start;
  final int end;
  final String id;
  final int timestampMs;
  final LogLevel level;
  final String module;

  const _SnapshotRecord({
    required this.fileIndex,
    required this.start,
    required this.end,
    required this.id,
    required this.timestampMs,
    required this.level,
    required this.module,
  });
}
