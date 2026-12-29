// BgmSourceParser unit tests (non-JS-engine components).
// NOTE: JS runtime execution tests require the native QuickJS library on a
// target device/runner and are left as TODO placeholders.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bgm_downloader/modules/BgmSourceParser/BgmSourceParser.dart';
import 'package:charset/charset.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildZip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const String _minimalManifest = '''
name: Demo Source
packageName: com.example.demo
versionName: "1.0.0"
versionCode: 1
compatibleParserVersion: "^1.0.0"
developer: Demo Dev
features:
  search:
    supportsNativeSearch: false
    request:
      url: "https://example.com/search?q={keyword}"
      method: GET
''';

void main() {
  group('SourceVersionRange', () {
    test('parses and evaluates SemVer ranges', () {
      const v100 = SourceSemanticVersion(major: 1, minor: 0, patch: 0);
      const v123 = SourceSemanticVersion(major: 1, minor: 2, patch: 3);
      const v200 = SourceSemanticVersion(major: 2, minor: 0, patch: 0);

      expect(SourceVersionRange.tryParse('^1.0.0')!.contains(v123), isTrue);
      expect(SourceVersionRange.tryParse('^1.0.0')!.contains(v200), isFalse);
      expect(SourceVersionRange.tryParse('~1.2.0')!.contains(v123), isTrue);
      expect(
        SourceVersionRange.tryParse(
          '~1.2.0',
        )!.contains(const SourceSemanticVersion(major: 1, minor: 3, patch: 0)),
        isFalse,
      );
      expect(
        SourceVersionRange.tryParse('1.0.0 - 1.2.3')!.contains(v100),
        isTrue,
      );
      expect(
        SourceVersionRange.tryParse('1.0.0 - 1.2.3')!.contains(v123),
        isTrue,
      );
      expect(
        SourceVersionRange.tryParse('1.x || 2.0.0')!.contains(v200),
        isTrue,
      );
      expect(
        SourceVersionRange.tryParse('>=1.0.0 <2.0.0')!.contains(v123),
        isTrue,
      );
      expect(SourceVersionRange.tryParse(''), isNull);
    });
  });

  group('SourceYAMLParser & SourceManifest', () {
    test('parses valid minimal manifest with fallback defaults', () {
      final manifest = SourceManifest.parse(_minimalManifest);
      expect(manifest.name, 'Demo Source');
      expect(manifest.packageName, 'com.example.demo');
      expect(manifest.versionCode, 1);
      expect(manifest.features.search.supportsNativeSearch, isFalse);
      expect(manifest.features.episodes, isNull);
      expect(manifest.features.video, isNull);
      expect(manifest.requiresJavaScriptRuntime, isFalse);
    });

    test('rejects invalid packageName and missing search feature', () {
      expect(
        () => SourceManifest.parse(
          _minimalManifest.replaceFirst('com.example.demo', 'invalid'),
        ),
        throwsA(isA<SourceParserError>()),
      );
      expect(
        () => SourceManifest.parse('''
