// BgmCalendar
// Unit tests for BgmCalendar models, ordering, display helpers, and client.

import 'dart:convert';
import 'dart:typed_data';

import 'package:bgm_downloader/modules/BgmCalendar/BgmCalendar.dart';
import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// A representative response with full fields, a null cover, and partial
/// collection fields.
const String _calendarJSON = '''
[
  {
    "weekday": { "en": "Mon", "cn": "星期一", "ja": "月耀日", "id": 1 },
    "items": [
      {
        "id": 12,
        "url": "https://bgm.tv/subject/12",
        "type": 2,
        "name": "ちょびっツ",
        "name_cn": "人形电脑天使心",
        "summary": "简介",
        "air_date": "2002-04-02",
        "air_weekday": 1,
        "eps": 27,
        "eps_count": 27,
        "rating": {
          "total": 2289,
          "count": { "10": 130, "9": 284, "1": 5 },
          "score": 7.6
        },
        "rank": 573,
        "collection": {
          "wish": 608, "collect": 3010, "doing": 103,
          "on_hold": 284, "dropped": 86
        },
        "images": {
          "large": "https://lain.bgm.tv/pic/cover/l/c2/0a/12_24O6L.jpg",
          "common": "https://lain.bgm.tv/pic/cover/c/c2/0a/12_24O6L.jpg",
          "medium": "https://lain.bgm.tv/pic/cover/m/c2/0a/12_24O6L.jpg",
          "small": "https://lain.bgm.tv/pic/cover/s/c2/0a/12_24O6L.jpg",
          "grid": "https://lain.bgm.tv/pic/cover/g/c2/0a/12_24O6L.jpg"
        }
      },
      {
        "id": 13,
        "url": "https://bgm.tv/subject/13",
        "type": 2,
        "name": "No Cover",
        "name_cn": "",
        "summary": "",
        "air_date": "2002-04-09",
        "air_weekday": 1,
        "images": null,
        "collection": { "doing": 1 }
      }
    ]
  }
]
''';

