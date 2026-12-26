// BgmComments
// Network client that fetches and parses Bangumi subject comments pages.

import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmComments.dart';
import 'CommentModels.dart';
import 'CommentsError.dart';
import 'CommentsParser.dart';

/// Fetches 吐槽 (short comments) from Bangumi's server-rendered HTML page.
class CommentsClient {
  /// Default Bangumi site root.
  static final Uri defaultBaseURL = Uri.parse('https://bgm.tv');

  /// Default User-Agent for the Android Flutter client.
  static const String defaultUserAgent =
      'BgmDownloader/${BgmComments.version} (m20.bgm.downloader.v5; Android)';

  final Uri baseURL;
  final String userAgent;
  final int retryCount;
  final Duration requestDelay;
  final Dio _dio;

  CommentsClient({
    Uri? baseURL,
    this.userAgent = defaultUserAgent,
    Dio? dio,
    int retryCount = 3,
    Duration requestDelay = Duration.zero,
  }) : baseURL = baseURL ?? defaultBaseURL,
       retryCount = math.max(1, retryCount),
       requestDelay = requestDelay.isNegative ? Duration.zero : requestDelay,
       _dio = dio ?? Dio();

  /// Builds the comments page URL for a subject.
  Uri commentsURL({
    required int subjectID,
    int page = 1,
    CommentInterestType interestType = CommentInterestType.all,
  }) {
    if (subjectID < 1) {
      throw CommentsError.invalidSubjectID(subjectID);
    }

    final queryParameters = <String, String>{};
    if (page > 1) queryParameters['page'] = '$page';
    if (interestType != CommentInterestType.all) {
      queryParameters['interest_type'] = interestType.value;
    }

    final pathSegments = <String>[
      ...baseURL.pathSegments.where((segment) => segment.isNotEmpty),
      'subject',
      '$subjectID',
      'comments',
    ];
    return baseURL.replace(
      pathSegments: pathSegments,
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );
  }

  /// Fetches and parses one comments page.
  Future<CommentPage> fetchPage({
    required int subjectID,
    int page = 1,
    CommentInterestType interestType = CommentInterestType.all,
    DateTime? now,
    CancelToken? cancelToken,
  }) async {
    if (subjectID < 1) {
      throw CommentsError.invalidSubjectID(subjectID);
    }

    final url = commentsURL(
      subjectID: subjectID,
      page: page,
      interestType: interestType,
    );
    BgmComments.logger.v(
      'Fetching comments page $page for subject $subjectID '
      '(filter=${interestType.value})',
    );
    final html = await _fetchHTML(url, cancelToken: cancelToken);
    final parsed = CommentsParser.parse(
      html,
      subjectID: subjectID,
      baseURL: baseURL.toString().replaceFirst(RegExp(r'/$'), ''),
      page: page,
      now: now ?? DateTime.now(),
    );
    BgmComments.logger.i(
      'Loaded comments for subject $subjectID page '
      '${parsed.pageInfo.page}/${parsed.pageInfo.totalPages}: '
      '${parsed.comments.length} items',
    );
    return parsed;
  }

  /// Fetches comments across pages and de-duplicates entries by comment ID.
  Future<CommentPage> fetchComments({
    required int subjectID,
    CommentInterestType interestType = CommentInterestType.all,
    int startPage = 1,
    int? maxPages,
    int? maxComments,
    DateTime? now,
    CancelToken? cancelToken,
  }) async {
    if (subjectID < 1) {
      throw CommentsError.invalidSubjectID(subjectID);
    }
    if (startPage < 1) {
      throw CommentsError.invalidSubjectID(startPage);
    }

    final collected = <BangumiComment>[];
    final seenIDs = <int>{};
    var subjectTitle = '';
    var pageInfo = CommentPageInfo(page: startPage, totalPages: 1);
    var page = startPage;
    var fetchedPages = 0;

    while (true) {
      if (maxComments != null && collected.length >= maxComments) break;
      if (maxPages != null && fetchedPages >= maxPages) break;

      final result = await fetchPage(
        subjectID: subjectID,
        page: page,
        interestType: interestType,
        now: now,
        cancelToken: cancelToken,
      );
      if (subjectTitle.isEmpty) subjectTitle = result.subjectTitle;
      pageInfo = result.pageInfo;

      for (final comment in result.comments) {
        if (maxComments != null && collected.length >= maxComments) break;
        final id = comment.commentID;
        if (id != null && !seenIDs.add(id)) continue;
        collected.add(comment);
      }

      fetchedPages++;
      if (page >= pageInfo.totalPages) break;
      page++;

      if (requestDelay > Duration.zero) {
        await Future<void>.delayed(requestDelay);
      }
    }

    return CommentPage(
      subjectTitle: subjectTitle,
      comments: collected,
      pageInfo: pageInfo,
    );
  }

  Future<String> _fetchHTML(Uri url, {CancelToken? cancelToken}) async {
    final rewrittenURL = URLRewriteCenter.rewrite(url);
    Object? lastError;

    for (var attempt = 1; attempt <= retryCount; attempt++) {
      try {
        final response = await _dio.getUri<dynamic>(
          rewrittenURL,
          cancelToken: cancelToken,
          options: Options(
            headers: <String, String>{
              'User-Agent': userAgent,
              'Referer': 'https://bgm.tv/',
              'Accept': 'text/html; charset=utf-8',
            },
            responseType: ResponseType.bytes,
            validateStatus: (_) => true,
          ),
        );

        final statusCode = response.statusCode;
        if (statusCode == null) {
          throw const CommentsError.requestFailed('无效响应');
        }
        if (statusCode < 200 || statusCode > 299) {
          throw CommentsError.unexpectedStatusCode(statusCode);
        }

        final data = response.data;
        if (data is String) return data;
        if (data is List<int>) {
          try {
            return utf8.decode(data, allowMalformed: false);
          } on FormatException {
            throw const CommentsError.parseFailed('响应不是有效的 UTF-8 文本');
          }
        }
        throw const CommentsError.parseFailed('响应不是有效的 UTF-8 文本');
      } catch (error, stackTrace) {
        if (error is DioException && CancelToken.isCancel(error)) {
          rethrow;
        }
        lastError = error;
        if (attempt < retryCount) {
          BgmComments.logger.w(
            'Comments request attempt $attempt/$retryCount failed for '
            '$rewrittenURL',
            error: error,
            stackTrace: stackTrace,
          );
        } else {
          BgmComments.logger.e(
            'Comments request failed after $retryCount attempts for '
            '$rewrittenURL',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    }

    if (lastError is CommentsError) throw lastError;
    throw CommentsError.requestFailed(lastError?.toString() ?? '未知错误');
  }
}
