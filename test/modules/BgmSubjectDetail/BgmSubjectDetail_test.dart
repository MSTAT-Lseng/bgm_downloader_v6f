// BgmSubjectDetail
// Unit tests for SubjectModels, SubjectEpisodeModels, and SubjectDetailClient.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmSubjectDetail/BgmSubjectDetail.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// Representative subject response with flexible infobox values and tags.
const String _subjectJSON = '''
{
  "id": 12,
  "type": 2,
  "name": "ちょびっツ",
  "name_cn": "人形电脑天使心",
  "summary": "简介",
  "series": false,
  "nsfw": false,
  "locked": false,
  "date": "2002-04-02",
  "platform": "TV",
  "images": {
    "large": "http://lain.bgm.tv/pic/cover/l/1.jpg",
    "common": "http://lain.bgm.tv/pic/cover/c/1.jpg",
    "medium": "http://lain.bgm.tv/pic/cover/m/1.jpg",
    "small": "http://lain.bgm.tv/pic/cover/s/1.jpg",
    "grid": "http://lain.bgm.tv/pic/cover/g/1.jpg"
  },
  "infobox": [
    { "key": "话数", "value": "27" },
    { "key": "别名", "value": [{ "v": "Chobits" }] },
    { "key": "其他别名", "value": [{ "k": "英文名", "v": "Chobits" }] },
    { "key": "混合", "value": [{ "k": "英文名", "v": "A" }, { "v": "B" }] }
  ],
  "volumes": 0,
  "eps": 27,
  "total_episodes": 27,
  "rating": {
    "rank": 953,
    "total": 5608,
    "count": { "10": 265, "9": 544, "1": 6 },
    "score": 7.5
  },
  "collection": {
    "wish": 4426, "collect": 9140, "doing": 986,
    "on_hold": 1089, "dropped": 290
  },
  "meta_tags": ["科幻", "TV", "恋爱"],
  "tags": [
    { "name": "CLAMP", "count": 1354, "total_count": 18168 }
  ]
}
''';

const String _episodesJSON = '''
{
  "total": 27,
  "limit": 100,
  "offset": 0,
  "data": [
    {
      "id": 8,
      "type": 0,
      "name": "蒼と白の境界線",
      "name_cn": "苍与白的边界线",
      "sort": 6,
      "ep": 6,
      "airdate": "2002-05-14",
      "comment": 12,
      "duration": "24:00",
      "desc": "简介",
      "disc": 0,
      "subject_id": 15,
      "duration_seconds": 1440
    },
    {
      "id": 9,
      "type": 1,
      "name": "Special",
      "name_cn": "",
      "sort": 1,
      "airdate": "",
      "comment": 0,
      "duration": "",
      "desc": "",
      "disc": 0
    }
  ]
}
''';

const String _charactersJSON = '''
[
  {
    "id": 1,
    "name": "小叽",
    "summary": "第一行\r\n第二行",
    "type": 1,
    "relation": "主角",
    "images": {
      "large": "http://lain.bgm.tv/pic/crt/l/1.jpg",
      "medium": "http://lain.bgm.tv/pic/crt/m/1.jpg",
      "small": "http://lain.bgm.tv/pic/crt/s/1.jpg",
      "grid": "http://lain.bgm.tv/pic/crt/g/1.jpg"
    },
    "actors": [
      {
        "id": 10,
        "name": "田中理惠",
        "type": 1,
        "career": ["seiyu"],
        "images": null,
        "short_summary": "声优简介",
        "locked": false
      }
    ]
  },
  {
    "id": 2,
    "name": "组织",
    "summary": "",
    "type": 4,
    "relation": "配角",
    "images": null
  }
]
''';