void main() {
  test('decodes calendar JSON, round-trips toJson, and checks equality', () {
    final rawList = jsonDecode(_calendarJSON) as List<dynamic>;
    final days = rawList
        .map((item) => CalendarDay.fromJson(item as Map<String, dynamic>))
        .toList();

    expect(days.length, 1);
    final day = days.first;
    expect(day.weekday.en, 'Mon');
    expect(day.weekday.cn, '星期一');
    expect(day.weekday.ja, '月耀日');
    expect(day.weekday.id, 1);
    expect(day.items.length, 2);

    final first = day.items[0];
    expect(first.id, 12);
    expect(first.nameCn, '人形电脑天使心');
    expect(first.airDate, '2002-04-02');
    expect(first.eps, 27);
    expect(first.epsCount, 27);
    expect(first.rating?.total, 2289);
    expect(first.rating?.count?['10'], 130);
    expect(first.rating?.score, 7.6);
    expect(first.rank, 573);
    expect(first.collection?.doing, 103);
    expect(first.collection?.onHold, 284);
    expect(
      first.images?.large,
      'https://lain.bgm.tv/pic/cover/l/c2/0a/12_24O6L.jpg',
    );

    final second = day.items[1];
    expect(second.images, isNull);
    expect(second.rating, isNull);
    expect(second.collection?.wish, isNull);
    expect(second.collection?.doing, 1);

    final roundTripped = CalendarDay.fromJson(day.toJson());
    expect(roundTripped, equals(day));
    expect(roundTripped.hashCode, equals(day.hashCode));
  });

  test('decodes integer rating score as double', () {
    final rating = CalendarRating.fromJson(<String, dynamic>{
      'total': 10,
      'count': <String, dynamic>{'8': 10},
      'score': 8,
    });
    expect(rating.score, 8.0);
    expect(rating.total, 10);
    expect(rating.count?['8'], 10);
  });

  test(
    'client sends GET /calendar with headers and honors URL rewriter',
    () async {
      addTearDown(() => URLRewriteCenter.install(null));
      URLRewriteCenter.install(
        _PrefixRewriter(Uri.parse('https://proxy.example.com')),
      );

      final dio = Dio();
      dio.httpClientAdapter = _MockHttpClientAdapter((options) {
        expect(options.method, 'GET');
        expect(options.uri.toString(), 'https://proxy.example.com/calendar');
        expect(options.headers['User-Agent'], 'test-agent/1.0');
        expect(options.headers['Accept'], 'application/json');
        return ResponseBody.fromString(
          _calendarJSON,
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['application/json'],
          },
        );
      });

      final client = CalendarClient(userAgent: 'test-agent/1.0', dio: dio);
      final days = await client.fetchCalendar();
      expect(days.length, 1);
    },
  );

  test(
    'client appends calendar segment to base URL with path prefix',
    () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockHttpClientAdapter((options) {
        expect(options.uri.toString(), 'https://api.example.com/v0/calendar');
        return ResponseBody.fromString(
          '[]',
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['application/json'],
          },
        );
      });

      final client = CalendarClient(
        baseURL: Uri.parse('https://api.example.com/v0'),
        dio: dio,
      );
      final days = await client.fetchCalendar();
      expect(days, isEmpty);
    },
  );

  test('client throws unexpectedStatusCode on HTTP 500', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter(
      (_) => ResponseBody.fromString('', 500),
    );

    final client = CalendarClient(dio: dio);
    await expectLater(
      client.fetchCalendar(),
      throwsA(const CalendarClientError.unexpectedStatusCode(500)),
    );
  });

  test('client throws invalidResponse when status code is null', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(Response<String>(requestOptions: options, data: ''));
        },
      ),
    );

    final client = CalendarClient(dio: dio);
    await expectLater(
      client.fetchCalendar(),
      throwsA(const CalendarClientError.invalidResponse()),
    );
  });

  test('ordering rotates days starting from given weekday', () {
    final days = List<CalendarDay>.generate(
      7,
      (index) => CalendarDay(
        weekday: CalendarWeekday(
          en: 'D${index + 1}',
          cn: '星期${index + 1}',
          ja: '',
          id: index + 1,
        ),
        items: const <CalendarSubject>[],
      ),
    );

    expect(
      CalendarOrdering.orderedDaysByWeekday(
        days,
        startingWeekday: 4,
      ).map((d) => d.weekday.id).toList(),
      <int>[4, 5, 6, 7, 1, 2, 3],
    );
    expect(
      CalendarOrdering.orderedDaysByWeekday(
        days,
        startingWeekday: 7,
      ).map((d) => d.weekday.id).toList(),
      <int>[7, 1, 2, 3, 4, 5, 6],
    );
    expect(
      CalendarOrdering.orderedDaysByWeekday(
        days,
        startingWeekday: 1,
      ).map((d) => d.weekday.id).toList(),
      <int>[1, 2, 3, 4, 5, 6, 7],
    );
  });

  test('converts dates to Bangumi weekday numbers', () {
    // 2026-12-07 is Monday; 2026-12-10 is Thursday; 2026-12-13 is Sunday.
    final monday = DateTime.utc(2026, 12, 7);
    final thursday = DateTime.utc(2026, 12, 10);
    final sunday = DateTime.utc(2026, 12, 13);

    expect(CalendarOrdering.bangumiWeekday(date: monday), 1);
    expect(CalendarOrdering.bangumiWeekday(date: thursday), 4);
    expect(CalendarOrdering.bangumiWeekday(date: sunday), 7);
  });

  test('resolves weekday displayTitle with fallbacks', () {
    const withChinese = CalendarWeekday(en: 'Mon', cn: ' 星期一 ', ja: '', id: 1);
    const emptyChineseKnown = CalendarWeekday(
      en: 'Thu',
      cn: '  ',
      ja: '',
      id: 4,
    );
    const emptyChineseUnknown = CalendarWeekday(
      en: 'Xyz',
      cn: '',
      ja: '',
      id: 99,
    );

    expect(withChinese.displayTitle, '星期一');
    expect(emptyChineseKnown.displayTitle, '星期四');
    expect(emptyChineseUnknown.displayTitle, 'Xyz');
  });

  test('resolves subject displayTitle and preferredCoverURL', () {
    const withChineseAndHttp = CalendarSubject(
      id: 1,
      url: 'https://bgm.tv/subject/1',
      type: 2,
      name: 'Original Name',
      nameCn: '中文标题',
      summary: '',
      airDate: '2026-01-01',
      airWeekday: 4,
      images: CalendarImages(
        large: 'http://lain.bgm.tv/pic/cover/l/1.jpg',
        common: 'http://lain.bgm.tv/pic/cover/c/1.jpg',
      ),
    );
    expect(withChineseAndHttp.displayTitle, '中文标题');
    expect(
      withChineseAndHttp.preferredCoverURL.toString(),
      'https://lain.bgm.tv/pic/cover/l/1.jpg',
    );

    const fallbackToCommon = CalendarSubject(
      id: 2,
      url: 'https://bgm.tv/subject/2',
      type: 2,
      name: 'Original Name',
      nameCn: '   ',
      summary: '',
      airDate: '2026-01-01',
      airWeekday: 4,
      images: CalendarImages(
        large: '   ',
        common: 'http://lain.bgm.tv/pic/cover/c/2.jpg',
      ),
    );
    expect(fallbackToCommon.displayTitle, 'Original Name');
    expect(
      fallbackToCommon.preferredCoverURL.toString(),
      'https://lain.bgm.tv/pic/cover/c/2.jpg',
    );

    const noCover = CalendarSubject(
      id: 3,
      url: 'https://bgm.tv/subject/3',
      type: 2,
      name: 'No Cover',
      nameCn: '',
      summary: '',
      airDate: '2026-01-01',
      airWeekday: 4,
    );
    expect(noCover.preferredCoverURL, isNull);
  });

  test('filterDays matches displayTitle and original name', () {
    final rawList = jsonDecode(_calendarJSON) as List<dynamic>;
    final days = rawList
        .map((item) => CalendarDay.fromJson(item as Map<String, dynamic>))
        .toList();

    expect(CalendarPage.filterDays(days, '   '), same(days));

    final byChinese = CalendarPage.filterDays(days, '人形电脑');
    expect(byChinese.length, 1);
    expect(byChinese.first.items.map((s) => s.id).toList(), <int>[12]);

    final byOriginalCaseInsensitive = CalendarPage.filterDays(days, 'no cover');
    expect(byOriginalCaseInsensitive.length, 1);
    expect(
      byOriginalCaseInsensitive.first.items.map((s) => s.id).toList(),
      <int>[13],
    );

    expect(CalendarPage.filterDays(days, 'not-found'), isEmpty);
  });

  testWidgets('renders calendar grid and notifies subject selection', (
    tester,
  ) async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter(
      (_) => ResponseBody.fromString(
        _calendarJSON,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      ),
    );
    final imageLoader = CalendarImageLoader(
      dio: dio,
      enableDiskCache: false,
      decoder: (_, _) async => null,
    );
    CalendarSubject? selected;

    await tester.pumpWidget(
      _wrapCalendarTestApp(
        CalendarPage(
          client: CalendarClient(dio: dio),
          imageLoader: imageLoader,
          dateProvider: () => DateTime.utc(2026, 12, 7),
          onSelectSubject: (subject) => selected = subject,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('星期一'), findsOneWidget);
    expect(find.text('人形电脑天使心'), findsOneWidget);
    expect(find.text('No Cover'), findsOneWidget);
    expect(find.text('★ 7.6'), findsOneWidget);
    expect(find.text('暂无评分'), findsOneWidget);
    expect(find.text('103人在看'), findsOneWidget);
    expect(find.text('1人在看'), findsOneWidget);

    await tester.tap(find.text('人形电脑天使心'));
    await tester.pump();
    expect(selected?.id, 12);
  });

  testWidgets('filters calendar locally and forwards submitted keyword', (
    tester,
  ) async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter(
      (_) => ResponseBody.fromString(
        _calendarJSON,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      ),
    );
    final imageLoader = CalendarImageLoader(
      dio: dio,
      enableDiskCache: false,
      decoder: (_, _) async => null,
    );
    final controller = CalendarPageController();
    addTearDown(controller.dispose);
    String? submittedKeyword;

    await tester.pumpWidget(
      _wrapCalendarTestApp(
        CalendarPage(
          client: CalendarClient(dio: dio),
          imageLoader: imageLoader,
          controller: controller,
          dateProvider: () => DateTime.utc(2026, 12, 7),
          onSearchKeyword: (keyword) => submittedKeyword = keyword,
        ),
      ),
    );
    await tester.pumpAndSettle();

    controller.openSearch();
    await tester.pumpAndSettle();
    expect(find.byType(GlassSearchBar), findsOneWidget);

    await tester.enterText(find.byType(EditableText), '不存在的番剧');
    await tester.pumpAndSettle();
    expect(find.text('键入回车可以获得更多搜索结果'), findsOneWidget);
    expect(find.text('人形电脑天使心'), findsNothing);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(submittedKeyword, '不存在的番剧');
    expect(controller.isSearchVisible, isFalse);
    expect(find.byType(GlassSearchBar), findsNothing);
    expect(find.text('人形电脑天使心'), findsOneWidget);
  });

  testWidgets(
    'scrolls to top so search bar is visible below app bar when calendar is scrolled',
    (tester) async {
      final manyDaysJSON = jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{
          'weekday': <String, dynamic>{
            'en': 'Mon',
            'cn': '星期一',
            'ja': '月耀日',
            'id': 1,
          },
          'items': List<Map<String, dynamic>>.generate(
            24,
            (index) => <String, dynamic>{
              'id': index + 1,
              'url': 'https://bgm.tv/subject/${index + 1}',
              'type': 2,
              'name': 'Anime ${index + 1}',
              'name_cn': '番剧 ${index + 1}',
              'summary': '',
              'air_date': '2026-01-01',
              'air_weekday': 1,
              'images': null,
            },
          ),
        },
      ]);
      final dio = Dio();
      dio.httpClientAdapter = _MockHttpClientAdapter(
        (_) => ResponseBody.fromString(
          manyDaysJSON,
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['application/json'],
          },
        ),
      );
      final imageLoader = CalendarImageLoader(
        dio: dio,
        enableDiskCache: false,
        decoder: (_, _) async => null,
      );
      final controller = CalendarPageController();
      addTearDown(controller.dispose);
      const topInset = 60.0;

      await tester.pumpWidget(
        _wrapCalendarTestApp(
          CalendarPage(
            client: CalendarClient(dio: dio),
            imageLoader: imageLoader,
            controller: controller,
            topInset: topInset,
            dateProvider: () => DateTime.utc(2026, 12, 7),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.scrollController.jumpTo(300);
      await tester.pump();

      controller.openSearch();
      await tester.pumpAndSettle();

      final searchBarFinder = find.byType(GlassSearchBar);
      expect(searchBarFinder, findsOneWidget);
      expect(controller.scrollController.offset, 0.0);
      expect(tester.getTopLeft(searchBarFinder).dy, topInset + 8.0);
    },
  );

  testWidgets('shows error state and retries on tap', (tester) async {
    var attempts = 0;
    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((_) {
      attempts++;
      if (attempts == 1) {
        return ResponseBody.fromString('', 500);
      }
      return ResponseBody.fromString(
        _calendarJSON,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    });
    final imageLoader = CalendarImageLoader(
      dio: dio,
      enableDiskCache: false,
      decoder: (_, _) async => null,
    );

    await tester.pumpWidget(
      _wrapCalendarTestApp(
        CalendarPage(
          client: CalendarClient(dio: dio),
          imageLoader: imageLoader,
          dateProvider: () => DateTime.utc(2026, 12, 7),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('每日放送请求失败（HTTP 500）'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('人形电脑天使心'), findsOneWidget);
  });
}

Widget _wrapCalendarTestApp(Widget child) {
  return LiquidGlassWidgets.wrap(
    brightnessResolver: Theme.maybeBrightnessOf,
    theme: const GlassThemeData(),
    child: MaterialApp(home: GlassScaffold(body: child)),
  );
}

class _PrefixRewriter implements URLRewriting {
  final Uri targetOrigin;

  _PrefixRewriter(this.targetOrigin);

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
