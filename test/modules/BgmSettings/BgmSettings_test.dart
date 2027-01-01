// BgmSettings
// Widget tests for updates, playback, miscellaneous settings, and logging.

import 'dart:async';
import 'dart:io';

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmLogger/BgmLogger.dart';
import 'package:bgm_downloader/modules/BgmSettings/BgmSettings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tempDir;
  const appInfo = MethodChannel('m20.bgm.downloader.v5/app_info');

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bgm_settings_test_');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appInfo, (call) async {
          expect(call.method, 'getInstalledAppVersion');
          return {'versionName': '6.0.1', 'versionCode': 6010};
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appInfo, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'shows the installed version and persists the auto-check switch',
    (tester) async {
      final store = LogFileStore(directory: tempDir);
      addTearDown(store.dispose);

      final preferences = AppUpdatePreferences();
      await preferences.prepare();
      await tester.pumpWidget(
        _wrapTestApp(
          SettingsPage(logStore: store, updatePreferences: preferences),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('关于应用'), findsOneWidget);
      expect(find.text('6.0.1（6010）'), findsOneWidget);
      expect(find.text('导入导出'), findsNothing);
      expect(find.text('更新'), findsOneWidget);
      expect(find.text('检查更新'), findsOneWidget);
      expect(find.text('杂项'), findsNothing);
      expect(find.text('URL 重写'), findsNothing);
      expect(find.text('清理 WebView 缓存'), findsNothing);
      final toggle = _switchFor('自动检查更新');
      expect(tester.widget<GlassSwitch>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(await preferences.isAutoCheckEnabled, isFalse);
      expect(await preferences.isModuleCheckEnabled, isTrue);
      final moduleToggle = _switchFor('检查模块更新');
      expect(tester.widget<GlassSwitch>(moduleToggle).value, isTrue);
      await tester.tap(moduleToggle);
      await tester.pumpAndSettle();
      expect(await preferences.isModuleCheckEnabled, isFalse);
      expect(await preferences.isAutoCheckEnabled, isFalse);
      expect(find.text('日志'), findsOneWidget);
      expect(find.text('启用日志'), findsOneWidget);
      expect(find.text('查看日志'), findsOneWidget);
      expect(find.text('日志保留'), findsOneWidget);
    },
  );

  testWidgets(
    'update switches accept repeated taps and keep pending values across tabs',
    (tester) async {
      final store = LogFileStore(directory: tempDir);
      addTearDown(store.dispose);
      final storage = _PendingStorage();
      final preferences = AppUpdatePreferences(preferences: storage);
      Widget settings() => _wrapTestApp(
        SettingsPage(logStore: store, updatePreferences: preferences),
      );
      await tester.pumpWidget(settings());
      final toggles = [_switchFor('自动检查更新'), _switchFor('检查模块更新')];
      for (final toggle in toggles) {
        expect(tester.widget<GlassSwitch>(toggle).value, isFalse);
        final state = tester.state(toggle);
        for (final expected in [true, false, true]) {
          await tester.tap(toggle);
          await tester.pump();
          expect(tester.state(toggle), same(state));
          expect(tester.widget<GlassSwitch>(toggle).value, expected);
          expect(tester.widget<GlassSwitch>(toggle).onChanged, isNotNull);
        }
      }
      expect(storage.writes, [true]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(settings());
      for (final toggle in toggles) {
        expect(tester.widget<GlassSwitch>(toggle).value, isTrue);
      }
      storage.firstWrite.complete(false);
      await tester.pumpAndSettle();
      expect(storage.writes, [true, false, true, true, false, true]);
      expect(find.text('操作失败'), findsNothing);
      for (final toggle in toggles) {
        expect(tester.widget<GlassSwitch>(toggle).value, isTrue);
      }
    },
  );

  test(
    'a failed save restores the stored value and later writes proceed',
    () async {
      final storage = _PendingStorage();
      final preferences = AppUpdatePreferences(preferences: storage);
      final write = preferences.setModuleCheckEnabled(true);
      expect(preferences.moduleCheckEnabled.value, isTrue);
      storage.firstWrite.complete(false);
      await expectLater(write, throwsStateError);
      expect(preferences.moduleCheckEnabled.value, isFalse);
      await preferences.setModuleCheckEnabled(true);
      expect(preferences.moduleCheckEnabled.value, isTrue);
    },
  );

  test('launch checks default on and persist independently', () async {
    final preferences = AppUpdatePreferences();
    expect(await preferences.isAutoCheckEnabled, isTrue);
    expect(await preferences.isModuleCheckEnabled, isTrue);

    await preferences.setModuleCheckEnabled(false);
    expect(await preferences.isModuleCheckEnabled, isFalse);
    expect(await preferences.isAutoCheckEnabled, isTrue);

    await preferences.setAutoCheckEnabled(false);
    await preferences.setModuleCheckEnabled(true);
    final reloaded = AppUpdatePreferences();
    await reloaded.prepare();
    expect(reloaded.moduleCheckEnabled.value, isTrue);
    expect(reloaded.autoCheckEnabled.value, isFalse);
  });

  testWidgets('manual check disables repeat taps and opens the confirmed URL', (
    tester,
  ) async {
    final store = LogFileStore(directory: tempDir);
    addTearDown(store.dispose);
    final client = _PendingUpdateClient();
    Uri? opened;
    await tester.pumpWidget(
      _wrapTestApp(
        SettingsPage(
          logStore: store,
          updateClient: client,
          onOpenExternalURL: (url) async {
            opened = url;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    expect(find.text('正在检查…'), findsOneWidget);
    await tester.tap(find.text('检查更新'));
    expect(client.requests, 1);
    client.complete(6011);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 6.0.1'), findsOneWidget);
    expect(find.text('修复问题\n\n新版本构建号：6011'), findsOneWidget);
    expect(opened, isNull);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(opened, Uri.parse('https://example.org/update.apk'));
  });

  testWidgets(
    'launch respects the preference and stays silent without an update',
    (tester) async {
      await tester.pumpWidget(_wrapTestApp(const SizedBox.shrink()));
      final context = tester.element(find.byType(GlassScaffold));
      final client = _PendingUpdateClient();
      final checker = AppUpdateAutoChecker(
        client: client,
        onOpenExternalURL: (_) async => false,
      );
      await AppUpdatePreferences.shared.setAutoCheckEnabled(false);
      await checker.checkOnLaunch(context);
      expect(client.requests, 0);
      await AppUpdatePreferences.shared.setAutoCheckEnabled(true);
      client.complete(6010);
      await checker.checkOnLaunch(context);
      await tester.pumpAndSettle();
      expect(client.requests, 1);
      expect(find.byType(GlassDialog), findsNothing);
    },
  );

  testWidgets('groups updates and playback between import/export and misc', (
    tester,
  ) async {
    final store = LogFileStore(directory: tempDir);
    addTearDown(store.dispose);
    var openedURLRewrite = false;

    await tester.pumpWidget(
      _wrapTestApp(
        SettingsPage(
          logStore: store,
          importExportActions: SettingsImportExportActions(
            onExport: () async {},
            onImport: () async {},
          ),
          miscActions: SettingsMiscActions(
            onOpenURLRewrite: () => openedURLRewrite = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final updateRows = find.descendant(
      of: find.widgetWithText(GlassGroupedSection, '更新'),
      matching: find.byType(GlassListTile),
    );
    expect(
      tester
          .widgetList<GlassListTile>(updateRows)
          .map((row) => (row.title as Text).data),
      ['检查更新', '自动检查更新', '检查模块更新'],
    );
    final updateTop = tester.getTopLeft(find.text('更新')).dy;
    expect(tester.getTopLeft(find.text('导入导出')).dy, lessThan(updateTop));
    final playbackTop = tester.getTopLeft(find.text('播放与下载')).dy;
    expect(playbackTop, greaterThan(updateTop));
    expect(tester.getTopLeft(find.text('杂项')).dy, greaterThan(playbackTop));
    expect(find.text('清理 WebView 缓存'), findsNothing);
    await tester.ensureVisible(find.text('URL 重写'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('URL 重写'));
    await tester.pump();
    expect(openedURLRewrite, isTrue);
  });

  testWidgets('playback menus save selections and reflect imported values', (
    tester,
  ) async {
    final store = LogFileStore(directory: tempDir);
    addTearDown(store.dispose);
    final playback = PlaybackPreferences();
    addTearDown(playback.dispose);
    await playback.prepare();
    await tester.pumpWidget(
      _wrapTestApp(
        SettingsPage(logStore: store, playbackPreferences: playback),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 倍'), findsOneWidget);
    expect(find.text('10 秒'), findsOneWidget);
    expect(find.text('3 个'), findsOneWidget);

    Future<void> choose(String row, List<String> labels, String choice) async {
      await tester.ensureVisible(find.text(row));
      await tester.pumpAndSettle();
      final menu = tester.widget<GlassMenu>(
        find.widgetWithText(GlassMenu, row),
      );
      final items = menu.items.whereType<GlassMenuItem>();
      expect(items.map((item) => item.title), labels);
      expect(
        items.where((item) => item.semanticsSelected == true),
        hasLength(1),
      );
      await tester.tap(find.text(row));
      await tester.pumpAndSettle();
      await tester.tap(find.text(choice).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(choice), findsOneWidget);
    }

    await choose('长按播放倍速', ['1.5 倍', '2 倍', '3 倍'], '3 倍');
    await choose('双击快进时长', ['10 秒', '20 秒', '30 秒', '45 秒', '90 秒'], '45 秒');
    await choose('同时下载视频数', ['1 个', '3 个', '5 个'], '5 个');
    expect(playback.longPressPlaybackRate, LongPressPlaybackRate.x3);
    expect(playback.doubleTapSeekDuration, DoubleTapSeekDuration.seconds45);
    expect(playback.maxConcurrentDownloads, ConcurrentDownloadLimit.five);

    await playback.update(
      longPressPlaybackRate: LongPressPlaybackRate.x1_5,
      doubleTapSeekDuration: DoubleTapSeekDuration.seconds90,
      maxConcurrentDownloads: ConcurrentDownloadLimit.one,
    );
    await tester.pumpAndSettle();
    expect(find.text('1.5 倍'), findsOneWidget);
    expect(find.text('90 秒'), findsOneWidget);
    expect(find.text('1 个'), findsOneWidget);
  });

  testWidgets(
    'manages logging switch, retention hours, and log viewer navigation',
    (tester) async {
      final store = LogFileStore(directory: tempDir);
      addTearDown(store.dispose);
      store.append(
        LogEntry(
          id: 'seed-1',
          timestamp: DateTime.now(),
          level: LogLevel.info,
          module: 'BgmSettings',
          message: 'seed log',
          file: 'SettingsPage.dart',
          function: 'initState',
          line: 1,
        ),
      );
      await store.flush();

      await tester.pumpWidget(_wrapTestApp(SettingsPage(logStore: store)));
      await tester.pumpAndSettle();

      expect(find.text('24 小时'), findsOneWidget);

      await tester.ensureVisible(find.text('日志保留'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('增加日志保留'));
      await tester.pumpAndSettle();
      expect(find.text('25 小时'), findsOneWidget);
      await store.flush();
      expect(store.retentionPolicy.maxAgeHours, 25);

      await tester.tap(find.bySemanticsLabel('减少日志保留'));
      await tester.pumpAndSettle();
      expect(find.text('24 小时'), findsOneWidget);
      await store.flush();
      expect(store.retentionPolicy.maxAgeHours, 24);

      await tester.tap(find.text('查看日志'));
      await tester.pumpAndSettle();
      expect(find.text('运行日志'), findsOneWidget);
      expect(find.text('seed log'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();

      await tester.tap(_switchFor('启用日志'));
      await tester.pumpAndSettle();
      expect(store.isLoggingEnabled, isFalse);
      expect(await store.loadEntries(), isEmpty);

      await tester.tap(find.text('查看日志'));
      await tester.pumpAndSettle();
      expect(find.text('运行日志'), findsNothing);

      await tester.tap(_switchFor('启用日志'));
      await tester.pumpAndSettle();
      expect(store.isLoggingEnabled, isTrue);

      await tester.tap(find.text('查看日志'));
      await tester.pumpAndSettle();
      expect(find.text('运行日志'), findsOneWidget);
    },
  );
}

Finder _switchFor(String title) => find.descendant(
  of: find.widgetWithText(GlassListTile, title),
  matching: find.byType(GlassSwitch),
);

class _PendingStorage extends Fake implements SharedPreferences {
  final firstWrite = Completer<bool>();
  final writes = <bool>[];

  @override
  Object? get(String key) => false;

  @override
  Future<bool> setBool(String key, bool value) {
    writes.add(value);
    return writes.length == 1 ? firstWrite.future : Future.value(true);
  }

  @override
  Future<void> reload() async {}
}

class _PendingUpdateClient extends AppUpdateClient {
  final _result = Completer<AppUpdateCheckResult>();
  int requests = 0;

  @override
  Future<AppUpdateCheckResult> checkForUpdate({
    required String currentVersion,
    int? currentBuild,
  }) {
    requests++;
    expect(currentVersion, '6.0.1');
    expect(currentBuild, 6010);
    return _result.future;
  }

  void complete(int build) {
    _result.complete(
      compareAppUpdate(
        manifest: AppUpdateManifest.fromJson({
          'version': '6.0.1',
          'build': build,
          'releaseNotes': '修复问题',
          'downloadURL': 'https://example.org/update.apk',
        }),
        currentVersion: const AppVersion(6, 0, 1),
        currentBuild: 6010,
      ),
    );
  }
}

Widget _wrapTestApp(Widget child) {
  return LiquidGlassWidgets.wrap(
    brightnessResolver: Theme.maybeBrightnessOf,
    theme: const GlassThemeData(),
    child: MaterialApp(home: GlassScaffold(body: child)),
  );
}
