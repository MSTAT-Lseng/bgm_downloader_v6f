// BgmImportExport tests with isolated, file-backed stores.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmFavorite/BgmFavorite.dart';
import 'package:bgm_downloader/modules/BgmImportExport/BgmImportExport.dart';
import 'package:bgm_downloader/modules/BgmSourceModule/BgmSourceModule.dart';
import 'package:bgm_downloader/modules/BgmURLRewrite/BgmURLRewrite.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.utc(2026, 1, 2, 3, 4, 5, 123);
const _date = '2026-01-02T03:04:05Z';

class _DevicePreferences extends Fake implements SharedPreferences {
  final _values = <String, String>{};

  @override
  Object? get(String key) => _values[key];

  @override
  Future<bool> setString(String key, String value) async {
    _values[key] = value;
    return true;
  }
}

class _Device {
  final FavoriteStore favorites;
  final SourceModuleStore sources;
  final URLRewriteStore rules;
  final playback = PlaybackPreferences(preferences: _DevicePreferences());
  late final service = ImportExportService(
    favoriteStore: favorites,
    sourceModuleStore: sources,
    urlRewriteStore: rules,
    playbackPreferences: playback,
    now: () => _now,
  );

  _Device(String path, {List<URLRewriteBuiltInRule> builtIns = const []})
    : favorites = FavoriteStore(file: File('$path/favorites.json')),
      sources = SourceModuleStore(rootDirectory: Directory('$path/sources')),
      rules = URLRewriteStore(
        file: File('$path/rules.json'),
        builtInRules: builtIns,
        now: () => _now,
      ) {
    addTearDown(rules.dispose);
    addTearDown(playback.dispose);
  }
}

