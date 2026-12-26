// BgmComments
// Errors produced while fetching or parsing Bangumi comments.

/// Errors produced while fetching or parsing Bangumi comments.
sealed class CommentsError implements Exception {
  const CommentsError();

  const factory CommentsError.invalidSubjectID(int id) =
      InvalidCommentsSubjectIDError;
  const factory CommentsError.invalidURL() = InvalidCommentsURLError;
  const factory CommentsError.requestFailed(String message) =
      CommentsRequestFailedError;
  const factory CommentsError.unexpectedStatusCode(int statusCode) =
      CommentsUnexpectedStatusCodeError;
  const factory CommentsError.parseFailed(String message) =
      CommentsParseFailedError;
  const factory CommentsError.exhaustedRetries() =
      CommentsExhaustedRetriesError;

  String get message;

  @override
  String toString() => message;
}

final class InvalidCommentsSubjectIDError extends CommentsError {
  final int id;

  const InvalidCommentsSubjectIDError(this.id);

  @override
  String get message => '无效的番剧 ID：$id';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is InvalidCommentsSubjectIDError && other.id == id;
  }

  @override
  int get hashCode => Object.hash(InvalidCommentsSubjectIDError, id);
}

final class InvalidCommentsURLError extends CommentsError {
  const InvalidCommentsURLError();

  @override
  String get message => '无法构造评论页面地址';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is InvalidCommentsURLError;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class CommentsRequestFailedError extends CommentsError {
  final String detail;

  const CommentsRequestFailedError(this.detail);

  @override
  String get message => '获取评论失败：$detail';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CommentsRequestFailedError && other.detail == detail;
  }

  @override
  int get hashCode => Object.hash(CommentsRequestFailedError, detail);
}

final class CommentsUnexpectedStatusCodeError extends CommentsError {
  final int statusCode;

  const CommentsUnexpectedStatusCodeError(this.statusCode);

  @override
  String get message => '服务器返回了意外的状态码：$statusCode';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CommentsUnexpectedStatusCodeError &&
            other.statusCode == statusCode;
  }

  @override
  int get hashCode =>
      Object.hash(CommentsUnexpectedStatusCodeError, statusCode);
}

final class CommentsParseFailedError extends CommentsError {
  final String detail;

  const CommentsParseFailedError(this.detail);

  @override
  String get message => '解析评论失败：$detail';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CommentsParseFailedError && other.detail == detail;
  }

  @override
  int get hashCode => Object.hash(CommentsParseFailedError, detail);
}

final class CommentsExhaustedRetriesError extends CommentsError {
  const CommentsExhaustedRetriesError();

  @override
  String get message => '多次重试后仍未能获取评论页面';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is CommentsExhaustedRetriesError;

  @override
  int get hashCode => runtimeType.hashCode;
}
