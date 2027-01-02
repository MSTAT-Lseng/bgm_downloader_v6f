// BgmSubjectDetail
// Network client for GET /v0/subjects/{subject_id} and GET /v0/episodes.

import 'dart:convert';

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmSubjectDetail.dart';
import 'SubjectCharacterModels.dart';
import 'SubjectEpisodeModels.dart';
import 'SubjectModels.dart';

/// The `details` field of an API error response.
sealed class SubjectDetailAPIErrorDetails {
  const SubjectDetailAPIErrorDetails();

  const factory SubjectDetailAPIErrorDetails.message(String message) =
      SubjectDetailAPIErrorMessageDetails;

  const factory SubjectDetailAPIErrorDetails.object({
    String? error,
    String? path,
  }) = SubjectDetailAPIErrorObjectDetails;

  factory SubjectDetailAPIErrorDetails.fromJson(Object? json) {
    if (json is String) {
      return SubjectDetailAPIErrorDetails.message(json);
    }
    if (json is Map) {
      final map = json.cast<String, dynamic>();
      final error = map['error'];
      final path = map['path'];
      if ((error != null && error is! String) ||
          (path != null && path is! String)) {
        throw const FormatException(
          'Expected error object fields "error" and "path" to be String or null.',
        );
      }
      return SubjectDetailAPIErrorDetails.object(
        error: error as String?,
        path: path as String?,
      );
    }
    throw const FormatException('Expected a string or an error object.');
  }

  Object toJson();
}

final class SubjectDetailAPIErrorMessageDetails
    extends SubjectDetailAPIErrorDetails {
  final String message;

  const SubjectDetailAPIErrorMessageDetails(this.message);

  @override
  Object toJson() => message;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectDetailAPIErrorMessageDetails &&
            other.message == message;
  }

  @override
  int get hashCode => Object.hash(SubjectDetailAPIErrorMessageDetails, message);
}

final class SubjectDetailAPIErrorObjectDetails
    extends SubjectDetailAPIErrorDetails {
  final String? error;
  final String? path;

  const SubjectDetailAPIErrorObjectDetails({this.error, this.path});

  @override
  Object toJson() => <String, dynamic>{'error': error, 'path': path};

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectDetailAPIErrorObjectDetails &&
            other.error == error &&
            other.path == path;
  }

  @override
  int get hashCode =>
      Object.hash(SubjectDetailAPIErrorObjectDetails, error, path);
}

/// Error body returned by the API for 400/404 responses (schema `ErrorDetail`).
class SubjectDetailAPIError {
  final String title;
  final String description;

  /// Either a plain string or an object with `error` and `path` fields.
  final SubjectDetailAPIErrorDetails? details;

  const SubjectDetailAPIError({
    required this.title,
    required this.description,
    this.details,
  });

  factory SubjectDetailAPIError.fromJson(Map<String, dynamic> json) {
    final title = json['title'];
    final description = json['description'];
    if (title is! String || description is! String) {
      throw const FormatException('Invalid SubjectDetailAPIError JSON.');
    }
    final rawDetails = json['details'];
    return SubjectDetailAPIError(
      title: title,
      description: description,
      details: rawDetails == null
          ? null
          : SubjectDetailAPIErrorDetails.fromJson(rawDetails),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'description': description,
    'details': details?.toJson(),
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectDetailAPIError &&
            other.title == title &&
            other.description == description &&
            other.details == details;
  }

  @override
  int get hashCode => Object.hash(title, description, details);
}

/// Reasons a subject detail request can fail.
sealed class SubjectDetailClientError implements Exception {
  const SubjectDetailClientError();

  const factory SubjectDetailClientError.unexpectedStatusCode(int statusCode) =
      SubjectUnexpectedStatusCodeError;

  const factory SubjectDetailClientError.invalidResponse() =
      InvalidSubjectResponseError;

  const factory SubjectDetailClientError.invalidSubjectID(int id) =
      InvalidSubjectIDError;