Uint8List _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.add(ArchiveFile.bytes(entry.key, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

Uint8List _source(String name, int version, {String? publisher}) {
  final yaml =
      '''
name: "$name"
packageName: "com.example.$name"
versionName: "$version.0.0"
versionCode: $version
compatibleParserVersion: "^1.0.0"
developer: "Dev"
${publisher == null ? '' : 'signature: "$publisher"'}
features:
  search:
    supportsNativeSearch: false
    request:
      url: "https://example.com/search"
      method: GET
      keywordParam: q
''';
  return _zip({'manifest.yaml': utf8.encode(yaml)});
}

Map<String, Object> _favorite(
  int id, {
  int rating = 8,
  String updatedAt = _date,
}) => {
  'subject_id': id,
  'status': 'on_hold',
  'rating': rating,
  'comment': '备注',
  'created_at': '2025-12-01T03:04:05Z',
  'updated_at': updatedAt,
};

Map<String, Object> _rule(String name, int version, {String pattern = 'old'}) =>
    {
      'name': name,
      'original_url': pattern,
      'replacement_url': 'new',
      'version': version,
    };

Uint8List _json(Object value) => utf8.encode(jsonEncode(value));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({'BgmLogger.loggingEnabled': false});

  late Directory temp;
  late _Device device;
  late File input;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bgm_import_');
    addTearDown(() => temp.delete(recursive: true));
    device = _Device('${temp.path}/device');
    input = File('${temp.path}/payload.bin');
  });

  Future<ImportExportResult> restore(List<int> bytes) async {
    await input.writeAsBytes(bytes);
    return device.service.importPayload(from: input);
  }

  test('exports iOS v1 JSON and unchanged source bytes, then restores into fresh stores', () async {
    final other = _Device('${temp.path}/other');
    final favorite = FavoriteEntry.fromJson(_favorite(12));
    await other.favorites.importFavorites([favorite]);
    final alpha = _source('alpha', 1);
    await other.sources.installOrUpdate(alpha);
    await other.sources.setEnabled(
      packageName: 'com.example.alpha',
      isEnabled: false,
    );
    other.rules.addRule(
      name: 'test',
      originalURLPattern: 'old',
      replacementURL: 'new',
      version: 3,
    );
    await other.playback.update(
      longPressPlaybackRate: LongPressPlaybackRate.x3,
      doubleTapSeekDuration: DoubleTapSeekDuration.seconds45,
      maxConcurrentDownloads: ConcurrentDownloadLimit.five,
    );
    final file = await other.service.exportArchive(to: temp);
    expect(
      file.uri.pathSegments.last,
      matches(RegExp(r'^番剧下载-\d{8}-\d{6}-[0-9A-F]{8}\.zip$')),
    );
    final archive = ZipDecoder().decodeBytes(
      await file.readAsBytes(),
      verify: true,
    );
    final files = {for (final f in archive) f.name: f.content};
    expect(
      files.keys,
      unorderedEquals([
        'import-export.json',
        'favorites/favorites.json',
        'sources/com.example.alpha.zip',
        'url-rewrite/rules.json',
        'playback/preferences.json',
      ]),
    );
    expect(jsonDecode(utf8.decode(files['import-export.json']!)), {
      'format_version': 1,
      'module_version': '1.0.0',
      'exported_at': _date,
      'favorites_file': 'favorites/favorites.json',
      'sources': [
        {
          'package_name': 'com.example.alpha',
          'name': 'alpha',
          'version_name': '1.0.0',
          'version_code': 1,
          'archive_file': 'sources/com.example.alpha.zip',
          'is_enabled': false,
          'sort_order': 0,
        },
      ],
      'url_rewrite_file': 'url-rewrite/rules.json',
      'playback_preferences_file': 'playback/preferences.json',
    });
    expect(jsonDecode(utf8.decode(files['playback/preferences.json']!)), {
      'long_press_playback_rate': 3,
      'double_tap_seek_seconds': 45,
      'max_concurrent_downloads': 5,
    });
    expect(files['sources/com.example.alpha.zip'], alpha);
    expect(jsonDecode(utf8.decode(files['favorites/favorites.json']!)), [
      _favorite(12),
    ]);
    expect(
      jsonDecode(
        utf8.decode(files['url-rewrite/rules.json']!),
      )[0]['created_at'],
      _date,
    );

    final result = await device.service.importPayload(from: file);
    expect(result.payloadKind, ImportExportPayloadKind.fullArchive);
    expect(result.hasFailures, isFalse, reason: result.summaryMessage);
    expect(result.didChangeContent, isTrue);
    expect(result.favorites.summary?.inserted, 1);
    expect(result.sources.single, isA<SourceImportInstalled>());
    expect(result.urlRewrite.summary?.inserted, 1);
    expect(result.playbackPreferences.summary?.didChange, isTrue);
    expect(device.playback.longPressPlaybackRate, LongPressPlaybackRate.x3);
    expect(
      device.playback.doubleTapSeekDuration,
      DoubleTapSeekDuration.seconds45,
    );
    expect(
      device.playback.maxConcurrentDownloads,
      ConcurrentDownloadLimit.five,
    );
    expect(await device.favorites.listFavorites(), [favorite]);
    expect((await device.sources.listSources()).single.isEnabled, isFalse);
    expect(
      await device.sources.installedArchiveData('com.example.alpha'),
      alpha,
    );
    expect(device.rules.listRules().single.version, 3);

    await device.sources.setEnabled(
      packageName: 'com.example.alpha',
      isEnabled: true,
    );
    final again = await device.service.importPayload(from: file);
    expect(again.hasFailures, isFalse);
    expect(again.didChangeContent, isFalse);
    expect(again.favorites.summary?.keptLocal, 1);
    expect(again.sources.single, isA<SourceImportSkippedUpToDate>());
    expect(again.urlRewrite.summary?.skipped, 1);
    expect(again.playbackPreferences.summary?.didChange, isFalse);
    expect((await device.sources.listSources()).single.isEnabled, isTrue);
  });

  test('standalone favorites merge by timestamp and reject invalid batches atomically', () async {
    final first = await restore(_json([_favorite(1), _favorite(2)]));
    expect(first.payloadKind, ImportExportPayloadKind.favoritesFile);
    expect(first.favorites.summary?.inserted, 2);
    final result = await restore(
      _json([
        _favorite(1, rating: 3, updatedAt: '2026-02-02T00:00:00Z'),
        _favorite(1),
        _favorite(2, rating: 4),
        _favorite(3),
      ]),
    );
    expect(
      result.favorites.summary,
      const FavoriteImportSummary(inserted: 1, overwritten: 1, keptLocal: 1),
    );
    expect((await device.favorites.favorite(1))?.rating, 3);
    expect((await device.favorites.favorite(2))?.rating, 8);
    final invalid = await restore(
      _json([_favorite(4), _favorite(5, rating: 12)]),
    );
    expect(invalid.hasFailures, isTrue);
    expect(invalid.didChangeContent, isFalse);
    expect(await device.favorites.favorite(4), isNull);
  });

  test(
    'standalone rules honor priority, built-ins, validation and versions',
    () async {
      device = _Device(
        '${temp.path}/with-built-ins',
        builtIns: URLRewriteBuiltInRules.all,
      );
      final builtin = device.rules.listRules().first;
      await restore(_json([_rule('local', 1)]));
      final result = await restore(
        _json([
          _rule('a', 1),
          _rule('b', 2),
          _rule('local', 2),
          _rule('b', 3),
          _rule('bad', 1, pattern: '['),
          _rule(builtin.name, 99),
        ]),
      );
      expect(result.payloadKind, ImportExportPayloadKind.urlRewriteRulesFile);
      expect(
        result.urlRewrite.summary,
        const URLRewriteImportSummary(
          inserted: 2,
          updated: 1,
          skipped: 1,
          invalid: 2,
        ),
      );
      expect(result.summaryMessage, 'URL 重写：新增 2 条，更新 1 条，跳过 1 条，无效 2 条');
      final stored = device.rules.listRules();
      expect(stored.take(3).map((rule) => rule.name), ['a', 'b', 'local']);
      expect(stored[2].version, 2);
      expect(stored[3], builtin);
    },
  );

  test('standalone ZIP installs, skips older versions and reports invalid packages', () async {
    final installed = await restore(_source('alpha', 2));
    expect(installed.payloadKind, ImportExportPayloadKind.searchSourceArchive);
    expect(installed.sources.single, isA<SourceImportInstalled>());
    final skipped = await restore(_source('alpha', 1));
    expect(
      (skipped.sources.single as SourceImportSkippedUpToDate)
          .installedVersionCode,
      2,
    );
    expect(skipped.didChangeContent, isFalse);
    final broken = await restore(
      _zip({'readme.txt': utf8.encode('not a source')}),
    );
    expect(broken.sources.single, isA<SourceImportFailed>());
    expect(broken.hasFailures, isTrue);
  });

  test('restores only successful source slots, keeping local state on failed and skipped updates', () async {
    final other = _Device('${temp.path}/other');
    await device.sources.installOrUpdate(_source('alpha', 1));
    await device.sources.installOrUpdate(_source('local', 1));
    await device.sources.installOrUpdate(_source('current', 2));
    await device.sources.installOrUpdate(
      _source('pinned', 1, publisher: 'publisher-one'),
    );
    await other.sources.installOrUpdate(_source('beta', 1));
    await other.sources.installOrUpdate(
      _source('pinned', 2, publisher: 'publisher-two'),
    );
    await other.sources.installOrUpdate(_source('current', 1));
    await other.sources.installOrUpdate(_source('alpha', 2));
    for (final record in await other.sources.listSources()) {
      await other.sources.setEnabled(
        isEnabled: false,
        packageName: record.packageName,
      );
    }
    final archive = await other.service.exportArchive(to: temp);
    final result = await device.service.importPayload(from: archive);
    expect(result.hasFailures, isTrue);
    expect(result.didChangeContent, isTrue);
    expect(result.sources, [
      isA<SourceImportInstalled>(),
      isA<SourceImportFailed>(),
      isA<SourceImportSkippedUpToDate>(),
      isA<SourceImportUpdated>(),
    ]);
    expect(
      (result.sources.last as SourceImportUpdated).previousVersionName,
      '1.0.0',
    );
    final records = await device.sources.listSources();
    expect(records.map((r) => r.name), [
      'beta',
      'local',
      'current',
      'pinned',
      'alpha',
    ]);
    expect(records.map((r) => r.isEnabled), [false, true, true, true, false]);
    expect(records.map((r) => r.versionCode), [1, 1, 2, 1, 2]);
  });

  test('wrapped iOS manifest resolves relative paths and reports failures independently', () async {
    final result = await restore(
      _zip({
        '__MACOSX/._backup': [],
        '.DS_Store': [],
        'backup/import-export.json': _json({
          'format_version': 1,
          'module_version': '1.0.0',
          'exported_at': _date,
          'favorites_file': './favorites.json',
          'sources': [
            {
              'archive_file': 'sources/missing.zip',
              'name': 'missing',
              'package_name': 'com.example.missing',
              'version_code': 1,
              'version_name': '1.0.0',
              'sort_order': 0,
              'is_enabled': true,
            },
          ],
          'url_rewrite_file': r'url-rewrite\rules.json',
        }),
        'backup/favorites.json': _json([_favorite(23), _favorite(0)]),
        'backup/url-rewrite/rules.json': _json([
          {
            ..._rule('ios', 1),
            'id': '87D7D429-E6A2-40D8-A381-8657F44EAC1C',
            'is_built_in': true,
            'created_at': _date,
          },
        ]),
      }),
    );
    expect(result.payloadKind, ImportExportPayloadKind.fullArchive);
    expect(result.favorites.isFailure, isTrue);
    expect(result.sources.single, isA<SourceImportFailed>());
    expect(result.urlRewrite.summary?.inserted, 1);
    expect(result.hasFailures, isTrue);
    expect(result.didChangeContent, isTrue);
    expect(await device.favorites.listFavorites(), isEmpty);
    expect(device.rules.listRules().single.isBuiltIn, isFalse);
    expect(device.rules.listRules().single.createdAt, DateTime.parse(_date));
  });

  test(
    'invalid dates cannot overwrite favorites or block valid sources',
    () async {
      await restore(_json([_favorite(1)]));
      final result = await restore(
        _zip({
          'import-export.json': _json({
            'format_version': 1,
            'module_version': '1.0.0',
            'exported_at': _date,
            'favorites_file': 'favorites.json',
            'url_rewrite_file': 'missing.json',
            'sources': [
              {
                'archive_file': 'source.zip',
                'name': 'alpha',
                'package_name': 'com.example.alpha',
                'version_code': 1,
                'version_name': '1.0.0',
                'sort_order': 0,
                'is_enabled': false,
              },
            ],
          }),
          'favorites.json': _json([
            _favorite(1, rating: 1, updatedAt: '2026-02-31T12:00:00Z'),
          ]),
          'source.zip': _source('alpha', 1),
        }),
      );
      expect(result.favorites.isFailure, isTrue);
      expect(result.urlRewrite.isFailure, isTrue);
      expect(result.sources.single, isA<SourceImportInstalled>());
      expect(result.didChangeContent, isTrue);
      expect((await device.favorites.favorite(1))?.rating, 8);
      expect((await device.sources.listSources()).single.isEnabled, isFalse);
    },
  );

  test(
    'queued exports see previous imports and produce distinct files',
    () async {
      await input.writeAsBytes(_json([_favorite(1)]));
      final pendingImport = device.service.importPayload(from: input);
      final first = device.service.exportArchive(to: temp);
      final second = device.service.exportArchive(to: temp);
      expect((await pendingImport).didChangeContent, isTrue);
      final one = await first;
      final two = await second;
      expect(one.path, isNot(two.path));
      final other = _Device('${temp.path}/other');
      expect(
        (await other.service.importPayload(from: one))
            .favorites
            .summary
            ?.inserted,
        1,
      );
      expect(
        (await other.service.importPayload(from: two))
            .favorites
            .summary
            ?.keptLocal,
        1,
      );
    },
  );

  test('empty stores still export both default playback settings', () async {
    final file = await device.service.exportArchive(to: temp);
    final archive = ZipDecoder().decodeBytes(
      await file.readAsBytes(),
      verify: true,
    );
    final files = {for (final f in archive) f.name: f.content};
    expect(files, hasLength(2));
    expect(jsonDecode(utf8.decode(files['import-export.json']!)), {
      'format_version': 1,
      'module_version': '1.0.0',
      'exported_at': _date,
      'sources': [],
      'playback_preferences_file': 'playback/preferences.json',
    });
    expect(jsonDecode(utf8.decode(files['playback/preferences.json']!)), {
      'long_press_playback_rate': 2,
      'double_tap_seek_seconds': 10,
      'max_concurrent_downloads': 3,
    });
    final result = await device.service.importPayload(from: file);
    expect(result.hasFailures, isFalse);
    expect(result.didChangeContent, isFalse);
    expect(result.favorites.isPresent, isFalse);
    expect(result.urlRewrite.isPresent, isFalse);
    expect(result.summaryMessage, '播放与下载设置：与本地一致，无需更新');
  });

  test('standalone playback values are applied together, once', () async {
    final payload = _json({
      'long_press_playback_rate': 1.5,
      'double_tap_seek_seconds': 90,
    });
    var changes = 0;
    device.playback.addListener(() => changes++);
    final result = await restore(payload);
    expect(result.payloadKind, ImportExportPayloadKind.playbackPreferencesFile);
    expect(result.hasFailures, isFalse);
    expect(result.didChangeContent, isTrue);
    expect(result.summaryMessage, '播放与下载设置：长按播放倍速 1.5 倍，双击快进时长 90 秒');
    expect((await restore(payload)).didChangeContent, isFalse);
    expect(
      device.playback.maxConcurrentDownloads,
      ConcurrentDownloadLimit.three,
    );

    final fullPayload = _json({
      'long_press_playback_rate': 2,
      'double_tap_seek_seconds': 30,
      'max_concurrent_downloads': 1,
    });
    final fullResult = await restore(fullPayload);
    expect(fullResult.hasFailures, isFalse);
    expect(fullResult.didChangeContent, isTrue);
    expect(
      fullResult.summaryMessage,
      '播放与下载设置：长按播放倍速 2 倍，双击快进时长 30 秒，同时下载视频数 1 个',
    );
    expect(device.playback.maxConcurrentDownloads, ConcurrentDownloadLimit.one);

    for (final (rate, seconds, limit) in [
      (4, 30, 3),
      (3, 17, 3),
      (3, 45.5, 3),
      (3, 30, 4),
    ]) {
      final invalid = await restore(
        _json({
          'long_press_playback_rate': rate,
          'double_tap_seek_seconds': seconds,
          'max_concurrent_downloads': limit,
        }),
      );
      expect(invalid.playbackPreferences.isFailure, isTrue);
      expect(invalid.hasFailures, isTrue);
      expect(invalid.didChangeContent, isFalse);
    }
    expect(changes, 2);
    expect(device.playback.longPressPlaybackRate, LongPressPlaybackRate.x2);
    expect(
      device.playback.doubleTapSeekDuration,
      DoubleTapSeekDuration.seconds30,
    );
    expect(device.playback.maxConcurrentDownloads, ConcurrentDownloadLimit.one);
  });

  test(
    'legacy and broken playback sections preserve both local options',
    () async {
      await device.playback.update(
        longPressPlaybackRate: LongPressPlaybackRate.x3,
        doubleTapSeekDuration: DoubleTapSeekDuration.seconds30,
      );
      const manifest = {
        'format_version': 1,
        'module_version': '1.0.0',
        'exported_at': _date,
        'sources': [],
      };
      final legacy = await restore(
        _zip({'import-export.json': _json(manifest)}),
      );
      expect(legacy.hasFailures, isFalse);
      expect(legacy.playbackPreferences.isPresent, isFalse);
      expect(legacy.didChangeContent, isFalse);
      expect(legacy.summaryMessage, '压缩包中没有可导入的内容');

      for (final (index, data) in [
        null,
        _json({'long_press_playback_rate': 2}),
        _json({'long_press_playback_rate': 2, 'double_tap_seek_seconds': '45'}),
      ].indexed) {
        final result = await restore(
          _zip({
            'import-export.json': _json({
              ...manifest,
              'favorites_file': 'favorites.json',
              'playback_preferences_file': 'playback/preferences.json',
            }),
            'favorites.json': _json([_favorite(index + 1)]),
            'playback/preferences.json': ?data,
          }),
        );
        expect(result.favorites.summary?.inserted, 1);
        expect(result.playbackPreferences.isFailure, isTrue);
        expect(result.hasFailures, isTrue);
        expect(result.summaryMessage, contains('播放与下载设置导入失败'));
      }
      expect(device.playback.longPressPlaybackRate, LongPressPlaybackRate.x3);
      expect(
        device.playback.doubleTapSeekDuration,
        DoubleTapSeekDuration.seconds30,
      );
    },
  );

  test('invalid manifests do not import any section', () async {
    for (final changes in [
      {'format_version': 2},
      {
        'sources': [{}],
      },
      {'exported_at': 'not a date'},
      {'playback_preferences_file': 1},
    ]) {
      final result = await restore(
        _zip({
          'import-export.json': _json({
            'format_version': 1,
            'module_version': '1.0.0',
            'exported_at': _date,
            'favorites_file': 'favorites.json',
            'sources': [],
            ...changes,
          }),
          'favorites.json': _json([_favorite(42)]),
        }),
      );
      expect(result.hasFailures, isTrue);
      expect(result.didChangeContent, isFalse);
      expect(await device.favorites.listFavorites(), isEmpty);
    }
  });

  test(
    'missing, unrelated and unreadable inputs leave the service usable',
    () async {
      await expectLater(
        device.service.importPayload(from: input),
        throwsA(
          isA<ImportExportError>().having(
            (e) => e.kind,
            'kind',
            ImportExportErrorKind.fileReadFailed,
          ),
        ),
      );
      await expectLater(
        restore(utf8.encode('notes')),
        throwsA(const ImportExportError.unsupportedPayload('payload.bin')),
      );
      await expectLater(
        restore([0x50, 0x4b, 0x03, 0x04]),
        throwsA(
          isA<ImportExportError>().having(
            (e) => e.kind,
            'kind',
            ImportExportErrorKind.unreadableArchive,
          ),
        ),
      );
      expect((await restore(_json([_favorite(1)]))).didChangeContent, isTrue);
    },
  );

  test(
    'rejects unsafe or ambiguous ZIP paths and excessive entry counts',
    () async {
      for (final path in [
        '../escape',
        r'folder\..\escape',
        '/root',
        'C:/absolute',
        './import-export.json',
      ]) {
        final bytes = _zip({'import-export.json': [], path: []});
        await expectLater(
          restore(bytes),
          throwsA(
            isA<ImportExportError>().having(
              (e) => e.kind,
              'kind',
              ImportExportErrorKind.unreadableArchive,
            ),
          ),
        );
      }
      final files = {for (var i = 0; i < 2049; i++) 'item-$i': <int>[]};
      await expectLater(
        restore(_zip(files)),
        throwsA(
          isA<ImportExportError>().having(
            (e) => e.detail,
            'limit',
            contains('2048'),
          ),
        ),
      );
    },
  );

  test('checks size budgets and CRC before merging any section', () async {
    final files = {
      'import-export.json': _json({
        'format_version': 1,
        'module_version': '1.0.0',
        'exported_at': _date,
        'favorites_file': 'favorites.json',
        'sources': [],
      }),
      'favorites.json': _json([_favorite(42)]),
      for (var i = 0; i < 5; i++) 'other-$i': [1],
    };
    // Change only directory metadata to exercise the limits without large allocations.
    for (final limit in [64, 256, 0]) {
      final bytes = _zip(files);
      final data = ByteData.sublistView(bytes);
      var offset = data.getUint32(bytes.length - 6, Endian.little);
      for (final name in files.keys) {
        if (name.startsWith('other-')) {
          if (limit == 0) {
            data.setUint32(offset + 16, 0, Endian.little);
          } else {
            data.setUint32(
              offset + 24,
              64 * 1024 * 1024 + (limit == 64 ? 1 : 0),
              Endian.little,
            );
          }
        }
        offset +=
            46 +
            data.getUint16(offset + 28, Endian.little) +
            data.getUint16(offset + 30, Endian.little) +
            data.getUint16(offset + 32, Endian.little);
      }
      await expectLater(
        restore(bytes),
        throwsA(
          isA<ImportExportError>()
              .having(
                (e) => e.kind,
                'kind',
                ImportExportErrorKind.unreadableArchive,
              )
              .having(
                (e) => e.detail,
                'detail',
                contains(limit == 0 ? 'CRC' : '$limit MiB'),
              ),
        ),
      );
      expect(await device.favorites.listFavorites(), isEmpty);
    }
  });

  test(
    'failed export of a missing package never publishes a partial file',
    () async {
      await device.sources.installOrUpdate(_source('alpha', 1));
      final root = await device.sources.resolveRootDirectory();
      final record = (await device.sources.listSources()).single;
      await File('${root.path}/Packages/${record.archiveFileName}').delete();
      final destination = Directory('${temp.path}/out');
      await expectLater(
        device.service.exportArchive(to: destination),
        throwsA(
          isA<ImportExportError>().having(
            (e) => e.kind,
            'kind',
            ImportExportErrorKind.exportFailed,
          ),
        ),
      );
      expect(await destination.list().toList(), isEmpty);
    },
  );
}
