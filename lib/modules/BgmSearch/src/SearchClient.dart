// BgmSearch
// Network client for the subject search endpoint (POST /v0/search/subjects).

import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmSearch.dart';
import 'SearchModels.dart';

sealed class SearchClientError implements Exception {
  const SearchClientError();

  const factory SearchClientError.emptyKeyword() = EmptySearchKeywordError;
  const factory SearchClientError.unexpectedStatusCode(int statusCode) =
      SearchUnexpectedStatusCodeError;
  const factory SearchClientError.invalidResponse() =
      InvalidSearchResponseError;

  String get message;

  @override
  String toString() => message;
}

final class EmptySearchKeywordError extends SearchClientError {
  const EmptySearchKeywordError();

  @override
  String get message => '请输入要搜索的番剧名称';

  @override
  bool operator ==(Object other) => other is EmptySearchKeywordError;

  @override
  int get hashCode => (EmptySearchKeywordError).hashCode;
}

final class SearchUnexpectedStatusCodeError extends SearchClientError {
  final int statusCode;

  const SearchUnexpectedStatusCodeError(this.statusCode);

  @override
  String get message => '番剧搜索请求失败（HTTP $statusCode）';

  @override
  bool operator ==(Object other) =>
      other is SearchUnexpectedStatusCodeError &&
      other.statusCode == statusCode;

  @override
  int get hashCode => Object.hash(SearchUnexpectedStatusCodeError, statusCode);
}

final class InvalidSearchResponseError extends SearchClientError {
  const InvalidSearchResponseError();

  @override
  String get message => '番剧搜索请求返回了无效响应';

  @override
  bool operator ==(Object other) => other is InvalidSearchResponseError;

  @override
  int get hashCode => (InvalidSearchResponseError).hashCode;
}

/// Searches Bangumi anime subjects one page at a time.
class SearchClient {
  static final Uri defaultBaseURL = Uri.parse('https://api.bgm.tv');
  static const String defaultUserAgent =
      'BgmDownloader/${BgmSearch.version} (m20.bgm.downloader.v5; Android)';
  static const int defaultLimit = 20;
  static const int animeSubjectType = 2;

  final Uri baseURL;
  final String userAgent;
  final int limit;
  final Dio _dio;

  SearchClient({
    Uri? baseURL,
    this.userAgent = defaultUserAgent,
    Dio? dio,
    int limit = defaultLimit,
  }) : baseURL = baseURL ?? defaultBaseURL,
       _dio = dio ?? Dio(),
       limit = math.max(1, limit);

  /// Pagination belongs in the query string and subject type in the JSON filter.
  Future<SearchSubjectPage> searchSubjects(
    String keyword, {
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) throw const SearchClientError.emptyKeyword();

    final safeOffset = math.max(0, offset);
    final endpoint = baseURL.replace(
      pathSegments: [
        ...baseURL.pathSegments.where((segment) => segment.isNotEmpty),
        'v0',
        'search',
        'subjects',
      ],
      queryParameters: {'limit': '$limit', 'offset': '$safeOffset'},
    );
    BgmSearch.logger.v('Searching subjects at $endpoint');
    final url = URLRewriteCenter.rewrite(endpoint);
    final Response<String> response;
    try {
      response = await _dio.postUri<String>(
        url,
        data: {
          'keyword': trimmed,
          'filter': const {
            'type': [animeSubjectType],
          },
        },
        options: Options(
          headers: {'User-Agent': userAgent, 'Accept': Headers.jsonContentType},
          contentType: Headers.jsonContentType,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
        cancelToken: cancelToken,
      );
    } on DioException catch (error, stackTrace) {
      if (!CancelToken.isCancel(error)) {
        BgmSearch.logger.e(
          'Search network request failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
      rethrow;
    }

    final status = response.statusCode;
    if (status == null) {
      BgmSearch.logger.e('Search response had no HTTP status');
      throw const SearchClientError.invalidResponse();
    }
    if (status != 200) {
      BgmSearch.logger.e('Search request failed with HTTP $status');
      throw SearchClientError.unexpectedStatusCode(status);
    }

    try {
      final decoded = jsonDecode(response.data ?? '');
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected a search response object.');
      }
      final page = SearchSubjectPage.fromJson(decoded);
      BgmSearch.logger.i(
        'Search returned ${page.data.length} of ${page.total} subjects (offset=$safeOffset)',
      );
      return page;
    } on FormatException catch (error, stackTrace) {
      BgmSearch.logger.e(
        'Failed to decode search response',
        error: error,
        stackTrace: stackTrace,
      );
      throw const SearchClientError.invalidResponse();
    }
  }
}