name: No Search
packageName: com.example.nosearch
versionName: "1.0.0"
versionCode: 1
compatibleParserVersion: "^1.0.0"
developer: Dev
features: {}
'''),
        throwsA(isA<SourceParserError>()),
      );
    });

    test('validates webView.scripts paths and wildcards', () {
      const config = SourceWebViewUserScriptConfig(
        path: 'webview/adblock.js',
        matchURLPatterns: ['*://*.example.com/*'],
        excludeURLPatterns: ['*://example.com/login*'],
      );
      expect(config.matchesURLString('https://example.com/watch/1'), isTrue);
      expect(
        config.matchesURLString('https://sub.example.com/watch/1'),
        isTrue,
      );
      expect(config.matchesURLString('https://example.com/login?a=1'), isFalse);
      expect(config.matchesURLString('https://other.org/'), isFalse);
    });
  });

  group('SourceZipArchive', () {
    test('discovers manifest inside single top-level folder', () {
      final zipBytes = _buildZip({
        'demo/manifest.yaml': utf8.encode(_minimalManifest),
        'demo/script.js': utf8.encode('function parseSearch() { return []; }'),
      });
      final archive = SourceZipArchive.fromBytes(zipBytes);
      expect(archive.moduleRootPrefix, 'demo/');
      expect(archive.manifestFileName, 'manifest.yaml');
      expect(
        archive.utf8StringForRelativePath('script.js'),
        'function parseSearch() { return []; }',
      );
    });

    test('rejects path traversal and missing manifest', () {
      expect(
        () => SourceZipArchive.resolveRelativePath('../evil.js'),
        throwsA(isA<SourceParserError>()),
      );
      final noManifest = _buildZip({'readme.txt': utf8.encode('hello')});
      expect(
        () => SourceZipArchive.fromBytes(noManifest),
        throwsA(
          isA<SourceParserError>().having(
            (e) => e.kind,
            'kind',
            SourceParserErrorKind.missingManifest,
          ),
        ),
      );
    });
  });

  group('DartHTMLBridgeSession', () {
    test('supports basic CSS selection, attributes, text, and absUrl', () {
      final session = DartHTMLBridgeSession();
      final doc = session.parseDocument(
        html: '<html><body><div class="Card"><a href="/anime/42">Hello<br><span>World</span></a><script>var x = 1;</script></div></body></html>',
        baseURI: 'https://example.com/list/',
        asFragment: false,
      );

      final link = session.selectFirst(doc, '.Card > a');
      expect(link, isNotNull);
      expect(session.text(link!, ownOnly: false), 'Hello World');
      expect(session.text(link, ownOnly: true), 'Hello');
      expect(session.attribute(link, 'href'), '/anime/42');
      expect(session.absoluteURL(link, 'href'), 'https://example.com/anime/42');
      expect(
        session.attribute(link, 'abs:href'),
        'https://example.com/anime/42',
      );
      expect(session.hasClass(session.parent(link)!, 'card'), isTrue);
      expect(session.data(doc), 'var x = 1;');
      expect(session.tagName(doc), '#root');
    });

    test('reports invalid or unimplemented CSS selectors cleanly', () {
      final session = DartHTMLBridgeSession();
      final doc = session.parseDocument(
        html: '<div><span>a</span></div>',
        baseURI: '',
        asFragment: false,
      );
      expect(
        () => session.select(doc, 'span:contains(a)'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('SourceCharsetDecoder', () {
    test('decodes UTF-8 and GBK content accurately', () {
      final utf8Bytes = Uint8List.fromList(utf8.encode('番剧下载'));
      expect(SourceCharsetDecoder.decode(utf8Bytes), '番剧下载');

      final gbkBytes = Uint8List.fromList(gbk.encode('番剧搜索'));
      expect(
        SourceCharsetDecoder.decode(gbkBytes, preferredCharset: 'gbk'),
        '番剧搜索',
      );
      expect(SourceCharsetDecoder.decode(gbkBytes), '番剧搜索');
    });
  });

  group('SourcePersistentStore', () {
    test('persists values and matches/expires cookies', () async {
      final tempDir = await Directory.systemTemp.createTemp('bgm_store_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final file = SourceStorageRegistry.storageFileForPackageName(
        'com.example.demo',
        inDirectory: tempDir,
      );
      final store = await SourcePersistentStore.open(
        packageName: 'com.example.demo',
        file: file,
      );
      await store.setValue(const SourceStringValue('abc'), 'token');
      await store.saveSetCookieHeaders([
        'sid=123; Path=/; Secure',
        'old=1; Max-Age=0',
      ], Uri.parse('https://sub.example.com/search'));

      final reloaded = await SourcePersistentStore.open(
        packageName: 'com.example.demo',
        file: file,
      );
      expect(reloaded.valueForKey('token')?.stringValue, 'abc');
      expect(
        reloaded.cookieHeader(url: Uri.parse('https://sub.example.com/play')),
        'sid=123',
      );
      expect(
        reloaded.cookieHeader(url: Uri.parse('http://sub.example.com/play')),
        isNull,
      );
    });
  });

  group('SourceSignatureVerifier', () {
    test(
      'verifies detached Ed25519 signature over canonical UTF-8 payload',
      () async {
        final keyPair = await Ed25519().newKeyPair();
        final pubKey = await keyPair.extractPublicKey();
        final pubKeyB64 = base64Encode(pubKey.bytes);

        final manifest =
            '''
