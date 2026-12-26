// BgmSearch
// Tests for the search models, client, and result page.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmSearch/BgmSearch.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

const String _searchJSON = '''
{
  "data": [
    {
      "id": 100,
      "name": "Original Name",
      "name_cn": "中文标题",
      "date": "2026-01-02",
      "images": {
        "large": "http://lain.bgm.tv/pic/cover/l/100.jpg",
        "common": "http://lain.bgm.tv/pic/cover/c/100.jpg"
      },
      "rating": {
        "rank": 123,
        "total": 456,
        "count": {"10": 100, "8": 50},
        "score": 8.5
      }
    }
  ],
  "total": 1,
  "limit": 20,
  "offset": 0
}
''';

void main() {
  test('decodes search models, exposes display helpers, and round-trips', () {
    final page = SearchSubjectPage.fromJson(
      jsonDecode(_searchJSON) as Map<String, dynamic>,
    );

    expect(page.data, hasLength(1));
    final subject = page.data.single;
    expect(subject.id, 100);
    expect(subject.displayTitle, '中文标题');
    expect(
      subject.preferredCoverURL.toString(),
      'https://lain.bgm.tv/pic/cover/l/100.jpg',
    );
    expect(subject.rating?.score, 8.5);
    expect(subject.rating?.count?['10'], 100);
    expect(SearchSubjectPage.fromJson(page.toJson()), equals(page));
  });

  test('falls back to original title and skips unusable covers', () {
    const subject = SearchSubject(
      id: 1,
      name: 'Original',
      nameCn: '  ',
      images: SearchImages(
        large: 'not a URL',
        common: 'https://example.com/a.jpg',
      ),
    );
    expect(subject.displayTitle, 'Original');
    expect(subject.preferredCoverURL.toString(), 'https://example.com/a.jpg');
  });

  test('client sends POST search request and honors URL rewriting', () async {
    addTearDown(() => URLRewriteCenter.install(null));
    URLRewriteCenter.install(
      _PrefixRewriter(Uri.parse('https://proxy.example.com')),
    );

    final dio = Dio();
    dio.httpClientAdapter = _MockHttpClientAdapter((options) {
      expect(options.method, 'POST');
      expect(
        options.uri.toString(),
        'https://proxy.example.com/v0/search/subjects?limit=20&offset=40',
      );
      expect(options.headers['User-Agent'], 'test-agent/1.0');
      expect(options.headers['Accept'], Headers.jsonContentType);
      return ResponseBody.fromString(
        _searchJSON,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      );
    });

    final client = SearchClient(userAgent: 'test-agent/1.0', dio: dio);
    final page = await client.searchSubjects('  番剧  ', offset: 40);
    expect(page.offset, 0);
    expect(page.data.single.id, 100);
  });

  test('rejects an empty keyword without making a request', () async {
    final client = SearchClient(dio: Dio());
    await expectLater(
      client.searchSubjects(' \n\t '),
      throwsA(const SearchClientError.emptyKeyword()),
    );
  });

  test('reports HTTP and malformed response errors', () async {
    final dio = Dio();
    var attempt = 0;
    dio.httpClientAdapter = _MockHttpClientAdapter((_) {
      attempt++;
      if (attempt == 1) return ResponseBody.fromString('', 500);
      return ResponseBody.fromString('{}', 200);
    });
    final client = SearchClient(dio: dio);

    await expectLater(
      client.searchSubjects('番剧'),
      throwsA(const SearchClientError.unexpectedStatusCode(500)),
    );
    await expectLater(
      client.searchSubjects('番剧'),
      throwsA(const SearchClientError.invalidResponse()),
    );
  });

  testWidgets('renders result metadata and forwards the selected subject', (
    tester,
  ) async {
    final client = _PendingSearchClient();
    SearchSubject? selected;
    await tester.pumpWidget(
      _searchApp(client, onSelect: (subject) => selected = subject),
    );
    expect(client.requests.single.keyword, '番剧');
    const subject = SearchSubject(
      id: 100,
      name: 'Original Name',
      nameCn: '中文标题',
      date: '2026-01-02',
      rating: SearchRating(score: 8.5, total: 456),
    );
    client.requests.single.response.complete(
      _page([subject, const SearchSubject(id: 101, name: 'Original only')]),
    );
    await tester.pumpAndSettle();

    expect(find.text('番剧'), findsOneWidget);
    expect(find.text('Original Name'), findsOneWidget);
    expect(find.text('2026-01-02'), findsOneWidget);
    expect(find.text('★ 8.5（456人）'), findsOneWidget);
    expect(find.text('Original only'), findsOneWidget);
    expect(find.text('放送日期未知'), findsOneWidget);
    expect(find.text('暂无评分'), findsOneWidget);
    await tester.tap(find.text('中文标题'));
    expect(selected, same(subject));
  });

  testWidgets('retries a failed search and distinguishes an empty response', (
    tester,
  ) async {
    final client = _PendingSearchClient();
    await tester.pumpWidget(_searchApp(client));
    client.requests.single.response.completeError(
      const SearchClientError.unexpectedStatusCode(503),
    );
    await tester.pumpAndSettle();
    expect(find.text('番剧搜索请求失败（HTTP 503）'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(client.requests.map((r) => r.offset), [0, 0]);
    client.requests.last.response.complete(_page([]));
    await tester.pumpAndSettle();
    expect(find.text('Bangumi 上没有找到“番剧”相关的番剧'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('pages on scroll, retries in place, and drops duplicate IDs', (
    tester,
  ) async {
    final client = _PendingSearchClient();
    await tester.pumpWidget(_searchApp(client));
    final rows = List.generate(
      10,
      (i) => SearchSubject(id: i, name: 'Title $i'),
    );
    client.requests.single.response.complete(_page(rows, total: 11));
    await tester.pumpAndSettle();
    expect(client.requests, hasLength(1));

    final list = tester.widget<ListView>(find.byType(ListView));
    final position = list.controller!.position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(client.requests.map((r) => r.offset), [0, 10]);
    client.requests.last.response.completeError(
      const SearchClientError.invalidResponse(),
    );
    await tester.pumpAndSettle();
    expect(find.text('Title 9'), findsOneWidget);
    await tester.ensureVisible(find.text('加载失败，点击重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载失败，点击重试'));
    await tester.pump();
    expect(client.requests.map((r) => r.offset), [0, 10, 10]);
    const next = SearchSubject(id: 10, name: 'Title 10');
    client.requests.last.response.complete(
      _page([rows.last, next, next], offset: 10, total: 11),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(find.text('Title 9'), findsOneWidget);
    expect(find.text('Title 10'), findsOneWidget);
    expect(find.text('加载失败，点击重试'), findsNothing);
    expect(client.requests, hasLength(3));
  });

  testWidgets('ignores a late page after the keyword changes', (tester) async {
    final client = _PendingSearchClient();
    await tester.pumpWidget(_searchApp(client));
    client.requests.single.response.complete(
      _page([const SearchSubject(id: 1, name: 'Old')], total: 2),
    );
    await tester.pump();
    await tester.pump();
    final pending = client.requests.last;
    expect(pending.offset, 1);
    await tester.pumpWidget(_searchApp(client, keyword: '新番'));
    expect(pending.token?.isCancelled, isTrue);
    expect(client.requests.last.offset, 0);
    client.requests.last.response.complete(
      _page([const SearchSubject(id: 2, name: 'New')]),
    );
    await tester.pumpAndSettle();
    pending.response.complete(
      _page([const SearchSubject(id: 3, name: 'Late')], offset: 1),
    );
    await tester.pumpAndSettle();
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Old'), findsNothing);
    expect(find.text('Late'), findsNothing);
  });
}

Widget _searchApp(
  SearchClient client, {
  String keyword = '  番剧  ',
  ValueChanged<SearchSubject>? onSelect,
}) => LiquidGlassWidgets.wrap(
  brightnessResolver: Theme.maybeBrightnessOf,
  theme: const GlassThemeData.minimal(),
  child: MaterialApp(
    home: SearchResultsPage(
      keyword: keyword,
      client: client,
      onSelectSubject: onSelect,
    ),
  ),
);

SearchSubjectPage _page(
  List<SearchSubject> data, {
  int offset = 0,
  int? total,
}) => SearchSubjectPage(
  data: data,
  offset: offset,
  total: total ?? offset + data.length,
  limit: 20,
);

class _PendingSearchClient extends SearchClient {
  final requests =
      <
        ({
          String keyword,
          int offset,
          CancelToken? token,
          Completer<SearchSubjectPage> response,
        })
      >[];

  @override
  Future<SearchSubjectPage> searchSubjects(
    String keyword, {
    int offset = 0,
    CancelToken? cancelToken,
  }) {
    final response = Completer<SearchSubjectPage>();
    requests.add((
      keyword: keyword,
      offset: offset,
      token: cancelToken,
      response: response,
    ));
    return response.future;
  }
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
