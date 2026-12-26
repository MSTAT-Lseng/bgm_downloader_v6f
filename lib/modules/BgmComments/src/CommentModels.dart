// BgmComments
// Comment models, including the interest filter that maps to the `interest_type`
// query parameter on the comments page.

/// Interest filter used by Bangumi's subject comments page.
enum CommentInterestType {
  all('all', '全部'),
  wishes('wishes', '想看'),
  collections('collections', '看过'),
  doings('doings', '在看'),
  onHold('on_hold', '搁置'),
  dropped('dropped', '抛弃');

  const CommentInterestType(this.value, this.displayName);

  /// Value sent as the `interest_type` query parameter.
  final String value;

  /// Chinese label used by the eventual filter UI.
  final String displayName;
}

/// Pagination information extracted from the comments page.
class CommentPageInfo {
  final int page;
  final int totalPages;

  const CommentPageInfo({required this.page, required this.totalPages});

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CommentPageInfo &&
            other.page == page &&
            other.totalPages == totalPages;
  }

  @override
  int get hashCode => Object.hash(page, totalPages);
}

/// A single 吐槽 (short comment) on a Bangumi subject.
class BangumiComment {
  final int? commentID;
  final int subjectID;
  final String subjectTitle;
  final String username;
  final int? userID;
  final String userURL;
  final int? rating;
  final String? interestStatus;
  final String? postedAt;
  final String postedAtRaw;
  final String text;
  final int likes;
  final List<String> likeEmojis;
  final int page;

  BangumiComment({
    this.commentID,
    required this.subjectID,
    this.subjectTitle = '',
    required this.username,
    this.userID,
    this.userURL = '',
    this.rating,
    this.interestStatus,
    this.postedAt,
    this.postedAtRaw = '',
    required this.text,
    this.likes = 0,
    List<String> likeEmojis = const <String>[],
    this.page = 1,
  }) : likeEmojis = List<String>.unmodifiable(likeEmojis);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is BangumiComment &&
            other.commentID == commentID &&
            other.subjectID == subjectID &&
            other.subjectTitle == subjectTitle &&
            other.username == username &&
            other.userID == userID &&
            other.userURL == userURL &&
            other.rating == rating &&
            other.interestStatus == interestStatus &&
            other.postedAt == postedAt &&
            other.postedAtRaw == postedAtRaw &&
            other.text == text &&
            other.likes == likes &&
            _listEquals(other.likeEmojis, likeEmojis) &&
            other.page == page;
  }

  @override
  int get hashCode => Object.hash(
    commentID,
    subjectID,
    subjectTitle,
    username,
    userID,
    userURL,
    rating,
    interestStatus,
    postedAt,
    postedAtRaw,
    text,
    likes,
    Object.hashAll(likeEmojis),
    page,
  );
}

bool _listEquals(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}
