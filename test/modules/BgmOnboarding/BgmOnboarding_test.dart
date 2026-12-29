// BgmOnboarding
// Catalog decoding, first-launch persistence and the shared installer.

import 'dart:async';
import 'dart:convert';

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmOnboarding/BgmOnboarding.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoButton;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _source = {
  'name': '示例源',
  'package': 'm20.example.com',
  'versionName': '1.2.3',
  'versionCode': 123,
  'description': '测试描述',
  'download':
      r'https://example.com/${package}/v${versionName}/${versionCode}.zip',
};

InstalledPresetModuleInfo _installed(PresetModuleItem item, int code) {
  return InstalledPresetModuleInfo(
    package: item.package,
    versionName: code == item.versionCode ? item.versionName : '1.0.0',
    versionCode: code,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'fetches rewritten catalog bytes and reports HTTP and JSON errors',
    () async {
      URLRewriteCenter.install(_Mirror());
      addTearDown(() => URLRewriteCenter.install(null));
      var status = 200;
      var body = jsonEncode({
        'stable': [_source],
      });
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.uri.host, 'mirror.example.org');
            expect(request.uri.path, endsWith('/preset_list.json'));
            expect(request.headers['User-Agent'], contains('Android'));
            expect(request.headers['Accept'], 'application/json');
            handler.resolve(
              Response<List<int>>(
                requestOptions: request,
                data: utf8.encode(body),
                statusCode: status,
              ),
            );
          },
        ),
      );
      final client = PresetModuleClient(dio: dio);
      expect((await client.fetchCatalog()).stable.single.name, '示例源');
      status = 503;
      await expectLater(
        client.fetchCatalog(),
        throwsA(
          isA<PresetModuleError>().having(
            (e) => e.message,
            'message',
            contains('HTTP 503'),
          ),
        ),
      );
      status = 200;
      body = '{';
      await expectLater(
        client.fetchCatalog(),
        throwsA(
          isA<PresetModuleError>().having(
            (e) => e.message,
            'message',
            contains('解析推荐模块列表失败'),
          ),
        ),
      );
    },
  );

  test('decodes both channels and expands download and icon URLs', () {
    final catalog = PresetModuleCatalog.fromJson({
      'stable': [
        {
          ..._source,
          'compatible': '^1.0.0',
          'icon': r' http://example.com/${package}/${versionCode}.png ',
        },
      ],
      'beta': [
        {..._source, 'package': 'm20.beta.com', 'name': '测试源'},
      ],
    });
    expect(catalog.allModules, [catalog.stable.single, catalog.beta.single]);
    final item = catalog.stable.single;
    expect(item.compatible, '^1.0.0');
    expect(
      item.resolvedDownloadURL.toString(),
      'https://example.com/m20.example.com/v1.2.3/123.zip',
    );
    expect(
      item.resolvedIconURL.toString(),
      'https://example.com/m20.example.com/123.png',
    );
    expect(catalog.beta.single.resolvedIconURL, isNull);
  });

  test(
    'allows missing groups but rejects malformed items and non-web links',
    () {
      expect(PresetModuleCatalog.fromJson({'beta': null}).isEmpty, isTrue);
      expect(
        () => PresetModuleCatalog.fromJson({'stable': 'invalid'}),
        throwsFormatException,
      );
      expect(
        () => PresetModuleItem.fromJson({..._source, 'versionCode': '123'}),
        throwsFormatException,
      );
      for (final url in [
        'file:///tmp/source.zip',
        '/source.zip',
        'https:///source.zip',
      ]) {
        final item = PresetModuleItem.fromJson({..._source, 'download': url});
        expect(item.resolvedDownloadURL, isNull);
      }
    },
  );

  test('uses the version code to determine eligibility', () {
    final item = PresetModuleItem.fromJson(_source);
    expect(item.installState(null), PresetModuleInstallState.notInstalled);
    expect(item.installState(null).isSelectable, isTrue);
    final update = item.installState(_installed(item, 100));
    expect(update, PresetModuleInstallState.updateAvailable);
    expect(update.isSelectable, isTrue);
    for (final code in [123, 124]) {
      final state = item.installState(_installed(item, code));
      expect(state, PresetModuleInstallState.upToDate);
      expect(state.isSelectable, isFalse);
    }
  });

  test('persists and resets first-launch completion', () async {
    const preferences = OnboardingPreferences.shared;
    expect(await preferences.hasCompletedOnboarding, isFalse);
    await preferences.markCompleted();
    final store = await SharedPreferences.getInstance();
    expect(store.getBool('BgmOnboarding.hasCompletedOnboarding'), isTrue);
    await preferences.reset();
    expect(await preferences.hasCompletedOnboarding, isFalse);
  });

  test('tracks recommended catalog baseline, declines, and installs', () async {
    const preferences = OnboardingPreferences.shared;
    final first = PresetModuleCatalog(
      stable: [
        PresetModuleItem.fromJson({
          ..._source,
          'name': '旧源',
          'package': 'old',
          'versionName': '1',
          'versionCode': 1,
          'download': 'https://example.com/old.zip',
        }),
      ],
    );
    expect(
      await preferences.newRecommendations(
        catalog: first,
        installedPackages: const {},
      ),
      isEmpty,
    );

    final secondNew = PresetModuleItem.fromJson({
      ..._source,
      'name': '新源',
      'package': 'new',
      'versionName': '1',
      'versionCode': 1,
      'download': 'https://example.com/new.zip',
    });
    final second = PresetModuleCatalog(stable: [...first.stable, secondNew]);
    expect(
      (await preferences.newRecommendations(
        catalog: second,
        installedPackages: const {},
      )).map((item) => item.package),
      ['new'],
    );
    await preferences.declineRecommendations([secondNew]);

    final thirdNewer = PresetModuleItem.fromJson({
      ..._source,
      'name': '又一源',
      'package': 'newer',
      'versionName': '1',
      'versionCode': 1,
      'download': 'https://example.com/newer.zip',
    });
    final third = PresetModuleCatalog(stable: [...second.stable, thirdNewer]);
    expect(
      (await preferences.filteredNewRecommendations(
        catalog: third,
        installedPackages: const {},
      )).map((item) => item.package),
      ['newer'],
    );

    await preferences.markRecommendationsInstalled(['newer']);
    expect(
      await preferences.filteredNewRecommendations(
        catalog: third,
        installedPackages: const {},
      ),
      isEmpty,
    );
  });

  testWidgets('blocks back and allows skipping even when the catalog fails', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 820);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final context = await _host(tester);
    final client = _CatalogClient(
      () => throw PresetModuleError.httpStatus(503),
    );
    final result = OnboardingPage(
      catalogClient: client,
      installedModulesProvider: () async => {},
      installModule: (_) async => fail('No installation expected'),
    ).show(context);
    await tester.pumpAndSettle();
    expect(find.text('欢迎使用番剧下载'), findsOneWidget);
    expect(client.requests, 1);
    await tester.tapAt(const Offset(195, 16));
    await tester.dragFrom(const Offset(195, 70), const Offset(0, 450));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingPage), findsOneWidget);
    await _tap(tester, '下一步');
    expect(find.text('使用网络代理'), findsOneWidget);
    await _tap(tester, '下一步');
    expect(find.textContaining('HTTP 503'), findsOneWidget);
    final skip = find.ancestor(
      of: find.text('跳过'),
      matching: find.byType(CupertinoButton),
    );
    expect(tester.getBottomLeft(skip).dy, lessThanOrEqualTo(820 - 34));
    expect(await OnboardingPreferences.shared.hasCompletedOnboarding, isFalse);
    await _tap(tester, '跳过');
    expect(await result, isTrue);
    expect(await OnboardingPreferences.shared.hasCompletedOnboarding, isTrue);
  });

  testWidgets(
    'installing completes onboarding only after explicit confirmation',
    (tester) async {
      final context = await _host(tester);
      final pending = Completer<void>();
      final result = OnboardingPage(
        catalogClient: _CatalogClient(
          () =>
              PresetModuleCatalog(stable: [PresetModuleItem.fromJson(_source)]),
        ),
        installedModulesProvider: () async => {},
        installModule: (_) => pending.future,
      ).show(context);
      await tester.pumpAndSettle();
      await _tap(tester, '下一步');
      await _tap(tester, '下一步');
      await _tap(tester, '全选');
      await tester.tap(find.text('安装已选 (1)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('正在安装推荐模块'), findsOneWidget);
      pending.complete();
      await tester.pumpAndSettle();
      expect(
        await OnboardingPreferences.shared.hasCompletedOnboarding,
        isFalse,
      );
      await _tap(tester, '开始使用');
      expect(await result, isTrue);
      expect(await OnboardingPreferences.shared.hasCompletedOnboarding, isTrue);
    },
  );

  testWidgets(
    'standalone select-all skips current versions and retries only failures',
    (tester) async {
      final context = await _host(tester);
      final stable = PresetModuleItem.fromJson(_source);
      final current = PresetModuleItem.fromJson({
        ..._source,
        'package': 'current',
      });
      final beta = PresetModuleItem.fromJson({
        ..._source,
        'package': 'beta',
        'name': '测试源',
      });
      final client = _CatalogClient(
        () => PresetModuleCatalog(stable: [stable, current], beta: [beta]),
      );
      final installed = {
        stable.package: _installed(stable, 100),
        current.package: _installed(current, 123),
      };
      final attempts = <String>[];
      var reloads = 0;
      final result = PresetModulesSheet(
        catalogClient: client,
        installedModulesProvider: () async => Map.of(installed),
        installModule: (item) async {
          attempts.add(item.package);
          if (item == beta && attempts.length == 2) {
            throw PresetModuleError.networkFailure('连接超时');
          }
          installed[item.package] = _installed(item, item.versionCode);
        },
        onDidInstallModules: () => reloads++,
      ).show(context);
      await tester.pumpAndSettle();
      expect(find.text('欢迎使用番剧下载'), findsNothing);
      expect(find.text('可更新'), findsOneWidget);
      await _tap(tester, '全选');
      await _tap(tester, '安装已选 (2)');
      expect(attempts, [stable.package, beta.package]);
      expect(reloads, 1);
      expect(find.text('部分模块安装失败'), findsOneWidget);
      await _tap(tester, '返回重选');
      expect(client.requests, 1);
      await _tap(tester, '安装已选 (1)');
      expect(attempts, [stable.package, beta.package, beta.package]);
      expect(reloads, 2);
      await _tap(tester, '完成');
      await result;
      expect(find.byType(PresetModulesSheet), findsNothing);
      expect(
        await OnboardingPreferences.shared.hasCompletedOnboarding,
        isFalse,
      );
    },
  );
}

class _Mirror implements URLRewriting {
  @override
  Uri rewrittenURL(Uri url) => url.replace(host: 'mirror.example.org');
}

class _CatalogClient extends PresetModuleClient {
  final PresetModuleCatalog Function() load;
  int requests = 0;

  _CatalogClient(this.load);

  @override
  Future<PresetModuleCatalog> fetchCatalog({CancelToken? cancelToken}) async {
    requests++;
    return load();
  }
}

Future<BuildContext> _host(WidgetTester tester) async {
  const key = ValueKey('host');
  await tester.pumpWidget(
    LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      theme: const GlassThemeData.minimal(),
      child: const MaterialApp(home: SizedBox.expand(key: key)),
    ),
  );
  return tester.element(find.byKey(key));
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).hitTestable());
  await tester.pumpAndSettle();
}
