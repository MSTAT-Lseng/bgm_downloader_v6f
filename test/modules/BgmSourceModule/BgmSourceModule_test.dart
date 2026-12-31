// BgmSourceModule unit tests (non-UI backend components).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmSourceModule/BgmSourceModule.dart';
import 'package:bgm_downloader/modules/BgmSourceParser/BgmSourceParser.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/widgets.dart' show Widget;
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _buildSourceZip({
  required String packageName,
  required String name,
  required String versionName,
  required int versionCode,
  String? signature,
}) {
  final sigLine = signature == null ? '' : 'signature: "$signature"\n';
  final manifest =
      '''
name: "$name"
packageName: "$packageName"
versionName: "$versionName"
versionCode: $versionCode
compatibleParserVersion: "^1.0.0"
developer: Test Dev
$sigLine
features:
  search:
    supportsNativeSearch: false
    request:
      url: "https://example.com/search?q={keyword}"
      method: GET
''';
  final archive = Archive()
    ..addFile(
      ArchiveFile('manifest.yaml', manifest.length, utf8.encode(manifest)),
    );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('SourceModuleStore', () {
    test(
      'installs, updates, reorders, toggles, and uninstalls modules',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('bgm_mod_store_');
        addTearDown(() => tempDir.delete(recursive: true));

        final storageRegistry = SourceStorageRegistry(
          directory: Directory('${tempDir.path}/storage'),
        );
        final store = SourceModuleStore(
          rootDirectory: Directory('${tempDir.path}/modules'),
          storageRegistry: storageRegistry,
        );

        final v1 = _buildSourceZip(
          packageName: 'com.example.alpha',
          name: 'Alpha',
          versionName: '1.0.0',
          versionCode: 1,
          signature: 'token-abc',
        );
        final v2 = _buildSourceZip(
          packageName: 'com.example.alpha',
          name: 'Alpha',
          versionName: '2.0.0',
          versionCode: 2,
          signature: 'token-abc',
        );
        final other = _buildSourceZip(
          packageName: 'com.example.beta',
          name: 'Beta',
          versionName: '1.0.0',
          versionCode: 1,
        );

        final installOutcome = await store.installOrUpdate(v1);
        expect(installOutcome, isA<SourceInstalledOutcome>());
        await store.installOrUpdate(other);

        await store.setEnabled(
          isEnabled: false,
          packageName: 'com.example.alpha',
        );
        final updateOutcome = await store.installOrUpdate(v2);
        expect(updateOutcome, isA<SourceUpdatedOutcome>());
        expect(updateOutcome.record.isEnabled, isFalse);
        expect(updateOutcome.record.versionCode, 2);

        // Re-installing same or older versionCode is rejected.
        expect(
          () => store.installOrUpdate(v1),
          throwsA(isA<SourceModuleError>()),
        );

        // Reordering updates sortOrder.
        final reordered = await store.moveSource(from: 1, to: 0);
        expect(reordered.first.packageName, 'com.example.beta');

        // Verify headless WebView authorization usage summary & cleanup
        final alphaStore = await storageRegistry.storeForPackageName(
          'com.example.alpha',
        );
        await alphaStore.setHeadlessWebViewAuthorization(
          SourceHeadlessWebViewAuthorization.denied,
        );
        final usageAuthOnly = await store.storageUsage('com.example.alpha');
        expect(usageAuthOnly.keyCount, 0);
        expect(usageAuthOnly.cookieCount, 0);
        expect(usageAuthOnly.hasHeadlessWebViewAuthorization, isTrue);
        expect(usageAuthOnly.isEmpty, isFalse);
        expect(usageAuthOnly.displayText, '无已存数据');

        await store.clearPersistentData('com.example.alpha');
        final usageAfterClear = await store.storageUsage('com.example.alpha');
        expect(usageAfterClear.isEmpty, isTrue);
        expect(
          alphaStore.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.notDetermined,
        );

        await alphaStore.setValue(const SourceIntValue(42), 'temp');
        await alphaStore.setHeadlessWebViewAuthorization(
          SourceHeadlessWebViewAuthorization.allowed,
        );

        // Uninstall removes entry, storage, and headless WebView authorization.
        expect(await store.uninstall('com.example.alpha'), isTrue);
        expect(await store.uninstall('com.example.alpha'), isFalse);
        expect(await store.listSources(), hasLength(1));
        final freshAlphaStore = await storageRegistry.storeForPackageName(
          'com.example.alpha',
        );
        expect(freshAlphaStore.keys(), isEmpty);
        expect(
          freshAlphaStore.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.notDetermined,
        );
      },
    );
  });

  group('SourceRemoteUpdateManifest & SourceUpdateClient', () {
    test(
      'parses update YAML and verifies SHA-256 during performUpdate',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bgm_mod_update_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final store = SourceModuleStore(
          rootDirectory: Directory('${tempDir.path}/modules'),
          storageRegistry: SourceStorageRegistry(
            directory: Directory('${tempDir.path}/storage'),
          ),
        );
        final v1 = _buildSourceZip(
          packageName: 'com.example.upd',
          name: 'Upd',
          versionName: '1.0.0',
          versionCode: 1,
        );
        final v2 = _buildSourceZip(
          packageName: 'com.example.upd',
          name: 'Upd',
          versionName: '1.1.0',
          versionCode: 2,
        );
        final v2Hash = crypto.sha256.convert(v2).toString();
        await store.installOrUpdate(v1);

        final yaml =
            '''
packageName: com.example.upd
versionName: "1.1.0"
versionCode: 2
downloadUrl: "https://example.com/upd-v2.zip"
sha256: "$v2Hash"
''';
        final client = SourceUpdateClient(
          fetcher: ({required url, required headers, required timeout}) async {
            if (url.path.endsWith('.yaml')) {
              return SourceUpdateHTTPResponse(
                statusCode: 200,
                finalURL: url,
                data: Uint8List.fromList(utf8.encode(yaml)),
              );
            }
            return SourceUpdateHTTPResponse(
              statusCode: 200,
              finalURL: url,
              data: v2,
            );
          },
        );

        final manifest = SourceRemoteUpdateManifest.parse(
          yamlText: yaml,
          baseUpdateURL: Uri.parse('https://example.com/update.yaml'),
        );
        final outcome = await client.performUpdate(
          packageName: 'com.example.upd',
          remoteManifest: manifest,
          store: store,
        );
        expect(outcome.record.versionCode, 2);
      },
    );

    test('samples up to five sources for launch updates and applies them sequentially', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'bgm_mod_launch_upd_',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final store = SourceModuleStore(
        rootDirectory: Directory('${tempDir.path}/modules'),
        storageRegistry: SourceStorageRegistry(
          directory: Directory('${tempDir.path}/storage'),
        ),
      );

      final v2Archives = <String, Uint8List>{};
      final records = <InstalledSourceRecord>[];
      for (var i = 0; i < 6; i++) {
        final pkg = 'com.example.launch$i';
        final v1 = _buildSourceZip(
          packageName: pkg,
          name: 'Launch $i',
          versionName: '1.0.0',
          versionCode: 1,
        );
        final outcome = await store.installOrUpdate(v1);
        v2Archives[pkg] = _buildSourceZip(
          packageName: pkg,
          name: 'Launch $i',
          versionName: '2.0.0',
          versionCode: 2,
        );
        records.add(
          InstalledSourceRecord(
            packageName: pkg,
            name: outcome.record.name,
            versionName: outcome.record.versionName,
            versionCode: outcome.record.versionCode,
            compatibleParserVersion: outcome.record.compatibleParserVersion,
            description: outcome.record.description,
            developer: outcome.record.developer,
            signatureMode: outcome.record.signatureMode,
            updateURL: Uri.parse('https://example.com/$pkg/update.yaml'),
            capabilities: outcome.record.capabilities,
            archiveFileName: outcome.record.archiveFileName,
            // Include disabled sources in launch sampling.
            isEnabled: i.isEven,
            sortOrder: i,
            installedAt: outcome.record.installedAt,
            updatedAt: outcome.record.updatedAt,
          ),
        );
      }

      // Source without updateURL must be skipped before sampling.
      final noUpdateRecord = InstalledSourceRecord(
        packageName: 'com.example.noupdate',
        name: 'No Update',
        versionName: '1.0.0',
        versionCode: 1,
        compatibleParserVersion: '^1.0.0',
        description: '',
        developer: 'Test Dev',
        signatureMode: SourceSignatureMode.unsigned,
        capabilities: records.first.capabilities,
        archiveFileName: 'com.example.noupdate.zip',
        isEnabled: true,
        sortOrder: 99,
        installedAt: records.first.installedAt,
        updatedAt: records.first.updatedAt,
      );

      final checkedPackages = <String>[];
      final client = SourceUpdateClient(
        fetcher: ({required url, required headers, required timeout}) async {
          final pkg = url.pathSegments.first;
          if (url.path.endsWith('.yaml')) {
            checkedPackages.add(pkg);
            if (pkg == 'com.example.launch1') {
              return SourceUpdateHTTPResponse(
                statusCode: 500,
                finalURL: url,
                data: Uint8List(0),
              );
            }
            final yaml =
                '''
packageName: $pkg
versionName: "2.0.0"
versionCode: 2
downloadUrl: "https://example.com/$pkg/v2.zip"
''';
            return SourceUpdateHTTPResponse(
              statusCode: 200,
              finalURL: url,
              data: Uint8List.fromList(utf8.encode(yaml)),
            );
          }
          if (pkg == 'com.example.launch2') {
            return SourceUpdateHTTPResponse(
              statusCode: 500,
              finalURL: url,
              data: Uint8List(0),
            );
          }
          return SourceUpdateHTTPResponse(
            statusCode: 200,
            finalURL: url,
            data: v2Archives[pkg]!,
          );
        },
      );

      final updates = await client.checkForLaunchUpdates([
        ...records,
        noUpdateRecord,
      ], random: math.Random(0));
      expect(checkedPackages, hasLength(5));
      expect(checkedPackages, isNot(contains('com.example.noupdate')));
      expect(
        updates.map((u) => u.installed.packageName),
        isNot(contains('com.example.launch1')),
      );
      for (var i = 1; i < updates.length; i++) {
        expect(
          updates[i].installed.sortOrder,
          greaterThan(updates[i - 1].installed.sortOrder),
        );
      }

      final updated = await client.performLaunchUpdates(updates, store: store);
      expect(
        updated.map((r) => r.packageName),
        isNot(contains('com.example.launch2')),
      );
      expect(updated.every((r) => r.versionCode == 2), isTrue);
    });
  });

  group('WebViewProgressController', () {
    test('moves monotonically forward and hides cleanly', () {
      final controller = WebViewProgressController();
      addTearDown(controller.dispose);

      controller.start();
      expect(controller.isVisible, isTrue);
      expect(controller.targetProgress, 0.0);

      controller.update(0.6);
      expect(controller.targetProgress, 0.6);

      // Values below current target are ignored.
      controller.update(0.3);
      expect(controller.targetProgress, 0.6);

      controller.hide();
      expect(controller.isVisible, isFalse);
    });
  });

  test(
    'gesture preferences update a live player without changing its normal rate',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = PlaybackPreferences();
      addTearDown(preferences.dispose);
      final player = SourceNativePlayerController(
        playbackPreferences: preferences,
      );
      addTearDown(player.dispose);
      player.setSelectedPlaybackRate(1.25);
      expect(player.longPressPlaybackRate, 2);
      expect(player.doubleTapSeekInterval, const Duration(seconds: 10));
      var updates = 0;
      player.addListener(() => updates++);
      await preferences.update(
        longPressPlaybackRate: LongPressPlaybackRate.x3,
        doubleTapSeekDuration: DoubleTapSeekDuration.seconds45,
      );
      expect(updates, 1);
      expect(player.longPressPlaybackRate, 3);
      expect(player.doubleTapSeekInterval, const Duration(seconds: 45));
      expect(player.effectivePlaybackRate, 1.25);
    },
  );

  group('SourceNativePlayerController.sanitizeHeaders', () {
    test('rejects invalid tokens, control chars, and duplicates; builds Cookie header', () {
      final url = Uri.parse('https://cdn.example.com/video.m3u8');
      final headers = SourceNativePlayerController.sanitizeHeaders(
        <String, String>{
          'User-Agent': 'BgmTest/1.0',
          'user-agent': 'Duplicate/2.0',
          'Bad Header': 'value',
          'X-Ctrl': 'abc\r\ndef',
          'Referer': 'https://example.com/',
        },
        url: url,
        cookies: <SourceStoredCookie>[
          SourceStoredCookie(
            name: 'token',
            value: 'xyz',
            domain: 'example.com',
            path: '/',
          ),
        ],
      );

      expect(headers['User-Agent'], 'BgmTest/1.0');
      expect(headers['Referer'], 'https://example.com/');
      expect(headers['Cookie'], 'token=xyz');
      expect(headers.containsKey('user-agent'), isFalse);
      expect(headers.containsKey('Bad Header'), isFalse);
      expect(headers.containsKey('X-Ctrl'), isFalse);
    });
  });

  group('SourceModuleTile & SourceManagementPage widgets', () {
    testWidgets('renders SourceModuleTile metadata and capability badges', (
      tester,
    ) async {
      final tempDir = await Directory.systemTemp.createTemp('bgm_tile_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final store = SourceModuleStore(rootDirectory: tempDir);
      final record = InstalledSourceRecord(
        packageName: 'com.example.tile',
        name: '测试源',
        versionName: '1.2.3',
        versionCode: 2,
        compatibleParserVersion: '^1.0.0',
        description: '用于验证列表项渲染',
        developer: '开发者A',
        signatureMode: SourceSignatureMode.unsigned,
        capabilities: const SourceCapabilitySummary(
          supportsNativeSearch: true,
          requiresCookieVerification: true,
          hasEpisodesFeature: true,
          supportsNativeEpisodes: true,
          hasVideoFeature: false,
          supportsNativeVideo: false,
        ),
        archiveFileName: 'com.example.tile.zip',
        isEnabled: true,
        sortOrder: 0,
        installedAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
      );

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: MaterialApp(
            home: GlassGroupedSection(
              surfaceStyle: GlassSurfaceStyle.solid,
              children: <Widget>[
                SourceModuleTile(
                  record: record,
                  store: store,
                  onToggleEnabled: (_) {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('测试源'), findsOneWidget);
      expect(find.text('开发者A · v1.2.3'), findsOneWidget);
      expect(find.text('原生搜索'), findsOneWidget);
      expect(find.text('Cookie 验证'), findsOneWidget);
      expect(find.text('原生选集'), findsOneWidget);
      expect(find.text('网页观看'), findsOneWidget);
    });

    testWidgets('renders empty state on SourceManagementPage', (tester) async {
      final tempDir = await Directory.systemTemp.createTemp('bgm_empty_src_');
      addTearDown(() => tempDir.delete(recursive: true));

      final store = SourceModuleStore(rootDirectory: tempDir);
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: MaterialApp(home: SourceManagementPage(store: store)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('暂未安装搜索源'), findsOneWidget);
      expect(find.text('添加搜索源'), findsOneWidget);
    });
  });
}
