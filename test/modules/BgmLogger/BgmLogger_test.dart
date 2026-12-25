// BgmLogger
// Unit tests for LogLevel, LogEntry, LogRetentionPolicy, LogFileStore, and BgmLogger.

import 'dart:convert';
import 'dart:io';

import 'package:bgm_downloader/modules/BgmLogger/BgmLogger.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bgm_logger_test_');
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('LogLevel ordering, tags, prefixes, and fromSeverity', () {
    expect(LogLevel.verbose < LogLevel.info, isTrue);
    expect(LogLevel.info < LogLevel.warning, isTrue);
    expect(LogLevel.warning < LogLevel.error, isTrue);
    expect(LogLevel.error >= LogLevel.warning, isTrue);
    expect(LogLevel.verbose.tag, 'v');
    expect(LogLevel.error.prefix, '[E]');
    expect(LogLevel.warning.displayName, 'W · 警告');
    expect(LogLevel.fromSeverity(0), LogLevel.verbose);
    expect(LogLevel.fromSeverity(3), LogLevel.error);
    expect(() => LogLevel.fromSeverity(99), throwsFormatException);
  });

  test('LogEntry JSON round-trip and formatting', () {
    final timestamp = DateTime(2026, 12, 24, 14, 5, 9, 42);
    final entry = LogEntry(
      id: '11111111-2222-4333-8444-555555555555',
      timestamp: timestamp,
      level: LogLevel.warning,
      module: 'BgmCalendar',
      message: 'line1\r\nline2\nline3',
      file: 'CalendarClient.dart',
      function: 'CalendarClient.fetchCalendar',
      line: 63,
    );

    final roundTripped = LogEntry.fromJson(entry.toJson());
    expect(roundTripped, equals(entry));
    expect(roundTripped.hashCode, equals(entry.hashCode));
    expect(entry.location, 'CalendarClient.dart:63');
    expect(entry.formattedTimestamp, '2026-12-24 14:05:09.042');
    expect(entry.compactTimestamp, '12-24 14:05:09.042');
    expect(
      entry.formattedLine,
      r'2026-12-24 14:05:09.042 [W] [BgmCalendar] [CalendarClient.dart:63] line1 \n line2 \n line3',
    );
    expect(entry.formattedDetail, contains('时间：2026-12-24 14:05:09.042'));
    expect(entry.formattedDetail, contains('级别：W · 警告'));
    expect(entry.formattedDetail, contains('模块：BgmCalendar'));
    expect(
      LogTimestampFormatter.parseDayKey('2026-12-24'),
      DateTime(2026, 12, 24),
    );
    expect(LogTimestampFormatter.parseDayKey('2026-02-30'), isNull);
  });

  test('LogRetentionPolicy clamps minimums', () {
    const policy = LogRetentionPolicy(maxAgeHours: 0, maxTotalBytes: 10);
    expect(policy.maxAgeHours, 1);
    expect(policy.maxTotalBytes, 64 * 1024);
    expect(policy.copyWith(maxAgeHours: 48).maxAgeHours, 48);
  });

  test(
    'LogFileStore appends, orders newest-first, and respects limit',
    () async {
      final store = LogFileStore(directory: tempDir);
      addTearDown(store.dispose);
      final now = DateTime.now();

      final e1 = _makeEntry(
        id: 'a',
        timestamp: now.subtract(const Duration(minutes: 2)),
        message: 'first',
      );
      final e2 = _makeEntry(
        id: 'b',
        timestamp: now.subtract(const Duration(minutes: 1)),
        message: 'second',
      );
      final e3 = _makeEntry(
        id: 'c',
        timestamp: now.subtract(const Duration(minutes: 1)),
        message: 'third',
      );

      store
        ..append(e1)
        ..append(e2)
        ..append(e3);
      await store.flush();

      final all = await store.loadEntries(referenceDate: now);
      expect(all.map((e) => e.id).toList(), <String>['c', 'b', 'a']);

      final limited = await store.loadEntries(limit: 2, referenceDate: now);
      expect(limited.map((e) => e.id).toList(), <String>['c', 'b']);
    },
  );

  test('LogFileStore prunes expired entries inside partially expired file', () async {
    final store = LogFileStore(directory: tempDir);
    addTearDown(store.dispose);

    final now = DateTime.now();
    final oldEntry = _makeEntry(
      id: 'old',
      timestamp: now.subtract(const Duration(hours: 25)),
      message: 'expired',
    );
    final freshEntry = _makeEntry(
      id: 'fresh',
      timestamp: now.subtract(const Duration(hours: 1)),
      message: 'kept',
    );

    final file = File(
      '${tempDir.path}${Platform.pathSeparator}'
      'bgm-${LogTimestampFormatter.dayKey(now)}.jsonl',
    );
    await file.writeAsString(
      '${jsonEncode(oldEntry.toJson())}\n${jsonEncode(freshEntry.toJson())}\n',
    );

    var prunedEvents = 0;
    final sub = store.onDidPrune.listen((_) => prunedEvents++);
    addTearDown(sub.cancel);

    final entries = await store.loadEntries(referenceDate: now);
    await Future<void>.delayed(Duration.zero);
    expect(entries.map((e) => e.id).toList(), <String>['fresh']);
    expect(prunedEvents, 1);
  });

  test(
    'LogFileStore enforces total size cap by dropping old files and trimming',
    () async {
      final store = LogFileStore(
        directory: tempDir,
        retentionPolicy: const LogRetentionPolicy(maxTotalBytes: 64 * 1024),
      );
      addTearDown(store.dispose);

      final now = DateTime.now();
      final payload = 'x' * 1200;
      final yesterday = now.subtract(const Duration(hours: 2));

      final oldFile = File(
        '${tempDir.path}${Platform.pathSeparator}bgm-2000-01-01.jsonl',
      );
      final bufferOld = StringBuffer();
      for (var i = 0; i < 40; i++) {
        bufferOld.writeln(
          jsonEncode(
            _makeEntry(
              id: 'old-$i',
              timestamp: yesterday,
              message: payload,
            ).toJson(),
          ),
        );
      }
      await oldFile.writeAsString(bufferOld.toString());

      final currentFile = File(
        '${tempDir.path}${Platform.pathSeparator}bgm-2000-01-02.jsonl',
      );
      final bufferCurrent = StringBuffer();
      for (var i = 0; i < 70; i++) {
        bufferCurrent.writeln(
          jsonEncode(
            _makeEntry(
              id: 'cur-$i',
              timestamp: now.subtract(Duration(seconds: 70 - i)),
              message: payload,
            ).toJson(),
          ),
        );
      }
      await currentFile.writeAsString(bufferCurrent.toString());

      final size = await store.totalDiskBytes(referenceDate: now);
      expect(oldFile.existsSync(), isFalse);
      expect(size, lessThanOrEqualTo(64 * 1024));
      final entries = await store.loadEntries(referenceDate: now);
      expect(entries, isNotEmpty);
    },
  );

  test('LogFileStore persists retention hours and logging switch', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LogFileStore(directory: tempDir, preferences: prefs);
    addTearDown(store.dispose);

    await store.setRetentionHours(0);
    expect(store.retentionPolicy.maxAgeHours, 1);
    expect(prefs.getInt('BgmLogger.retentionHours'), 1);

    store.append(_makeEntry(id: 'one', timestamp: DateTime.now()));
    await store.flush();
    expect(await store.loadEntries(), hasLength(1));

    var clearedEvents = 0;
    final sub = store.onDidClear.listen((_) => clearedEvents++);
    addTearDown(sub.cancel);

    await store.setLoggingEnabled(false);
    await Future<void>.delayed(Duration.zero);
    expect(store.isLoggingEnabled, isFalse);
    expect(prefs.getBool('BgmLogger.loggingEnabled'), isFalse);
    expect(clearedEvents, 1);
    expect(await store.loadEntries(), isEmpty);

    store.append(_makeEntry(id: 'dropped', timestamp: DateTime.now()));
    await store.flush();
    expect(await store.loadEntries(), isEmpty);

    await store.setLoggingEnabled(true);
    store.append(_makeEntry(id: 'resumed', timestamp: DateTime.now()));
    await store.flush();
    expect((await store.loadEntries()).map((e) => e.id).toList(), <String>[
      'resumed',
    ]);
  });

  test(
    'LogReadSnapshot indexes modules, paginates, and filters queries',
    () async {
      final store = LogFileStore(directory: tempDir);
      addTearDown(store.dispose);
      final now = DateTime.now();

      store
        ..append(
          _makeEntry(
            id: '1',
            module: 'Calendar',
            level: LogLevel.info,
            timestamp: now.subtract(const Duration(seconds: 3)),
            message: 'Alpha',
          ),
        )
        ..append(
          _makeEntry(
            id: '2',
            module: 'Search',
            level: LogLevel.error,
            timestamp: now.subtract(const Duration(seconds: 2)),
            message: 'Beta failure',
          ),
        )
        ..append(
          _makeEntry(
            id: '3',
            module: 'Calendar',
            level: LogLevel.warning,
            timestamp: now.subtract(const Duration(seconds: 1)),
            message: 'Gamma',
          ),
        );
      await store.flush();

      final snapshot = await store.makeReadSnapshot(referenceDate: now);
      expect(snapshot.totalCount, 3);
      expect(snapshot.availableModules, <String>['Calendar', 'Search']);
      expect(
        snapshot.retainedCount(since: now.subtract(const Duration(seconds: 2))),
        2,
      );

      final page1 = snapshot.loadPage(
        limit: 2,
        query: const LogEntryQuery(),
        now: now,
      );
      expect(page1.entries.map((e) => e.id).toList(), <String>['3', '2']);
      expect(page1.nextOffset, 2);

      final page2 = snapshot.loadPage(
        after: page1.nextOffset!,
        limit: 2,
        query: const LogEntryQuery(),
        now: now,
      );
      expect(page2.entries.map((e) => e.id).toList(), <String>['1']);
      expect(page2.nextOffset, isNull);

      final filtered = snapshot.matchingEntries(
        const LogEntryQuery(
          level: LogLevel.error,
          module: 'Search',
          keyword: 'FAILURE',
        ),
        now: now,
      );
      expect(filtered.map((e) => e.id).toList(), <String>['2']);
    },
  );

  test(
    'LogFileStore exports chronological non-expired plain-text log file',
    () async {
      final store = LogFileStore(directory: tempDir, exportDirectory: tempDir);
      addTearDown(store.dispose);
      final now = DateTime(2026, 12, 24, 15, 0, 0);

      final expired = _makeEntry(
        id: 'old',
        timestamp: now.subtract(const Duration(hours: 30)),
        message: 'old',
      );
      final earlier = _makeEntry(
        id: '1',
        timestamp: now.subtract(const Duration(minutes: 10)),
        message: 'earlier',
      );
      final later = _makeEntry(
        id: '2',
        timestamp: now.subtract(const Duration(minutes: 5)),
        message: 'later',
      );

      final exported = await store.exportPlainTextFile(
        entries: <LogEntry>[later, expired, earlier],
        now: now,
      );
      final content = await exported.readAsString();
      expect(content, contains('# BgmDownloader Logs'));
      expect(content, contains('# Entries: 2'));
      expect(content, isNot(contains('old')));
      expect(content.indexOf('earlier'), lessThan(content.indexOf('later')));
    },
  );

  test(
    'BgmLogger respects minimumLevel, formats errors, and persists entries',
    () async {
      final store = LogFileStore(directory: tempDir);
      addTearDown(store.dispose);

      final logger = BgmLogger.module(
        'BgmCalendar',
        minimumLevel: LogLevel.warning,
        store: store,
      );
      logger
        ..v('ignored verbose')
        ..i('ignored info')
        ..w('warn message')
        ..e('error message', error: StateError('boom'));
      await store.flush();

      final entries = await store.loadEntries();
      expect(entries, hasLength(2));
      expect(entries.first.level, LogLevel.error);
      expect(entries.first.module, 'BgmCalendar');
      expect(
        entries.first.message,
        contains('error message | Bad state: boom'),
      );
      expect(entries.first.file, 'BgmLogger_test.dart');
      expect(entries.first.line, greaterThan(0));
    },
  );

  testWidgets('LogViewerPage filters, inspects, copies, exports, and clears', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            return null;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final exportDir = Directory.systemTemp.createTempSync('bgm_logger_export_');
    addTearDown(() {
      if (exportDir.existsSync()) {
        exportDir.deleteSync(recursive: true);
      }
    });

    final store = LogFileStore(directory: tempDir, exportDirectory: exportDir);
    addTearDown(store.dispose);

    final now = DateTime.now();
    store.append(
      _makeEntry(
        id: '1',
        timestamp: now.subtract(const Duration(seconds: 2)),
        level: LogLevel.info,
        module: 'BgmCalendar',
        message: 'loaded schedule',
      ),
    );
    store.append(
      _makeEntry(
        id: '2',
        timestamp: now.subtract(const Duration(seconds: 1)),
        level: LogLevel.error,
        module: 'BgmSubjectDetail',
        message: 'request failed',
      ),
    );
    await store.flush();

    String? sharedEntryText;
    File? exportedFile;

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        brightnessResolver: Theme.maybeBrightnessOf,
        theme: const GlassThemeData(),
        child: MaterialApp(
          home: LogViewerPage(
            store: store,
            onShareEntryText: (text) async {
              sharedEntryText = text;
              return true;
            },
            onShareExportedFile: (file) async {
              exportedFile = file;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('loaded schedule'), findsOneWidget);
    expect(find.text('request failed'), findsOneWidget);

    await tester.tap(find.text('E'));
    await tester.pumpAndSettle();
    expect(find.text('request failed'), findsOneWidget);
    expect(find.text('loaded schedule'), findsNothing);

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('loaded schedule'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'failed');
    await tester.pumpAndSettle();
    expect(find.text('request failed'), findsOneWidget);
    expect(find.text('loaded schedule'), findsNothing);

    await tester.tap(find.text('request failed'));
    await tester.pumpAndSettle();
    expect(find.text('日志详情'), findsOneWidget);
    expect(find.text('基本信息'), findsOneWidget);
    final detailText = tester.widget<SelectableText>(
      find.byType(SelectableText),
    );
    expect(detailText.contextMenuBuilder, GlassEditMenu.adaptiveBuilder);
    expect(
      detailText.magnifierConfiguration,
      GlassTextMagnifier.adaptiveConfiguration,
    );

    await tester.tap(find.bySemanticsLabel('复制日志'));
    await tester.pumpAndSettle();
    expect(find.text('已复制到剪贴板'), findsOneWidget);
    await tester.tap(find.text('好'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('分享日志'));
    await tester.pumpAndSettle();
    expect(sharedEntryText, contains('request failed'));

    await tester.tap(find.bySemanticsLabel('返回'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('导出日志'));
    await tester.pumpAndSettle();
    expect(exportedFile, isNotNull);
    expect(exportedFile!.existsSync(), isTrue);
    expect(exportedFile!.readAsStringSync(), contains('request failed'));

    await tester.tap(find.bySemanticsLabel('清空日志'));
    await tester.pumpAndSettle();
    expect(find.text('清空所有日志'), findsOneWidget);
    await tester.tap(find.text('清空日志'));
    await tester.pumpAndSettle();
    expect(find.text('暂无运行日志'), findsOneWidget);
  });
}

LogEntry _makeEntry({
  required String id,
  required DateTime timestamp,
  LogLevel level = LogLevel.info,
  String module = 'Test',
  String message = 'hello',
}) {
  return LogEntry(
    id: id,
    timestamp: timestamp,
    level: level,
    module: module,
    message: message,
    file: 'Test.dart',
    function: 'main',
    line: 1,
  );
}
