// BgmSearch
// Unit tests for the search backend models and client.

import 'dart:convert';
import 'dart:typed_data';

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmSearch/BgmSearch.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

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