  const factory SubjectDetailClientError.invalidLimit(int limit) =
      InvalidEpisodeLimitError;

  const factory SubjectDetailClientError.invalidOffset(int offset) =
      InvalidEpisodeOffsetError;

  const factory SubjectDetailClientError.invalidRequestURL() =
      InvalidSubjectRequestURLError;

  const factory SubjectDetailClientError.apiError({
    required int statusCode,
    required SubjectDetailAPIError error,
  }) = SubjectAPIResponseError;

  /// Localized Chinese error description suitable for display.
  String get message;

  @override
  String toString() => message;
}

final class SubjectUnexpectedStatusCodeError extends SubjectDetailClientError {
  final int statusCode;

  const SubjectUnexpectedStatusCodeError(this.statusCode);

  @override
  String get message => '番剧详情请求失败（HTTP $statusCode）';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectUnexpectedStatusCodeError &&
            other.statusCode == statusCode;
  }

  @override
  int get hashCode => Object.hash(SubjectUnexpectedStatusCodeError, statusCode);
}

final class InvalidSubjectResponseError extends SubjectDetailClientError {
  const InvalidSubjectResponseError();

  @override
  String get message => '番剧详情请求返回了无效响应';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is InvalidSubjectResponseError;

  @override
  int get hashCode => (InvalidSubjectResponseError).hashCode;
}

final class InvalidSubjectIDError extends SubjectDetailClientError {
  final int id;

  const InvalidSubjectIDError(this.id);

  @override
  String get message => '无效的条目 ID：$id';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is InvalidSubjectIDError && other.id == id;
  }

  @override
  int get hashCode => Object.hash(InvalidSubjectIDError, id);
}

final class InvalidEpisodeLimitError extends SubjectDetailClientError {
  final int limit;

  const InvalidEpisodeLimitError(this.limit);

  @override
  String get message => '无效的分页大小：$limit（须为 1–200）';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is InvalidEpisodeLimitError && other.limit == limit;
  }

  @override
  int get hashCode => Object.hash(InvalidEpisodeLimitError, limit);
}

final class InvalidEpisodeOffsetError extends SubjectDetailClientError {
  final int offset;

  const InvalidEpisodeOffsetError(this.offset);

  @override
  String get message => '无效的分页偏移：$offset';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is InvalidEpisodeOffsetError && other.offset == offset;
  }

  @override
  int get hashCode => Object.hash(InvalidEpisodeOffsetError, offset);
}

final class InvalidSubjectRequestURLError extends SubjectDetailClientError {
  const InvalidSubjectRequestURLError();

  @override
  String get message => '无法构造请求地址';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is InvalidSubjectRequestURLError;

  @override
  int get hashCode => (InvalidSubjectRequestURLError).hashCode;
}

final class SubjectAPIResponseError extends SubjectDetailClientError {
  final int statusCode;
  final SubjectDetailAPIError error;

  const SubjectAPIResponseError({
    required this.statusCode,
    required this.error,
  });

  @override
  String get message => '番剧详情请求失败（HTTP $statusCode）：${error.description}';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectAPIResponseError &&
            other.statusCode == statusCode &&
            other.error == error;
  }

  @override
  int get hashCode => Object.hash(SubjectAPIResponseError, statusCode, error);
}

/// Client for the Bangumi subject detail and episode endpoints.
class SubjectDetailClient {
  /// Default server URL.
  static final Uri defaultBaseURL = Uri.parse('https://api.bgm.tv');

  /// Default User-Agent. The Bangumi API requires an app name and version;
  /// pass your own User-Agent with a developer identifier when distributing.
  static const String defaultUserAgent =
      'BgmDownloader/${BgmSubjectDetail.version} (m20.bgm.downloader.v5; Android)';

  final Uri baseURL;
  final String userAgent;
  final String? accessToken;
  final Dio _dio;

