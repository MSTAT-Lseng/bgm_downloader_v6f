// BgmSourceModule unit tests (non-UI backend components).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bgm_downloader/modules/BgmSourceModule/BgmSourceModule.dart';
import 'package:bgm_downloader/modules/BgmSourceParser/BgmSourceParser.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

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

        // Uninstall removes entry and storage.
        expect(await store.uninstall('com.example.alpha'), isTrue);
        expect(await store.uninstall('com.example.alpha'), isFalse);
        expect(await store.listSources(), hasLength(1));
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
  });
}
