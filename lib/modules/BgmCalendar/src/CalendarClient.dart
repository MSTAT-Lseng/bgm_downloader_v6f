// BgmCalendar
// Network client for the daily broadcast endpoint (GET /calendar).

import 'dart:convert';

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmCalendar.dart';
import 'CalendarModels.dart';

/// Reasons a calendar request can fail.
sealed class CalendarClientError implements Exception {
  const CalendarClientError();

  /// The server returned an HTTP status other than 200.
  const factory CalendarClientError.unexpectedStatusCode(int statusCode) =
      UnexpectedStatusCodeError;

  /// The response did not contain a valid HTTP status or body.
  const factory CalendarClientError.invalidResponse() =
      InvalidCalendarResponseError;

  /// Localized Chinese error description suitable for display.
  String get message;

  @override
  String toString() => message;
}

/// Returned when the server responds with an HTTP status code other than 200.
final class UnexpectedStatusCodeError extends CalendarClientError {
  final int statusCode;

  const UnexpectedStatusCodeError(this.statusCode);

  @override
  String get message => '每日放送请求失败（HTTP $statusCode）';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is UnexpectedStatusCodeError && other.statusCode == statusCode;
  }

  @override
  int get hashCode => Object.hash(UnexpectedStatusCodeError, statusCode);
}

/// Returned when the response is not a valid HTTP response.
final class InvalidCalendarResponseError extends CalendarClientError {
  const InvalidCalendarResponseError();

  @override
  String get message => '每日放送请求返回了无效响应';

  @override
  bool operator ==(Object other) {
    return identical(this, other) || other is InvalidCalendarResponseError;
  }

  @override
  int get hashCode => (InvalidCalendarResponseError).hashCode;
}

/// Client for the daily broadcast endpoint.
class CalendarClient {
  /// Default server URL.
  static final Uri defaultBaseURL = Uri.parse('https://api.bgm.tv');

  /// Default User-Agent. The Bangumi API requires an app name and version;
  /// pass your own User-Agent with a developer identifier when distributing.
  static const String defaultUserAgent =
      'BgmDownloader/${BgmCalendar.version} (m20.bgm.downloader.v5; Android)';

  final Uri baseURL;
  final String userAgent;
  final Dio _dio;

  CalendarClient({Uri? baseURL, this.userAgent = defaultUserAgent, Dio? dio})
    : baseURL = baseURL ?? defaultBaseURL,
      _dio = dio ?? Dio();

  /// Fetches the daily broadcast data. The endpoint takes no parameters and
  /// requires no authentication.
  ///
  /// Returns subjects grouped by weekday, usually Monday through Sunday.
  Future<List<CalendarDay>> fetchCalendar({CancelToken? cancelToken}) async {
    final segments = <String>[
      ...baseURL.pathSegments.where((segment) => segment.isNotEmpty),
      'calendar',
    ];
    final endpointURL = baseURL.replace(pathSegments: segments);
    BgmCalendar.logger.v('Fetching broadcast calendar from $endpointURL');
    final rewrittenURL = URLRewriteCenter.rewrite(endpointURL);

    final Response<String> response;
    try {
      response = await _dio.getUri<String>(
        rewrittenURL,
        cancelToken: cancelToken,
        options: Options(
          headers: <String, String>{
            'User-Agent': userAgent,
            'Accept': 'application/json',
          },
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
    } catch (error, stackTrace) {
      if (!(error is DioException && error.type == DioExceptionType.cancel)) {
        BgmCalendar.logger.e(
          'Calendar network request failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
      rethrow;
    }

    final statusCode = response.statusCode;
    if (statusCode == null) {
      BgmCalendar.logger.e('Calendar request returned non-HTTP response');
      throw const CalendarClientError.invalidResponse();
    }
    if (statusCode != 200) {
      BgmCalendar.logger.e('Calendar request failed with HTTP $statusCode');
      throw CalendarClientError.unexpectedStatusCode(statusCode);
    }

    final rawBody = response.data;
    if (rawBody == null) {
      BgmCalendar.logger.e('Calendar request returned empty body');
      throw const CalendarClientError.invalidResponse();
    }

    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is! List) {
        throw const FormatException(
          'Expected calendar response root to be a JSON array.',
        );
      }
      final days = decoded
          .map((item) {
            if (item is Map<String, dynamic>) {
              return CalendarDay.fromJson(item);
            }
            if (item is Map) {
              return CalendarDay.fromJson(item.cast<String, dynamic>());
            }
            throw const FormatException(
              'Expected each calendar day entry to be a JSON object.',
            );
          })
          .toList(growable: false);
      final subjectCount = days.fold<int>(
        0,
        (total, day) => total + day.items.length,
      );
      BgmCalendar.logger.i(
        'Fetched calendar: ${days.length} days, $subjectCount subjects',
      );
      return List<CalendarDay>.unmodifiable(days);
    } catch (error, stackTrace) {
      final byteLength = utf8.encode(rawBody).length;
      BgmCalendar.logger.e(
        'Failed to decode calendar payload ($byteLength bytes)',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}
