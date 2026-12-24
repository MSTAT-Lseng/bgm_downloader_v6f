// BgmSettings
// Widget tests for SettingsPage misc (URL rewrite) and logs groups.

import 'dart:io';

import 'package:bgm_downloader/modules/BgmLogger/BgmLogger.dart';
import 'package:bgm_downloader/modules/BgmSettings/BgmSettings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bgm_settings_test_');
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('omits misc group when no misc actions are supplied', (
    tester,
  ) async {
    final store = LogFileStore(directory: tempDir);
    addTearDown(store.dispose);

    await tester.pumpWidget(_wrapTestApp(SettingsPage(logStore: store)));
    await tester.pumpAndSettle();

    expect(find.text('杂项'), findsNothing);
    expect(find.text('URL 重写'), findsNothing);
    expect(find.text('日志'), findsOneWidget);
    expect(find.text('启用日志'), findsOneWidget);
    expect(find.text('查看日志'), findsOneWidget);
    expect(find.text('日志保留'), findsOneWidget);
  });

  testWidgets('invokes URL rewrite callback from misc group', (tester) async {
    final store = LogFileStore(directory: tempDir);
    addTearDown(store.dispose);
    var openedURLRewrite = false;

    await tester.pumpWidget(
      _wrapTestApp(
        SettingsPage(
          logStore: store,
          miscActions: SettingsMiscActions(
            onOpenURLRewrite: () => openedURLRewrite = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('杂项'), findsOneWidget);
    await tester.tap(find.text('URL 重写'));
    await tester.pump();
    expect(openedURLRewrite, isTrue);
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

      await tester.tap(find.byType(GlassSwitch));
      await tester.pumpAndSettle();
      expect(store.isLoggingEnabled, isFalse);
      expect(await store.loadEntries(), isEmpty);

      await tester.tap(find.text('查看日志'));
      await tester.pumpAndSettle();
      expect(find.text('运行日志'), findsNothing);

      await tester.tap(find.byType(GlassSwitch));
      await tester.pumpAndSettle();
      expect(store.isLoggingEnabled, isTrue);

      await tester.tap(find.text('查看日志'));
      await tester.pumpAndSettle();
      expect(find.text('运行日志'), findsOneWidget);
    },
  );
}

Widget _wrapTestApp(Widget child) {
  return LiquidGlassWidgets.wrap(
    brightnessResolver: Theme.maybeBrightnessOf,
    theme: const GlassThemeData(),
    child: MaterialApp(home: GlassScaffold(body: child)),
  );
}