name: Signed Source
packageName: com.example.signed
versionName: "1.0.0"
versionCode: 1
compatibleParserVersion: "^1.0.0"
developer: Signed Dev
signature: "ed25519:$pubKeyB64"
features:
  search:
    supportsNativeSearch: false
    request:
      url: "https://example.com/s?q={keyword}"
''';

        final unsignedBytes = _buildZip({
          'manifest.yaml': utf8.encode(manifest),
        });
        final unsignedArchive = SourceZipArchive.fromBytes(unsignedBytes);
        final payload = SourceSignatureVerifier.canonicalDetachedSigningPayload(
          unsignedArchive,
        );
        final sig = await Ed25519().sign(payload, keyPair: keyPair);

        final signedBytes = _buildZip({
          'manifest.yaml': utf8.encode(manifest),
          'SIGNATURE': utf8.encode(base64Encode(sig.bytes)),
        });
        final loaded = await SourcePackage.loadFromZipData(
          signedBytes,
          verifyCryptographicSignature: true,
        );
        expect(loaded.manifest.packageName, 'com.example.signed');
      },
    );
  });

  group('Headless WebView (v1.0.1)', () {
    test('parser version is 1.0.1 and matches ^1.0.1 range', () {
      expect(BgmSourceParser.version, '1.0.1');
      expect(
        BgmSourceParser.semanticVersion,
        const SourceSemanticVersion(major: 1, minor: 0, patch: 1),
      );
      final range = SourceVersionRange.tryParse('^1.0.1')!;
      expect(range.contains(BgmSourceParser.semanticVersion), isTrue);
      expect(
        range.contains(
          const SourceSemanticVersion(major: 1, minor: 0, patch: 0),
        ),
        isFalse,
      );
    });

    test(
      'standard contracts expose expected metadata for all three stages',
      () {
        for (final (stage, method, resultType) in const [
          (SourceHeadlessWebViewStage.search, 'resolveSearch', 'SearchResult'),
          (
            SourceHeadlessWebViewStage.episodes,
            'resolveEpisodes',
            'EpisodeCatalog',
          ),
          (SourceHeadlessWebViewStage.video, 'resolveVideo', 'VideoStream'),
        ]) {
          final contract = SourceHeadlessWebViewContract.standard(stage);
          expect(contract.version, '1.0.1');
          expect(contract.stage, stage);
          expect(contract.bridgeGlobal, '__bgmParser');
          expect(contract.resolveMethod, method);
          expect(contract.genericResolveMethod, 'resolve');
          expect(contract.rejectMethod, 'reject');
          expect(contract.resultType, resultType);

          final serialized = contract.toSourceValue().objectValue!;
          expect(serialized['stage']?.stringValue, stage.rawValue);
          expect(serialized['resolveMethod']?.stringValue, method);
          expect(serialized['resultType']?.stringValue, resultType);
          expect(serialized['payloadSchema']?.objectValue, isNotNull);
        }
      },
    );

    test(
      'persists authorization independently of clearValues/clearCookies',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('bgm_hl_store_');
        addTearDown(() => tempDir.delete(recursive: true));

        final file = SourceStorageRegistry.storageFileForPackageName(
          'com.example.headless',
          inDirectory: tempDir,
        );
        final store = await SourcePersistentStore.open(
          packageName: 'com.example.headless',
          file: file,
        );
        expect(
          store.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.notDetermined,
        );

        await store.setValue(const SourceStringValue('v'), 'k');
        await store.upsertCookie(
          SourceStoredCookie(name: 'sid', value: '1', domain: 'example.com'),
        );
        await store.setHeadlessWebViewAuthorization(
          SourceHeadlessWebViewAuthorization.denied,
        );

        // clearValues / clearCookies must NOT alter headless WebView authorization.
        await store.clearValues();
        await store.clearCookies();
        expect(
          store.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.denied,
        );

        final reloaded = await SourcePersistentStore.open(
          packageName: 'com.example.headless',
          file: file,
        );
        expect(
          reloaded.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.denied,
        );

        await reloaded.resetHeadlessWebViewAuthorization();
        expect(
          reloaded.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.notDetermined,
        );

        await reloaded.setHeadlessWebViewAuthorization(
          SourceHeadlessWebViewAuthorization.allowed,
        );
        await reloaded.eraseAllFromDisk();
        expect(
          reloaded.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.notDetermined,
        );
      },
    );

    test(
      'authorization coordinator persists allow/deny and skips unavailable',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('bgm_hl_coord_');
        addTearDown(() => tempDir.delete(recursive: true));

        final file = SourceStorageRegistry.storageFileForPackageName(
          'com.example.coord',
          inDirectory: tempDir,
        );
        final store = await SourcePersistentStore.open(
          packageName: 'com.example.coord',
          file: file,
        );
        final prompt = SourceHeadlessWebViewAuthorizationPrompt(
          packageName: 'com.example.coord',
          sourceName: 'Coord Test',
          stage: SourceHeadlessWebViewStage.search,
          targetURL: Uri.parse('https://example.com/search'),
        );

        var calls = 0;
        final unavailable = await SourceHeadlessWebViewAuthorizationCoordinator
            .shared
            .requestAuthorization(
              prompt: prompt,
              store: store,
              customHandler: (_) async {
                calls += 1;
                return SourceHeadlessWebViewAuthorizationDecision.unavailable;
              },
            );
        expect(unavailable.approved, isFalse);
        expect(unavailable.status, 'unavailable');
        expect(
          store.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.notDetermined,
        );

        final denied = await SourceHeadlessWebViewAuthorizationCoordinator
            .shared
            .requestAuthorization(
              prompt: prompt,
              store: store,
              customHandler: (_) async {
                calls += 1;
                return SourceHeadlessWebViewAuthorizationDecision.deny;
              },
            );
        expect(denied.approved, isFalse);
        expect(denied.status, 'denied');
        expect(
          store.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.denied,
        );

        // Subsequent call must NOT re-prompt.
        final secondDenied = await SourceHeadlessWebViewAuthorizationCoordinator
            .shared
            .requestAuthorization(
              prompt: prompt,
              store: store,
              customHandler: (_) async {
                calls += 1;
                return SourceHeadlessWebViewAuthorizationDecision.allow;
              },
            );
        expect(secondDenied.approved, isFalse);
        expect(secondDenied.status, 'denied');
        expect(calls, 2);

        await store.resetHeadlessWebViewAuthorization();
        final allowed = await SourceHeadlessWebViewAuthorizationCoordinator
            .shared
            .requestAuthorization(
              prompt: prompt,
              store: store,
              customHandler: (_) async {
                calls += 1;
                return SourceHeadlessWebViewAuthorizationDecision.allow;
              },
            );
        expect(allowed.approved, isTrue);
        expect(allowed.status, 'allowed');
        expect(
          store.headlessWebViewAuthorization(),
          SourceHeadlessWebViewAuthorization.allowed,
        );
        expect(calls, 3);
      },
    );
  });

  // TODO: Add SourceJSRuntime integration tests covering QuickJS evaluation,
  // env.runtime/env.htmlEngine, Mailbox RPC blocking, HTTP request budgets,
  // require(), and cookie verification triggers once run on a QuickJS-enabled host.
}