void main() {
  test('decodes SubjectDetail, round-trips toJson, and handles infobox', () {
    final subject = SubjectDetail.fromJson(
      jsonDecode(_subjectJSON) as Map<String, dynamic>,
    );

    expect(subject.id, 12);
    expect(subject.type, 2);
    expect(subject.subjectType, SubjectType.anime);
    expect(subject.displayTitle, '人形电脑天使心');
    expect(subject.date, '2002-04-02');
    expect(subject.platform, 'TV');
    expect(subject.images.large, 'http://lain.bgm.tv/pic/cover/l/1.jpg');
    expect(
      subject.preferredCoverURL.toString(),
      'https://lain.bgm.tv/pic/cover/l/1.jpg',
    );
    expect(subject.eps, 27);
    expect(subject.totalEpisodes, 27);
    expect(subject.rating.score, 7.5);
    expect(subject.rating.rank, 953);
    expect(subject.rating.count['10'], 265);
    expect(subject.collection.onHold, 1089);
    expect(subject.metaTags, <String>['科幻', 'TV', '恋爱']);
    expect(subject.tags.first.totalCount, 18168);

    expect(subject.infoboxByKey['话数'], const SubjectInfoboxValue.string('27'));
    expect(
      subject.infoboxByKey['别名'],
      const SubjectInfoboxValue.values(<SubjectInfoboxValueItem>[
        SubjectInfoboxValueItem(value: 'Chobits'),
      ]),
    );
    expect(
      subject.infoboxByKey['其他别名'],
      const SubjectInfoboxValue.keyValues(<SubjectInfoboxKeyValue>[
        SubjectInfoboxKeyValue(key: '英文名', value: 'Chobits'),
      ]),
    );
    expect(
      subject.infoboxByKey['混合'],
      const SubjectInfoboxValue.values(<SubjectInfoboxValueItem>[
        SubjectInfoboxValueItem(value: 'A'),
        SubjectInfoboxValueItem(value: 'B'),
      ]),
    );

    final roundTripped = SubjectDetail.fromJson(subject.toJson());
    expect(roundTripped, equals(subject));
    expect(roundTripped.hashCode, equals(subject.hashCode));
  });

  test('client sends GET with User-Agent, token, and URL rewriter', () async {
    addTearDown(() => URLRewriteCenter.install(null));
    URLRewriteCenter.install(
      _OriginRewriter(Uri.parse('https://proxy.example.com')),
    );

    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((options) {
      expect(
        options.uri.toString(),
        'https://proxy.example.com/v0/subjects/12',
      );
      expect(options.method, 'GET');
      expect(options.headers['User-Agent'], 'test-agent/1.0');
      expect(options.headers['Accept'], 'application/json');
      expect(options.headers['Authorization'], 'Bearer test-token');
      return _jsonResponse(_subjectJSON, 200);
    });

    final subject = await SubjectDetailClient(
      userAgent: 'test-agent/1.0',
      accessToken: 'test-token',
      dio: dio,
    ).fetchSubject(12);
    expect(subject.id, 12);
  });

  test('client omits Authorization header without token', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((options) {
      expect(options.headers.containsKey('Authorization'), isFalse);
      return _jsonResponse(_subjectJSON, 200);
    });

    await SubjectDetailClient(
      userAgent: 'test-agent/1.0',
      dio: dio,
    ).fetchSubject(12);
  });

  test('client parses structured 404 and 400 API error bodies', () async {
    const error404 = '''
    { "title": "Not Found", "description": "Subject not found",
      "details": { "error": "subject_not_found", "path": "/v0/subjects/999999" } }
    ''';
    final dio404 = Dio();
    dio404.httpClientAdapter = _MockHttpClientAdapter(
      (_) => _jsonResponse(error404, 404),
    );

    await expectLater(
      SubjectDetailClient(dio: dio404).fetchSubject(999999),
      throwsA(
        const SubjectDetailClientError.apiError(
          statusCode: 404,
          error: SubjectDetailAPIError(
            title: 'Not Found',
            description: 'Subject not found',
            details: SubjectDetailAPIErrorDetails.object(
              error: 'subject_not_found',
              path: '/v0/subjects/999999',
            ),
          ),
        ),
      ),
    );

    const error400 = '''
    { "title": "Bad Request", "description": "Invalid query",
      "details": "offset must be >= 0" }
    ''';
    final dio400 = Dio();
    dio400.httpClientAdapter = _MockHttpClientAdapter(
      (_) => _jsonResponse(error400, 400),
    );

    await expectLater(
      SubjectDetailClient(dio: dio400).fetchSubject(12),
      throwsA(
        const SubjectDetailClientError.apiError(
          statusCode: 400,
          error: SubjectDetailAPIError(
            title: 'Bad Request',
            description: 'Invalid query',
            details: SubjectDetailAPIErrorDetails.message(
              'offset must be >= 0',
            ),
          ),
        ),
      ),
    );
  });

  test('client rejects invalid subject ID without hitting network', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((_) {
      fail('HTTP adapter should not be called');
    });

    await expectLater(
      SubjectDetailClient(dio: dio).fetchSubject(0),
      throwsA(const SubjectDetailClientError.invalidSubjectID(0)),
    );
  });

  test('decodes SubjectEpisodePage and tolerates missing fields', () {
    final page = SubjectEpisodePage.fromJson(
      jsonDecode(_episodesJSON) as Map<String, dynamic>,
    );

    expect(page.total, 27);
    expect(page.limit, 100);
    expect(page.offset, 0);
    expect(page.data.length, 2);

    final first = page.data[0];
    expect(first.id, 8);
    expect(first.episodeType, SubjectEpisodeType.mainStory);
    expect(first.nameCn, '苍与白的边界线');
    expect(first.ep, 6);
    expect(first.airdate, '2002-05-14');
    expect(first.comment, 12);
    expect(first.duration, '24:00');
    expect(first.desc, '简介');
    expect(first.disc, 0);
    expect(first.subjectID, 15);
    expect(first.durationSeconds, 1440);

    final second = page.data[1];
    expect(second.episodeType, SubjectEpisodeType.special);
    expect(second.ep, isNull);
    expect(second.durationSeconds, isNull);
    expect(second.subjectID, isNull);

    final roundTripped = SubjectEpisodePage.fromJson(page.toJson());
    expect(roundTripped, equals(page));

    const sparse =
        '{"data":[{"id":1,"type":0,"name":"n","name_cn":"","sort":1,'
        '"airdate":"","comment":0,"duration":"","desc":"","disc":0}]}';
    final sparsePage = SubjectEpisodePage.fromJson(
      jsonDecode(sparse) as Map<String, dynamic>,
    );
    expect(sparsePage.total, 0);
    expect(sparsePage.limit, 0);
    expect(sparsePage.offset, 0);
    expect(sparsePage.data.length, 1);
  });

  test('episode display helpers format labels, titles, duration, desc', () {
    const mainEpisode = SubjectEpisode(
      id: 1,
      type: 0,
      name: '蒼と白の境界線',
      nameCn: '苍与白的边界线',
      sort: 6,
      ep: 6,
      airdate: '2002-05-14',
      comment: 12,
      duration: '24:00',
      desc: '第一行\r\n第二行',
      disc: 0,
      durationSeconds: 1440,
      subjectID: 15,
    );
    expect(mainEpisode.displayNumber, '6');
    expect(mainEpisode.episodeLabel, '第 6 话');
    expect(mainEpisode.displayTitle, '苍与白的边界线');
    expect(mainEpisode.distinctOriginalTitle, '蒼と白の境界線');
    expect(mainEpisode.formattedDuration, '24:00');
    expect(mainEpisode.normalizedDescription, '第一行\n第二行');

    const fractionalSpecial = SubjectEpisode(
      id: 2,
      type: 1,
      name: 'Special',
      nameCn: '  ',
      sort: 12.5,
      airdate: '',
      comment: 0,
      duration: '',
      desc: '',
      disc: 0,
      durationSeconds: 3665,
    );
    expect(fractionalSpecial.displayNumber, '12.5');
    expect(fractionalSpecial.episodeLabel, 'SP 12.5');
    expect(fractionalSpecial.displayTitle, 'Special');
    expect(fractionalSpecial.distinctOriginalTitle, isNull);
    expect(fractionalSpecial.formattedDuration, '1:01:05');
    expect(fractionalSpecial.normalizedDescription, '');
  });

  test('computes episode airStatus relative to reference date', () {
    final referenceDate = DateTime(2026, 12, 14, 17);

    SubjectEpisode makeEpisode(String airdate) => SubjectEpisode(
      id: 1,
      type: 0,
      name: '',
      nameCn: '',
      sort: 1,
      ep: 1,
      airdate: airdate,
      comment: 0,
      duration: '',
      desc: '',
      disc: 0,
    );

    expect(
      makeEpisode('2026-12-13').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.aired,
    );
    expect(
      makeEpisode('2026-12-14').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.airingToday,
    );
    expect(
      makeEpisode('2026-12-15').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.upcoming,
    );
    expect(
      makeEpisode('2026-11').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.aired,
    );
    expect(
      makeEpisode('2026-12').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.upcoming,
    );
    expect(
      makeEpisode('2025').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.aired,
    );
    expect(
      makeEpisode('2026').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.upcoming,
    );
    expect(
      makeEpisode('').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.upcoming,
    );
    expect(
      makeEpisode('2026-02-31').airStatus(relativeTo: referenceDate),
      SubjectEpisodeAirStatus.upcoming,
    );
  });

  test('client fetches episodes with query parameters', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((options) {
      expect(options.uri.path, '/v0/episodes');
      expect(options.uri.queryParameters, <String, String>{
        'subject_id': '12',
        'limit': '50',
        'offset': '10',
        'type': '0',
      });
      expect(options.method, 'GET');
      expect(options.headers['User-Agent'], 'test-agent/1.0');
      expect(options.headers['Authorization'], 'Bearer test-token');
      return _jsonResponse(_episodesJSON, 200);
    });

    final page = await SubjectDetailClient(
      userAgent: 'test-agent/1.0',
      accessToken: 'test-token',
      dio: dio,
    ).fetchEpisodes(12, type: 0, limit: 50, offset: 10);
    expect(page.total, 27);
    expect(page.data.first.id, 8);
  });

  test('client omits optional episode type parameter by default', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((options) {
      expect(options.uri.queryParameters, <String, String>{
        'subject_id': '12',
        'limit': '100',
        'offset': '0',
      });
      expect(options.uri.queryParameters.containsKey('type'), isFalse);
      return _jsonResponse(_episodesJSON, 200);
    });

    await SubjectDetailClient(
      userAgent: 'test-agent/1.0',
      dio: dio,
    ).fetchEpisodes(12);
  });

  test('client rejects invalid episode parameters locally', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((_) {
      fail('HTTP adapter should not be called');
    });
    final client = SubjectDetailClient(dio: dio);

    await expectLater(
      client.fetchEpisodes(0),
      throwsA(const SubjectDetailClientError.invalidSubjectID(0)),
    );
    await expectLater(
      client.fetchEpisodes(12, limit: 0),
      throwsA(const SubjectDetailClientError.invalidLimit(0)),
    );
    await expectLater(
      client.fetchEpisodes(12, limit: 201),
      throwsA(const SubjectDetailClientError.invalidLimit(201)),
    );
    await expectLater(
      client.fetchEpisodes(12, offset: -1),
      throwsA(const SubjectDetailClientError.invalidOffset(-1)),
    );
  });

  test(
    'client fetches characters, tolerates missing actors, and checks errors',
    () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockHttpClientAdapter((options) {
        expect(options.uri.path, '/v0/subjects/12/characters');
        expect(options.method, 'GET');
        expect(options.headers['User-Agent'], 'test-agent/1.0');
        expect(options.headers['Accept'], 'application/json');
        expect(options.headers['Authorization'], 'Bearer test-token');
        return _jsonResponse(_charactersJSON, 200);
      });

      final characters = await SubjectDetailClient(
        userAgent: 'test-agent/1.0',
        accessToken: 'test-token',
        dio: dio,
      ).fetchCharacters(12);

      expect(characters.map((c) => c.id), <int>[1, 2]);
      final first = characters.first;
      expect(first.displayName, '小叽');
      expect(first.trimmedRelation, '主角');
      expect(first.primaryActorName, '田中理惠');
      expect(first.subtitleText, '主角 · 田中理惠');
      expect(first.normalizedSummary, '第一行\n第二行');
      expect(first.characterTypeDisplayName, '角色');
      expect(
        first.images?.preferredAvatarURL.toString(),
        'https://lain.bgm.tv/pic/crt/m/1.jpg',
      );
      expect(
        first.images?.preferredDetailImageURL.toString(),
        'https://lain.bgm.tv/pic/crt/l/1.jpg',
      );
      expect(first.actors.first.career, <String>['seiyu']);
      expect(first.actors.first.shortSummary, '声优简介');
      expect(first.actors.first.images, isNull);

      final second = characters.last;
      expect(second.type, 4);
      expect(second.characterTypeDisplayName, '组织');
      expect(second.images, isNull);
      expect(second.actors, isEmpty);

      final roundTripped = SubjectCharacter.fromJson(first.toJson());
      expect(roundTripped, equals(first));
      expect(roundTripped.hashCode, equals(first.hashCode));

      final emptyDio = Dio();
      emptyDio.httpClientAdapter = _MockHttpClientAdapter((options) {
        expect(options.headers.containsKey('Authorization'), isFalse);
        return _jsonResponse('[]', 200);
      });
      expect(
        await SubjectDetailClient(dio: emptyDio).fetchCharacters(12),
        isEmpty,
      );

      final invalidDio = Dio();
      invalidDio.httpClientAdapter = _MockHttpClientAdapter((_) {
        fail('HTTP adapter should not be called');
      });
      await expectLater(
        SubjectDetailClient(dio: invalidDio).fetchCharacters(0),
        throwsA(const SubjectDetailClientError.invalidSubjectID(0)),
      );

      final error404Dio = Dio();
      error404Dio.httpClientAdapter = _MockHttpClientAdapter(
        (_) => _jsonResponse(
          '{"title":"Not Found","description":"Subject not found"}',
          404,
        ),
      );
      await expectLater(
        SubjectDetailClient(dio: error404Dio).fetchCharacters(12),
        throwsA(
          const SubjectDetailClientError.apiError(
            statusCode: 404,
            error: SubjectDetailAPIError(
              title: 'Not Found',
              description: 'Subject not found',
            ),
          ),
        ),
      );
    },
  );

  test('character display helpers handle empty and partial fields', () {
    const actor = SubjectCharacterActor(
      id: 1,
      name: '  花泽香菜 ',
      type: 1,
      career: <String>['seiyu'],
      shortSummary: '',
      locked: false,
    );
    const roleOnly = SubjectCharacter(
      id: 11,
      name: '',
      summary: '',
      type: 2,
      relation: '配角',
    );
    expect(roleOnly.displayName, '未知角色');
    expect(roleOnly.subtitleText, '配角');
    expect(roleOnly.characterTypeDisplayName, '机体');

    const actorOnly = SubjectCharacter(
      id: 12,
      name: 'C',
      summary: '',
      type: 3,
      relation: '  ',
      actors: <SubjectCharacterActor>[actor],
    );
    expect(actorOnly.subtitleText, '花泽香菜');
    expect(actorOnly.characterTypeDisplayName, '舰船');

    const emptySubtitle = SubjectCharacter(
      id: 13,
      name: 'D',
      summary: '',
      type: 4,
      relation: '',
    );
    expect(emptySubtitle.subtitleText, '');
    expect(emptySubtitle.characterTypeDisplayName, '组织');
  });

  test(
    'color analyzer locks dark covers and builds accessible dual palettes',
    () {
      final white = SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0);

      final darkBytes = _makeSolidRGBA(32, 24, 56, width: 16, height: 16);
      final darkPalette = SubjectCoverColorAnalyzer.analyze(
        rgbaBytes: darkBytes,
        width: 16,
        height: 16,
      )!;
      expect(darkPalette.locksToDarkMode, isTrue);
      expect(
        SubjectCoverColorAnalyzer.relativeLuminance(darkPalette.darkBackground),
        lessThanOrEqualTo(0.055),
      );
      expect(
        SubjectCoverColorAnalyzer.contrastRatio(
          darkPalette.darkAccent,
          darkPalette.darkBackground,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(darkPalette.darkButtonForeground, equals(white));
      expect(
        SubjectCoverColorAnalyzer.contrastRatio(
          darkPalette.darkButtonForeground,
          darkPalette.darkButtonBackground,
        ),
        greaterThanOrEqualTo(3.7),
      );
      expect(
        SubjectCoverColorAnalyzer.contrastRatio(
          darkPalette.darkButtonBackground,
          darkPalette.darkBackground,
        ),
        greaterThanOrEqualTo(2.0),
      );

      for (final rgb in const <(int, int, int)>[
        (135, 206, 250),
        (255, 240, 120),
      ]) {
        final bytes = _makeSolidRGBA(
          rgb.$1,
          rgb.$2,
          rgb.$3,
          width: 16,
          height: 16,
        );
        final palette = SubjectCoverColorAnalyzer.analyze(
          rgbaBytes: bytes,
          width: 16,
          height: 16,
        )!;
        expect(palette.locksToDarkMode, isFalse);
        expect(palette.lightBackground, isNot(equals(palette.darkBackground)));
        expect(
          SubjectCoverColorAnalyzer.relativeLuminance(palette.lightBackground),
          greaterThanOrEqualTo(0.78),
        );
        expect(
          SubjectCoverColorAnalyzer.relativeLuminance(palette.darkBackground),
          lessThanOrEqualTo(0.055),
        );
        expect(
          SubjectCoverColorAnalyzer.contrastRatio(
            palette.lightAccent,
            palette.lightBackground,
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          SubjectCoverColorAnalyzer.contrastRatio(
            palette.darkAccent,
            palette.darkBackground,
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(palette.lightButtonForeground, equals(white));
        expect(palette.darkButtonForeground, equals(white));
        final lightButtonLuma = SubjectCoverColorAnalyzer.relativeLuminance(
          palette.lightButtonBackground,
        );
        expect(lightButtonLuma, inInclusiveRange(0.15, 0.24));
        expect(
          SubjectCoverColorAnalyzer.contrastRatio(
            palette.lightButtonForeground,
            palette.lightButtonBackground,
          ),
          greaterThanOrEqualTo(3.7),
        );
      }

      final monoLight = SubjectCoverColorAnalyzer.analyze(
        rgbaBytes: _makeSolidRGBA(240, 240, 240, width: 12, height: 12),
        width: 12,
        height: 12,
      )!;
      expect(monoLight.locksToDarkMode, isFalse);
      expect(monoLight.lightButtonForeground, equals(white));
      expect(
        SubjectCoverColorAnalyzer.relativeLuminance(
          monoLight.lightButtonBackground,
        ),
        inInclusiveRange(0.15, 0.24),
      );

      final monoDark = SubjectCoverColorAnalyzer.analyze(
        rgbaBytes: _makeSolidRGBA(20, 20, 20, width: 12, height: 12),
        width: 12,
        height: 12,
      )!;
      expect(monoDark.locksToDarkMode, isTrue);
      expect(monoDark.darkButtonForeground, equals(white));
    },
  );

  testWidgets('renders subject detail tabs, episodes, and detail sheet', (
    tester,
  ) async {
    final dio = _makeDetailDio(
      subjectResponse: () => _jsonResponse(_subjectJSON, 200),
      episodesResponse: () => _jsonResponse(_episodesJSON, 200),
    );
    final imageLoader = SubjectCoverImageLoader(
      dio: dio,
      enableDiskCache: false,
      decoder: (_, _) async => null,
    );
    final controller = SubjectDetailPageController();
    addTearDown(controller.dispose);

    SubjectDetail? watchedSubject;
    SubjectDetail? favoritedSubject;

    await tester.pumpWidget(
      _wrapTestApp(
        SubjectDetailPage(
          subjectID: 12,
          client: SubjectDetailClient(dio: dio),
          imageLoader: imageLoader,
          controller: controller,
          dateProvider: () => DateTime(2026, 12, 14),
          onWatchTapped: (detail) => watchedSubject = detail,
          onFavoriteTapped: (detail) => favoritedSubject = detail,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('人形电脑天使心'), findsOneWidget);
    expect(find.text('2002-04-02'), findsOneWidget);
    expect(find.text('5608 人评分'), findsOneWidget);
    expect(find.text('7.5'), findsOneWidget);
    expect(find.text('角色'), findsOneWidget);
    expect(find.text('小叽'), findsOneWidget);
    expect(find.text('简介'), findsOneWidget);
    expect(find.text('剧集信息'), findsOneWidget);
    expect(find.text('本篇 1'), findsOneWidget);
    expect(find.text('SP 1'), findsOneWidget);

    await tester.tap(find.text('开始观看'));
    await tester.pump();
    expect(watchedSubject?.id, 12);

    await tester.tap(find.text('收藏番剧'));
    await tester.pump();
    expect(favoritedSubject?.id, 12);

    controller.updateFavoriteState(
      const SubjectFavoriteButtonState(
        title: '在看 · 8分',
        isFavorited: true,
        accent: SubjectFavoriteAccent.blue,
      ),
    );
    await tester.pump();
    expect(find.text('在看 · 8分'), findsOneWidget);

    await tester.ensureVisible(find.text('小叽'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小叽'));
    await tester.pumpAndSettle();
    expect(find.text('角色详情'), findsOneWidget);
    expect(find.text('田中理惠'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('关闭'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('6'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6'));
    await tester.pumpAndSettle();
    expect(find.text('第 6 话'), findsOneWidget);
    expect(find.text('苍与白的边界线'), findsOneWidget);
    expect(find.text('24:00'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('关闭'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wiki'));
    await tester.pumpAndSettle();
    expect(find.text('Wiki 信息'), findsOneWidget);
    expect(find.text('话数'), findsOneWidget);
    expect(find.text('Chobits'), findsOneWidget);

    await tester.tap(find.text('统计'));
    await tester.pumpAndSettle();
    expect(find.text('评分分布'), findsOneWidget);
    expect(find.text('收藏统计'), findsOneWidget);
    expect(find.textContaining('CLAMP'), findsOneWidget);

    await tester.tap(find.text('吐槽'));
    await tester.pumpAndSettle();
    expect(find.text('吐槽功能待实现。'), findsOneWidget);
  });

  testWidgets('renders injected comments view in comments tab', (tester) async {
    final dio = _makeDetailDio(
      subjectResponse: () => _jsonResponse(_subjectJSON, 200),
      episodesResponse: () => _jsonResponse(_episodesJSON, 200),
    );
    final imageLoader = SubjectCoverImageLoader(
      dio: dio,
      enableDiskCache: false,
      decoder: (_, _) async => null,
    );

    await tester.pumpWidget(
      _wrapTestApp(
        SubjectDetailPage(
          subjectID: 12,
          client: SubjectDetailClient(dio: dio),
          imageLoader: imageLoader,
          commentsView: const Text('已注入吐槽面板'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('吐槽'));
    await tester.pumpAndSettle();
    expect(find.text('已注入吐槽面板'), findsOneWidget);
  });

  testWidgets(
    'fills full viewport height on short overview and comments tabs',
    (tester) async {
      final pendingEpisodes = Completer<ResponseBody>();
      final dio = Dio();
      dio.httpClientAdapter = _MockHttpClientAdapter((options) {
        if (options.uri.path.endsWith('/characters')) {
          return _jsonResponse('[]', 200);
        }
        if (options.uri.path.endsWith('/episodes')) {
          return _jsonResponse(
            '{"total":0,"limit":200,"offset":0,"data":[]}',
            200,
          );
        }
        return _jsonResponse(_subjectJSON, 200);
      });
      final imageLoader = SubjectCoverImageLoader(
        dio: dio,
        enableDiskCache: false,
        decoder: (_, _) async => null,
      );

      final pendingDio = Dio();
      pendingDio.httpClientAdapter = _AsyncMockHttpClientAdapter((options) {
        if (options.uri.path.endsWith('/characters')) {
          return Future<ResponseBody>.value(_jsonResponse('[]', 200));
        }
        if (options.uri.path.endsWith('/episodes')) {
          return pendingEpisodes.future;
        }
        return Future<ResponseBody>.value(_jsonResponse(_subjectJSON, 200));
      });

      await tester.pumpWidget(
        _wrapTestApp(
          SubjectDetailPage(
            subjectID: 12,
            preview: const SubjectDetailPreview(title: '预览标题'),
            client: SubjectDetailClient(dio: pendingDio),
            imageLoader: imageLoader,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final scaffoldSize = tester.getSize(find.byType(GlassScaffold));
      final loadingScrollFinder = find.byType(CustomScrollView);
      expect(loadingScrollFinder, findsOneWidget);
      expect(tester.getSize(loadingScrollFinder), scaffoldSize);

      pendingEpisodes.complete(
        _jsonResponse('{"total":0,"limit":200,"offset":0,"data":[]}', 200),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('吐槽'));
      await tester.pumpAndSettle();

      final commentsScrollFinder = find.byType(CustomScrollView);
      expect(commentsScrollFinder, findsOneWidget);
      expect(tester.getSize(commentsScrollFinder), scaffoldSize);
    },
  );

  testWidgets('shows preview header on failure and retries loading', (
    tester,
  ) async {
    var subjectCalls = 0;
    final dio = _makeDetailDio(
      subjectResponse: () {
        subjectCalls++;
        if (subjectCalls == 1) {
          return _jsonResponse('', 500);
        }
        return _jsonResponse(_subjectJSON, 200);
      },
      episodesResponse: () => _jsonResponse(_episodesJSON, 200),
    );
    final imageLoader = SubjectCoverImageLoader(
      dio: dio,
      enableDiskCache: false,
      decoder: (_, _) async => null,
    );

    await tester.pumpWidget(
      _wrapTestApp(
        SubjectDetailPage(
          subjectID: 12,
          preview: const SubjectDetailPreview(
            title: '预览标题',
            airDate: '2002-04-02',
            ratingScore: 7.5,
            ratingTotal: 100,
          ),
          client: SubjectDetailClient(dio: dio),
          imageLoader: imageLoader,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('预览标题'), findsOneWidget);
    expect(find.text('番剧详情请求失败（HTTP 500）'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(subjectCalls, 2);
    expect(find.text('人形电脑天使心'), findsOneWidget);
  });
}

Widget _wrapTestApp(Widget child) {
  return LiquidGlassWidgets.wrap(
    brightnessResolver: Theme.maybeBrightnessOf,
    theme: const GlassThemeData(),
    child: MaterialApp(home: child),
  );
}

Dio _makeDetailDio({
  required ResponseBody Function() subjectResponse,
  required ResponseBody Function() episodesResponse,
  ResponseBody Function()? charactersResponse,
}) {
  final dio = Dio();
  dio.httpClientAdapter = _MockHttpClientAdapter((options) {
    if (options.uri.path.endsWith('/characters')) {
      return (charactersResponse ??
          () => _jsonResponse(_charactersJSON, 200))();
    }
    if (options.uri.path.endsWith('/episodes')) {
      return episodesResponse();
    }
    return subjectResponse();
  });
  return dio;
}

Uint8List _makeSolidRGBA(
  int r,
  int g,
  int b, {
  required int width,
  required int height,
}) {
  final bytes = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    final offset = i * 4;
    bytes[offset] = r;
    bytes[offset + 1] = g;
    bytes[offset + 2] = b;
    bytes[offset + 3] = 255;
  }
  return bytes;
}

ResponseBody _jsonResponse(String body, int statusCode) {
  return ResponseBody.fromString(
    body,
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['application/json'],
    },
  );
}

class _OriginRewriter implements URLRewriting {
  final Uri targetOrigin;

  _OriginRewriter(this.targetOrigin);

  @override
  Uri rewrittenURL(Uri url) =>
      url.replace(scheme: targetOrigin.scheme, host: targetOrigin.host);
}

class _MockHttpClientAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions options) handler;

  _MockHttpClientAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _AsyncMockHttpClientAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _AsyncMockHttpClientAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}
