// BgmFavorite
// Unit tests for FavoriteModels, FavoriteStoreError, FavoriteImportSummary,
// FavoriteStore, and FavoriteCoverImageLoader helpers.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bgm_downloader/modules/BgmFavorite/BgmFavorite.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;

void main() {
  late Directory tempDir;
  late File file;
  late DateTime currentTime;
  late FavoriteStore store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bgm_favorite_test_');
    file = File('${tempDir.path}${Platform.pathSeparator}favorites.json');
    currentTime = DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true);
    store = FavoriteStore(file: file, now: () => currentTime);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('FavoriteStore add / update', () {
    test('addFavorite persists entry', () async {
      final entry = await store.addOrUpdateFavorite(
        subjectID: 12,
        status: FavoriteStatus.wish,
      );

      expect(entry.subjectID, 12);
      expect(entry.status, FavoriteStatus.wish);
      expect(entry.createdAt, currentTime);
      expect(entry.updatedAt, currentTime);
      expect(file.existsSync(), isTrue);
    });

    test('updateFavorite preserves createdAt and replaces fields', () async {
      await store.addOrUpdateFavorite(
        subjectID: 12,
        status: FavoriteStatus.wish,
        rating: 8,
        comment: '期待',
      );
      currentTime = DateTime.fromMillisecondsSinceEpoch(
        2000 * 1000,
        isUtc: true,
      );
      final updated = await store.addOrUpdateFavorite(
        subjectID: 12,
        status: FavoriteStatus.collect,
        rating: 9,
        comment: '好看',
      );

      expect(updated.status, FavoriteStatus.collect);
      expect(updated.rating, 9);
      expect(updated.comment, '好看');
      expect(
        updated.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true),
      );
      expect(updated.updatedAt, currentTime);

      final favorites = await store.listFavorites();
      expect(favorites.length, 1);
    });

    test(
      'addOrUpdateFavorite with null rating/comment clears previous',
      () async {
        await store.addOrUpdateFavorite(
          subjectID: 12,
          status: FavoriteStatus.doing,
          rating: 7,
          comment: '不错',
        );
        final updated = await store.addOrUpdateFavorite(
          subjectID: 12,
          status: FavoriteStatus.doing,
        );

        expect(updated.rating, isNull);
        expect(updated.comment, isNull);
      },
    );
  });

  group('FavoriteStore query / delete', () {
    test('favorite returns entry or null', () async {
      await store.addOrUpdateFavorite(
        subjectID: 12,
        status: FavoriteStatus.doing,
      );

      expect((await store.favorite(12))?.status, FavoriteStatus.doing);
      expect(await store.favorite(99), isNull);
    });

    test('listFavorites is sorted by most recently updated', () async {
      await store.addOrUpdateFavorite(
        subjectID: 1,
        status: FavoriteStatus.wish,
      );
      currentTime = DateTime.fromMillisecondsSinceEpoch(
        2000 * 1000,
        isUtc: true,
      );
      await store.addOrUpdateFavorite(
        subjectID: 2,
        status: FavoriteStatus.doing,
      );
      currentTime = DateTime.fromMillisecondsSinceEpoch(
        3000 * 1000,
        isUtc: true,
      );
      await store.addOrUpdateFavorite(
        subjectID: 1,
        status: FavoriteStatus.collect,
      );

      final favorites = await store.listFavorites();
      expect(favorites.map((entry) => entry.subjectID).toList(), <int>[1, 2]);
    });

    test('listFavorites returns empty when file does not exist', () async {
      expect(await store.listFavorites(), isEmpty);
    });

    test('removeFavorite deletes entry and returns true', () async {
      await store.addOrUpdateFavorite(
        subjectID: 12,
        status: FavoriteStatus.doing,
      );
      await store.addOrUpdateFavorite(
        subjectID: 13,
        status: FavoriteStatus.wish,
      );

      expect(await store.removeFavorite(12), isTrue);
      expect(await store.favorite(12), isNull);
      final remaining = await store.listFavorites();
      expect(remaining.map((entry) => entry.subjectID).toList(), <int>[13]);
    });

    test('removeFavorite returns false when missing', () async {
      expect(await store.removeFavorite(99), isFalse);
    });

    test('separate FavoriteStore instances stay consistent', () async {
      final secondStore = FavoriteStore(file: file, now: () => currentTime);
      await store.addOrUpdateFavorite(
        subjectID: 7,
        status: FavoriteStatus.doing,
        rating: 8,
      );

      final entry = await secondStore.favorite(7);
      expect(entry?.status, FavoriteStatus.doing);
      expect(entry?.rating, 8);

      await secondStore.removeFavorite(7);
      expect(await store.listFavorites(), isEmpty);
    });
  });

  group('FavoriteStore validation & errors', () {
    test('invalid subjectID throws InvalidFavoriteSubjectIDError', () async {
      await expectLater(
        () => store.addOrUpdateFavorite(
          subjectID: 0,
          status: FavoriteStatus.wish,
        ),
        throwsA(const FavoriteStoreError.invalidSubjectID(0)),
      );
      await expectLater(
        () => store.favorite(-1),
        throwsA(const FavoriteStoreError.invalidSubjectID(-1)),
      );
      await expectLater(
        () => store.removeFavorite(0),
        throwsA(const FavoriteStoreError.invalidSubjectID(0)),
      );
    });

    test('rating must be between 1 and 10', () async {
      for (final invalid in <int>[-1, 0, 11]) {
        await expectLater(
          () => store.addOrUpdateFavorite(
            subjectID: 12,
            status: FavoriteStatus.wish,
            rating: invalid,
          ),
          throwsA(FavoriteStoreError.invalidRating(invalid)),
        );
      }

      await store.addOrUpdateFavorite(
        subjectID: 12,
        status: FavoriteStatus.wish,
        rating: 10,
      );
      expect((await store.favorite(12))?.rating, 10);
    });

    test('corrupted file throws CorruptedFavoritesFileError', () async {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('not json');

      await expectLater(
        () => store.listFavorites(),
        throwsA(FavoriteStoreError.corruptedFile(file)),
      );
    });

    test('error equality uses file path and provides Chinese messages', () {
      final a = FavoriteStoreError.corruptedFile(File(file.path));
      final b = FavoriteStoreError.corruptedFile(File(file.path));
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.message, '收藏数据已损坏（favorites.json）');
      expect(
        const FavoriteStoreError.invalidSubjectID(0).message,
        '无效的条目 ID：0',
      );
      expect(
        const FavoriteStoreError.invalidRating(11).message,
        '无效的评分：11（有效范围为 1 到 10）',
      );
      expect(
        FavoriteStoreError.loadFailed(file, 'perm').message,
        '读取收藏数据失败（favorites.json）：perm',
      );
      expect(
        FavoriteStoreError.saveFailed(file, 'disk').message,
        '保存收藏数据失败（favorites.json）：disk',
      );
    });
  });

  group('FavoriteStore importFavorites', () {
    test('inserts unknown, overwrites older, keeps equal or newer', () async {
      final t1 = DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true);
      final t2 = DateTime.fromMillisecondsSinceEpoch(2000 * 1000, isUtc: true);
      final t3 = DateTime.fromMillisecondsSinceEpoch(3000 * 1000, isUtc: true);

      currentTime = t2;
      await store.addOrUpdateFavorite(
        subjectID: 1,
        status: FavoriteStatus.doing,
        rating: 7,
      );
      await store.addOrUpdateFavorite(
        subjectID: 2,
        status: FavoriteStatus.wish,
        comment: 'local',
      );
      await store.addOrUpdateFavorite(
        subjectID: 3,
        status: FavoriteStatus.onHold,
      );

      final summary = await store.importFavorites(<FavoriteEntry>[
        // Subject 1: strictly newer -> overwrite.
        FavoriteEntry(
          subjectID: 1,
          status: FavoriteStatus.collect,
          rating: 9,
          createdAt: t1,
          updatedAt: t3,
        ),
        // Subject 2: equal updatedAt -> keep local.
        FavoriteEntry(
          subjectID: 2,
          status: FavoriteStatus.dropped,
          comment: 'imported',
          createdAt: t1,
          updatedAt: t2,
        ),
        // Subject 3: older updatedAt -> keep local.
        FavoriteEntry(
          subjectID: 3,
          status: FavoriteStatus.collect,
          createdAt: t1,
          updatedAt: t1,
        ),
        // Subject 4: unknown -> insert.
        FavoriteEntry(
          subjectID: 4,
          status: FavoriteStatus.wish,
          createdAt: t1,
          updatedAt: t2,
        ),
      ]);

      expect(
        summary,
        const FavoriteImportSummary(inserted: 1, overwritten: 1, keptLocal: 2),
      );
      expect(summary.isEmpty, isFalse);

      expect((await store.favorite(1))?.status, FavoriteStatus.collect);
      expect((await store.favorite(1))?.rating, 9);
      expect((await store.favorite(2))?.status, FavoriteStatus.wish);
      expect((await store.favorite(2))?.comment, 'local');
      expect((await store.favorite(3))?.status, FavoriteStatus.onHold);
      expect((await store.favorite(4))?.status, FavoriteStatus.wish);
    });

    test(
      'collapses duplicate subjectIDs in batch to newest updatedAt',
      () async {
        final t1 = DateTime.fromMillisecondsSinceEpoch(
          1000 * 1000,
          isUtc: true,
        );
        final t2 = DateTime.fromMillisecondsSinceEpoch(
          2000 * 1000,
          isUtc: true,
        );

        final summary = await store.importFavorites(<FavoriteEntry>[
          FavoriteEntry(
            subjectID: 10,
            status: FavoriteStatus.wish,
            createdAt: t1,
            updatedAt: t1,
          ),
          FavoriteEntry(
            subjectID: 10,
            status: FavoriteStatus.collect,
            rating: 10,
            createdAt: t1,
            updatedAt: t2,
          ),
          FavoriteEntry(
            subjectID: 10,
            status: FavoriteStatus.dropped,
            createdAt: t1,
            updatedAt: t2,
          ),
        ]);

        expect(
          summary,
          const FavoriteImportSummary(
            inserted: 1,
            overwritten: 0,
            keptLocal: 0,
          ),
        );
        final entry = await store.favorite(10);
        expect(entry?.status, FavoriteStatus.collect);
        expect(entry?.rating, 10);
      },
    );

    test('validates entire batch before touching disk', () async {
      final now = DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true);
      await expectLater(
        () => store.importFavorites(<FavoriteEntry>[
          FavoriteEntry(
            subjectID: 1,
            status: FavoriteStatus.wish,
            createdAt: now,
            updatedAt: now,
          ),
          FavoriteEntry(
            subjectID: 2,
            status: FavoriteStatus.doing,
            rating: 11,
            createdAt: now,
            updatedAt: now,
          ),
        ]),
        throwsA(const FavoriteStoreError.invalidRating(11)),
      );
      expect(file.existsSync(), isFalse);

      await expectLater(
        () => store.importFavorites(<FavoriteEntry>[
          FavoriteEntry(
            subjectID: 0,
            status: FavoriteStatus.wish,
            createdAt: now,
            updatedAt: now,
          ),
        ]),
        throwsA(const FavoriteStoreError.invalidSubjectID(0)),
      );
      expect(file.existsSync(), isFalse);
    });

    test('does not rewrite file when nothing changes', () async {
      final t1 = DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true);
      final emptySummary = await store.importFavorites(const <FavoriteEntry>[]);
      expect(emptySummary.isEmpty, isTrue);
      expect(file.existsSync(), isFalse);

      currentTime = t1;
      await store.addOrUpdateFavorite(
        subjectID: 5,
        status: FavoriteStatus.doing,
      );
      file.writeAsStringSync(file.readAsStringSync());
      final before = file.statSync();

      final summary = await store.importFavorites(<FavoriteEntry>[
        FavoriteEntry(
          subjectID: 5,
          status: FavoriteStatus.collect,
          createdAt: t1,
          updatedAt: t1,
        ),
      ]);

      expect(
        summary,
        const FavoriteImportSummary(inserted: 0, overwritten: 0, keptLocal: 1),
      );
      final after = file.statSync();
      expect(after.modified, before.modified);
      expect(after.size, before.size);
    });
  });

  group('FavoriteModels', () {
    test('status displayNames, rawValues, icons, and accentColors', () {
      expect(FavoriteStatus.wish.displayName, '想看');
      expect(FavoriteStatus.doing.displayName, '在看');
      expect(FavoriteStatus.collect.displayName, '看过');
      expect(FavoriteStatus.onHold.displayName, '搁置');
      expect(FavoriteStatus.dropped.displayName, '抛弃');

      expect(FavoriteStatus.onHold.rawValue, 'on_hold');
      expect(FavoriteStatus.values.length, 5);
      expect(FavoriteStatus.fromRawValue('on_hold'), FavoriteStatus.onHold);
      expect(FavoriteStatus.tryFromRawValue('unknown'), isNull);
      expect(
        () => FavoriteStatus.fromRawValue('unknown'),
        throwsA(isA<FormatException>()),
      );

      expect(FavoriteStatus.wish.icon, CupertinoIcons.bookmark_fill);
      expect(FavoriteStatus.doing.icon, CupertinoIcons.play_circle_fill);
      expect(FavoriteStatus.collect.icon, CupertinoIcons.checkmark_circle_fill);
      expect(FavoriteStatus.onHold.icon, CupertinoIcons.pause_circle_fill);
      expect(FavoriteStatus.dropped.icon, CupertinoIcons.xmark_circle_fill);

      expect(FavoriteStatus.wish.accentColor, CupertinoColors.systemPink);
      expect(FavoriteStatus.doing.accentColor, CupertinoColors.systemBlue);
      expect(FavoriteStatus.collect.accentColor, CupertinoColors.systemGreen);
      expect(FavoriteStatus.onHold.accentColor, CupertinoColors.systemOrange);
      expect(FavoriteStatus.dropped.accentColor, CupertinoColors.systemGrey);
    });

    test('FavoriteEntry JSON round-trip uses sorted keys and whole-second ISO-8601', () {
      final entry = FavoriteEntry(
        subjectID: 12,
        status: FavoriteStatus.onHold,
        rating: 6,
        comment: '稍后',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          1000 * 1000 + 500,
          isUtc: true,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          2000 * 1000,
          isUtc: true,
        ),
      );

      final encodedMap = entry.toJson();
      expect(encodedMap.keys.toList(), <String>[
        'comment',
        'created_at',
        'rating',
        'status',
        'subject_id',
        'updated_at',
      ]);
      expect(encodedMap['created_at'], '1970-01-01T00:16:40Z');
      expect(encodedMap['updated_at'], '1970-01-01T00:33:20Z');
      expect(encodedMap['created_at'], isNot(contains('.')));

      final roundTripped = FavoriteEntry.fromJson(
        jsonDecode(jsonEncode(encodedMap)) as Map<String, dynamic>,
      );
      expect(roundTripped.subjectID, 12);
      expect(roundTripped.id, 12);
      expect(roundTripped.status, FavoriteStatus.onHold);
      expect(roundTripped.rating, 6);
      expect(roundTripped.comment, '稍后');
      expect(
        roundTripped.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true),
      );
      expect(roundTripped.updatedAt, entry.updatedAt);

      final minimal = FavoriteEntry(
        subjectID: 13,
        status: FavoriteStatus.wish,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          1000 * 1000,
          isUtc: true,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          1000 * 1000,
          isUtc: true,
        ),
      );
      final minimalJson = minimal.toJson();
      expect(minimalJson.containsKey('rating'), isFalse);
      expect(minimalJson.containsKey('comment'), isFalse);
      expect(FavoriteEntry.fromJson(minimalJson), minimal);
    });

    test('FavoriteFilter filters entries and preserves order', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1000 * 1000, isUtc: true);
      final entries = <FavoriteEntry>[
        FavoriteEntry(
          subjectID: 1,
          status: FavoriteStatus.doing,
          createdAt: now,
          updatedAt: now,
        ),
        FavoriteEntry(
          subjectID: 2,
          status: FavoriteStatus.wish,
          createdAt: now,
          updatedAt: now,
        ),
        FavoriteEntry(
          subjectID: 3,
          status: FavoriteStatus.doing,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      expect(const FavoriteFilter.all().displayName, '全部');
      expect(FavoriteFilter.allFilters.length, 6);
      expect(
        const FavoriteFilter.all()
            .filter(entries)
            .map((entry) => entry.subjectID)
            .toList(),
        <int>[1, 2, 3],
      );
      expect(
        const FavoriteFilter.status(FavoriteStatus.doing)
            .filter(entries)
            .map((entry) => entry.subjectID)
            .toList(),
        <int>[1, 3],
      );
      expect(
        const FavoriteFilter.status(FavoriteStatus.dropped).filter(entries),
        isEmpty,
      );
      expect(
        const FavoriteFilter.status(FavoriteStatus.doing),
        const FavoriteFilter.status(FavoriteStatus.doing),
      );
    });

    test('FavoriteSubjectMetadata supports value equality', () {
      final a = FavoriteSubjectMetadata(
        title: 'Chobits',
        coverURL: Uri.parse('https://example.com/a.jpg'),
        airDate: '2002-04-02',
        ratingScore: 7.5,
        ratingTotal: 5608,
      );
      final b = FavoriteSubjectMetadata(
        title: 'Chobits',
        coverURL: Uri.parse('https://example.com/a.jpg'),
        airDate: '2002-04-02',
        ratingScore: 7.5,
        ratingTotal: 5608,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('FavoriteCoverImageLoader', () {
    test('computeMaxPixelSize respects scale, floor, and zero size', () {
      expect(
        FavoriteCoverImageLoader.computeMaxPixelSize(const ui.Size(72, 101), 3),
        303,
      );
      expect(
        FavoriteCoverImageLoader.computeMaxPixelSize(const ui.Size(10, 10), 1),
        64,
      );
      expect(
        FavoriteCoverImageLoader.computeMaxPixelSize(ui.Size.zero, 2),
        FavoriteCoverImageLoader.defaultMaxPixelSize,
      );
      expect(
        FavoriteCoverImageLoader.computeMaxPixelSize(const ui.Size(100, 50), 0),
        200,
      );
    });
  });

  group('FavoriteStatusFilterBar', () {
    testWidgets('renders counts and invokes onSelectFilter', (tester) async {
      FavoriteFilter? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: FavoriteStatusFilterBar(
            selectedFilter: const FavoriteFilter.all(),
            counts: <FavoriteFilter, int>{
              const FavoriteFilter.all(): 3,
              const FavoriteFilter.status(FavoriteStatus.doing): 2,
              const FavoriteFilter.status(FavoriteStatus.wish): 1,
            },
            onSelectFilter: (filter) => selected = filter,
          ),
        ),
      );

      expect(find.text('全部 3'), findsOneWidget);
      expect(find.text('在看 2'), findsOneWidget);
      expect(find.text('想看 1'), findsOneWidget);
      expect(find.text('看过'), findsOneWidget);

      await tester.tap(find.text('在看 2'));
      await tester.pump();

      expect(selected, const FavoriteFilter.status(FavoriteStatus.doing));
    });
  });

  group('FavoriteSubjectTile', () {
    testWidgets('renders fallback title when metadata is missing or loading', (
      tester,
    ) async {
      final entry = FavoriteEntry(
        subjectID: 42,
        status: FavoriteStatus.doing,
        createdAt: DateTime.utc(2026, 12, 22),
        updatedAt: DateTime.utc(2026, 12, 22),
      );
      final loader = FavoriteCoverImageLoader(enableDiskCache: false);

      await tester.pumpWidget(
        MaterialApp(
          home: FavoriteSubjectTile(
            entry: entry,
            isLoadingMetadata: true,
            imageLoader: loader,
          ),
        ),
      );

      expect(find.text('加载中 (#42)'), findsOneWidget);
      expect(find.text('在看'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: FavoriteSubjectTile(
            entry: entry,
            isLoadingMetadata: false,
            imageLoader: loader,
          ),
        ),
      );

      expect(find.text('条目 #42'), findsOneWidget);
    });

    testWidgets('renders metadata title, rating, comment, and update date', (
      tester,
    ) async {
      final updatedAt = DateTime.utc(2026, 12, 22, 12);
      final entry = FavoriteEntry(
        subjectID: 12,
        status: FavoriteStatus.collect,
        rating: 9,
        comment: '非常好看',
        createdAt: updatedAt,
        updatedAt: updatedAt,
      );
      const metadata = FavoriteSubjectMetadata(title: '人形电脑天使心');
      final loader = FavoriteCoverImageLoader(enableDiskCache: false);

      await tester.pumpWidget(
        MaterialApp(
          home: FavoriteSubjectTile(
            entry: entry,
            metadata: metadata,
            imageLoader: loader,
          ),
        ),
      );

      final local = updatedAt.toLocal();
      final expectedDate =
          '更新于 ${local.year.toString().padLeft(4, '0')}-'
          '${local.month.toString().padLeft(2, '0')}-'
          '${local.day.toString().padLeft(2, '0')}';

      expect(find.text('人形电脑天使心'), findsOneWidget);
      expect(find.text('看过'), findsOneWidget);
      expect(find.text('★ 9/10'), findsOneWidget);
      expect(find.text('非常好看'), findsOneWidget);
      expect(find.text(expectedDate), findsOneWidget);
    });
  });

  group('FavoritesPage', () {
    testWidgets('shows empty state when store has no favorites', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FavoritesPage(
            store: store,
            imageLoader: FavoriteCoverImageLoader(enableDiskCache: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('暂无收藏番剧'), findsOneWidget);
      expect(find.text('在番剧详情页点击收藏按钮即可添加到这里'), findsOneWidget);
    });

    testWidgets(
      'lists favorites, filters by status, and reloads via controller',
      (tester) async {
        await store.addOrUpdateFavorite(
          subjectID: 1,
          status: FavoriteStatus.doing,
          rating: 8,
        );
        currentTime = DateTime.fromMillisecondsSinceEpoch(
          2000 * 1000,
          isUtc: true,
        );
        await store.addOrUpdateFavorite(
          subjectID: 2,
          status: FavoriteStatus.wish,
        );

        final controller = FavoritesPageController();
        addTearDown(controller.dispose);
        controller.updateCachedMetadata(
          const FavoriteSubjectMetadata(title: '番剧甲'),
          1,
        );
        controller.updateCachedMetadata(
          const FavoriteSubjectMetadata(title: '番剧乙'),
          2,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: FavoritesPage(
              store: store,
              controller: controller,
              imageLoader: FavoriteCoverImageLoader(enableDiskCache: false),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('番剧甲'), findsOneWidget);
        expect(find.text('番剧乙'), findsOneWidget);

        await tester.tap(find.text('在看 1'));
        await tester.pumpAndSettle();

        expect(find.text('番剧甲'), findsOneWidget);
        expect(find.text('番剧乙'), findsNothing);

        await tester.tap(find.text('看过'));
        await tester.pumpAndSettle();

        expect(find.text('暂无「看过」的番剧'), findsOneWidget);

        await store.addOrUpdateFavorite(
          subjectID: 3,
          status: FavoriteStatus.collect,
        );
        controller.updateCachedMetadata(
          const FavoriteSubjectMetadata(title: '番剧丙'),
          3,
        );
        controller.reloadFavorites();
        await tester.pumpAndSettle();

        expect(find.text('番剧丙'), findsOneWidget);
      },
    );
  });

  group('FavoriteEditorSheet', () {
    testWidgets('adds new favorite with status, rating, and comment', (
      tester,
    ) async {
      FavoriteEntry? savedEntry;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => FavoriteEditorSheet(
              subjectID: 25,
              subjectTitle: '新番测试',
              store: store,
              onDidSave: (entry) => savedEntry = entry,
            ),
          ),
        ),
      );

      expect(find.text('收藏番剧'), findsOneWidget);
      expect(find.text('新番测试'), findsOneWidget);
      expect(find.text('取消收藏'), findsNothing);

      await tester.tap(find.text('在看'));
      await tester.pump();
      await tester.tap(find.text('8'));
      await tester.pump();
      await tester.enterText(find.byType(CupertinoTextField), '值得追');
      await tester.pump();

      expect(find.text('★ 8 / 10'), findsOneWidget);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(savedEntry, isNotNull);
      expect(savedEntry?.subjectID, 25);
      expect(savedEntry?.status, FavoriteStatus.doing);
      expect(savedEntry?.rating, 8);
      expect(savedEntry?.comment, '值得追');

      final stored = await store.favorite(25);
      expect(stored?.status, FavoriteStatus.doing);
      expect(stored?.rating, 8);
      expect(stored?.comment, '值得追');
    });

    testWidgets('edits existing entry and removes favorite', (tester) async {
      final existing = await store.addOrUpdateFavorite(
        subjectID: 30,
        status: FavoriteStatus.onHold,
        rating: 7,
        comment: '先放一放',
      );
      var didRemove = false;

      await tester.pumpWidget(
        MaterialApp(
          home: FavoriteEditorSheet(
            subjectID: 30,
            subjectTitle: '已收藏番剧',
            existingEntry: existing,
            store: store,
            onDidRemove: () => didRemove = true,
          ),
        ),
      );

      expect(find.text('编辑收藏'), findsOneWidget);
      expect(find.text('★ 7 / 10'), findsOneWidget);
      expect(find.text('先放一放'), findsOneWidget);
      expect(find.text('取消收藏'), findsOneWidget);

      await tester.tap(find.text('取消收藏'));
      await tester.pumpAndSettle();

      expect(didRemove, isTrue);
      expect(await store.favorite(30), isNull);
    });
  });
}