  SubjectDetailClient({
    Uri? baseURL,
    this.userAgent = defaultUserAgent,
    this.accessToken,
    Dio? dio,
  }) : baseURL = baseURL ?? defaultBaseURL,
       _dio = dio ?? Dio();

  /// Fetches full details for a subject (`GET /v0/subjects/{id}`).
  Future<SubjectDetail> fetchSubject(int id, {CancelToken? cancelToken}) async {
    if (id < 1) {
      throw SubjectDetailClientError.invalidSubjectID(id);
    }

    final endpointURL = _appendPath(<String>['v0', 'subjects', '$id']);
    BgmSubjectDetail.logger.v('Fetching subject detail $id from $endpointURL');
    final rawBody = await _getJsonBody(
      endpointURL,
      cancelToken: cancelToken,
      networkErrorMessage: 'Subject $id detail network request failed',
      nonHttpErrorMessage:
          'Subject $id detail request returned non-HTTP response',
      httpErrorPrefix: 'Subject $id detail',
    );

    try {
      final decoded = _decodeObject(rawBody);
      final detail = SubjectDetail.fromJson(decoded);
      BgmSubjectDetail.logger.i(
        'Fetched subject detail $id: ${detail.displayTitle}',
      );
      return detail;
    } catch (error, stackTrace) {
      final byteLength = utf8.encode(rawBody).length;
      BgmSubjectDetail.logger.e(
        'Failed to decode subject $id detail ($byteLength bytes)',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// Fetches all characters and their credited actors in the order returned by
  /// Bangumi (`GET /v0/subjects/{subject_id}/characters`).
  Future<List<SubjectCharacter>> fetchCharacters(
    int subjectID, {
    CancelToken? cancelToken,
  }) async {
    if (subjectID < 1) {
      throw SubjectDetailClientError.invalidSubjectID(subjectID);
    }

    final endpointURL = _appendPath(<String>[
      'v0',
      'subjects',
      '$subjectID',
      'characters',
    ]);
    BgmSubjectDetail.logger.v('Fetching characters for subject $subjectID');
    final rawBody = await _getJsonBody(
      endpointURL,
      cancelToken: cancelToken,
      networkErrorMessage: 'Characters request failed for subject $subjectID',
      nonHttpErrorMessage:
          'Characters request returned non-HTTP response for subject $subjectID',
      httpErrorPrefix: 'Characters for subject $subjectID',
    );

    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is! List) {
        throw const FormatException(
          'Expected response root to be a JSON array.',
        );
      }
      final characters = List<SubjectCharacter>.unmodifiable(
        decoded.map((item) {
          if (item is Map<String, dynamic>) {
            return SubjectCharacter.fromJson(item);
          }
          if (item is Map) {
            return SubjectCharacter.fromJson(item.cast<String, dynamic>());
          }
          throw const FormatException(
            'Expected character array items to be JSON objects.',
          );
        }),
      );
      BgmSubjectDetail.logger.i(
        'Fetched ${characters.length} characters for subject $subjectID',
      );
      return characters;
    } catch (error, stackTrace) {
      final byteLength = utf8.encode(rawBody).length;
      BgmSubjectDetail.logger.e(
        'Failed to decode characters for subject $subjectID ($byteLength bytes)',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// Fetches a paginated chapter list for a subject (`GET /v0/episodes`).
  Future<SubjectEpisodePage> fetchEpisodes(
    int subjectID, {
    int? type,
    int limit = 100,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    if (subjectID < 1) {
      throw SubjectDetailClientError.invalidSubjectID(subjectID);
    }
    if (limit < 1 || limit > 200) {
      throw SubjectDetailClientError.invalidLimit(limit);
    }
    if (offset < 0) {
      throw SubjectDetailClientError.invalidOffset(offset);
    }

    final queryParameters = <String, String>{
      'subject_id': '$subjectID',
      'limit': '$limit',
      'offset': '$offset',
      if (type != null) 'type': '$type',
    };
    final endpointURL = _appendPath(const <String>[
      'v0',
      'episodes',
    ], queryParameters: queryParameters);

    BgmSubjectDetail.logger.v(
      'Fetching episodes for subject $subjectID (offset=$offset, limit=$limit)',
    );
    final rawBody = await _getJsonBody(
      endpointURL,
      cancelToken: cancelToken,
      networkErrorMessage: 'Episodes request failed for subject $subjectID',
      nonHttpErrorMessage:
          'Episodes request returned non-HTTP response for subject $subjectID',
      httpErrorPrefix: 'Episodes for subject $subjectID',
    );

    try {
      final decoded = _decodeObject(rawBody);
      final page = SubjectEpisodePage.fromJson(decoded);
      BgmSubjectDetail.logger.i(
        'Fetched ${page.data.length}/${page.total} episodes for subject $subjectID (offset=$offset)',
      );
      return page;
    } catch (error, stackTrace) {
      BgmSubjectDetail.logger.e(
        'Failed to decode episodes for subject $subjectID',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Uri _appendPath(
    List<String> extraSegments, {
    Map<String, String>? queryParameters,
  }) {
    final segments = <String>[
      ...baseURL.pathSegments.where((segment) => segment.isNotEmpty),
      ...extraSegments,
    ];
    return baseURL.replace(
      pathSegments: segments,
      queryParameters: queryParameters,
    );
  }

  Future<String> _getJsonBody(
    Uri endpointURL, {
    required CancelToken? cancelToken,
    required String networkErrorMessage,
    required String nonHttpErrorMessage,
    required String httpErrorPrefix,
  }) async {
    final rewrittenURL = URLRewriteCenter.rewrite(endpointURL);
    final headers = <String, String>{
      'User-Agent': userAgent,
      'Accept': 'application/json',
      if (accessToken != null && accessToken!.isNotEmpty)
        'Authorization': 'Bearer $accessToken',
    };

    final Response<String> response;
    try {
      response = await _dio.getUri<String>(
        rewrittenURL,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
    } catch (error, stackTrace) {
      if (!(error is DioException && error.type == DioExceptionType.cancel)) {
        BgmSubjectDetail.logger.e(
          networkErrorMessage,
          error: error,
          stackTrace: stackTrace,
        );
      }
      rethrow;
    }

    final statusCode = response.statusCode;
    if (statusCode == null) {
      BgmSubjectDetail.logger.e(nonHttpErrorMessage);
      throw const SubjectDetailClientError.invalidResponse();
    }

    final rawBody = response.data;
    if (statusCode != 200) {
      if ((statusCode == 400 || statusCode == 404) && rawBody != null) {
        final apiError = _tryParseAPIError(rawBody);
        if (apiError != null) {
          BgmSubjectDetail.logger.e(
            '$httpErrorPrefix API error HTTP $statusCode: ${apiError.description}',
          );
          throw SubjectDetailClientError.apiError(
            statusCode: statusCode,
            error: apiError,
          );
        }
      }
      BgmSubjectDetail.logger.e(
        '$httpErrorPrefix request failed with HTTP $statusCode',
      );
      throw SubjectDetailClientError.unexpectedStatusCode(statusCode);
    }

    if (rawBody == null) {
      BgmSubjectDetail.logger.e('$httpErrorPrefix request returned empty body');
      throw const SubjectDetailClientError.invalidResponse();
    }
    return rawBody;
  }

  static Map<String, dynamic> _decodeObject(String rawBody) {
    final decoded = jsonDecode(rawBody);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return decoded.cast<String, dynamic>();
    }
    throw const FormatException('Expected response root to be a JSON object.');
  }

  static SubjectDetailAPIError? _tryParseAPIError(String rawBody) {
    try {
      return SubjectDetailAPIError.fromJson(_decodeObject(rawBody));
    } on FormatException {
      return null;
    }
  }
}
