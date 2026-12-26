// BgmComments
// HTML parser for the comments page, built on the `html` package.

import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'CommentModels.dart';

/// Paginated comment list together with its subject title.
class CommentPage {
  final String subjectTitle;
  final List<BangumiComment> comments;
  final CommentPageInfo pageInfo;

  CommentPage({
    required this.subjectTitle,
    required List<BangumiComment> comments,
    required this.pageInfo,
  }) : comments = List<BangumiComment>.unmodifiable(comments);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CommentPage &&
            other.subjectTitle == subjectTitle &&
            _listEquals(other.comments, comments) &&
            other.pageInfo == pageInfo;
  }

  @override
  int get hashCode =>
      Object.hash(subjectTitle, Object.hashAll(comments), pageInfo);
}

/// Pure HTML parser for the Bangumi subject comments page.
abstract final class CommentsParser {
  static final RegExp _timestampAbsolute = RegExp(
    r'^(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?$',
  );
  static final RegExp _timestampRelative = RegExp(
    r'(?:(\d+)\s*d\s*)?(?:(\d+)\s*h\s*)?(?:(\d+)\s*m\s*)?(?:(\d+)\s*s)?\s*ago',
    caseSensitive: false,
  );
  static final RegExp _likesDataPattern = RegExp(
    r'var\s+data_likes_list\s*=\s*(\{.*?\})\s*;',
    dotAll: true,
  );
  static final RegExp _commentIDPattern = RegExp(r'^likes_grid_(\d+)$');
  static final RegExp _starsPattern = RegExp(r'^stars(\d+)$');
  static final RegExp _paginationPattern = RegExp(
    r'\(\s*(\d+)\s*/\s*(\d+)\s*\)',
  );
  static final RegExp _pageLinkPattern = RegExp(r'[?&]page=(\d+)');

  /// Parses raw HTML for a single comments page.
  static CommentPage parse(
    String rawHTML, {
    required int subjectID,
    String baseURL = 'https://bgm.tv',
    int page = 1,
    DateTime? now,
  }) {
    final document = html_parser.parse(rawHTML);
    final subjectTitle = _parseSubjectTitle(document);
    final likesData = _parseLikesData(document);
    final pageInfo = _parsePageInfo(document, fallbackPage: page);
    final referenceNow = now ?? DateTime.now();
    final comments = <BangumiComment>[];

    for (final item in document.querySelectorAll('div.item')) {
      if (!item.attributes.containsKey('data-item-user')) {
        continue;
      }
      final comment = _parseComment(
        item,
        subjectID: subjectID,
        subjectTitle: subjectTitle,
        baseURL: baseURL,
        page: page,
        now: referenceNow,
        likesData: likesData,
      );
      if (comment != null) {
        comments.add(comment);
      }
    }

    return CommentPage(
      subjectTitle: subjectTitle,
      comments: comments,
      pageInfo: pageInfo,
    );
  }

  /// Parses a timestamp from the comments page.
  ///
  /// Relative values are resolved against [now]. Absolute values are treated
  /// as local site time and returned as `yyyy-MM-ddTHH:mm:ss`.
  static String? parseTimestamp(String raw, {DateTime? now}) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final absolute = _timestampAbsolute.firstMatch(text);
    if (absolute != null) {
      final year = _intGroup(absolute, 1);
      final month = _intGroup(absolute, 2);
      final day = _intGroup(absolute, 3);
      final hour = _intGroup(absolute, 4);
      final minute = _intGroup(absolute, 5);
      final second = _intGroup(absolute, 6) ?? 0;
      if ([year, month, day, hour, minute].any((value) => value == null)) {
        return null;
      }
      final date = DateTime(year!, month!, day!, hour!, minute!, second);
      if (date.year != year ||
          date.month != month ||
          date.day != day ||
          date.hour != hour ||
          date.minute != minute ||
          date.second != second) {
        return null;
      }
      return _isoString(date);
    }

    final reference = now ?? DateTime.now();
    if (text.toLowerCase() == 'just now' || text == '刚刚') {
      return _isoString(reference);
    }

    final relative = _timestampRelative.firstMatch(text);
    if (relative != null) {
      final duration = Duration(
        days: _intGroup(relative, 1) ?? 0,
        hours: _intGroup(relative, 2) ?? 0,
        minutes: _intGroup(relative, 3) ?? 0,
        seconds: _intGroup(relative, 4) ?? 0,
      );
      return _isoString(reference.subtract(duration));
    }
    return null;
  }

  static BangumiComment? _parseComment(
    Element item, {
    required int subjectID,
    required String subjectTitle,
    required String baseURL,
    required int page,
    required DateTime now,
    required Map<String, dynamic>? likesData,
  }) {
    final rawUserID = item.attributes['data-item-user'];
    final userID = int.tryParse(rawUserID?.trim() ?? '');
    final userLink = _findUserLink(item);
    if (userLink == null) return null;

    final username = _elementText(userLink).trim();
    if (username.isEmpty) return null;

    final userPath = userLink.attributes['href']?.trim() ?? '';
    final userURL = userPath.isEmpty
        ? ''
        : '${baseURL.trim().replaceFirst(RegExp(r'/+$'), '')}/'
              '${userPath.replaceFirst(RegExp(r'^/+'), '')}';

    int? rating;
    for (final element in item.querySelectorAll('.starlight')) {
      for (final token in element.classes) {
        final match = _starsPattern.firstMatch(token);
        if (match != null) {
          rating = int.tryParse(match.group(1)!);
          break;
        }
      }
      if (rating != null) break;
    }

    String? status;
    var timeRaw = '';
    for (final small in item.querySelectorAll('small.grey')) {
      final text = _elementText(small).trim();
      if (text.startsWith('@')) {
        if (timeRaw.isEmpty) {
          timeRaw = text.substring(1).trim();
        }
      } else if (text.isNotEmpty && status == null) {
        status = text;
      }
    }

    final body = item.querySelector('p.comment');
    final bodyText = body == null ? '' : _normalizeText(_textWithBreaks(body));

    int? commentID;
    Element? likesGrid;
    for (final candidate in item.querySelectorAll('div.likes_grid')) {
      final id = candidate.attributes['id'];
      final match = id == null ? null : _commentIDPattern.firstMatch(id);
      if (match != null) {
        commentID = int.tryParse(match.group(1)!);
        likesGrid = candidate;
        break;
      }
    }

    var likes = 0;
    var emojis = <String>[];
    final dataEntry = commentID == null || likesData == null
        ? null
        : likesData[commentID.toString()];
    if (dataEntry != null) {
      final uniqueEmojis = <String>{};
      for (final group in _likesGroups(dataEntry)) {
        likes += group.total;
        if (group.emoji.isNotEmpty) uniqueEmojis.add(group.emoji);
      }
      emojis = uniqueEmojis.toList()..sort();
    } else if (likesGrid != null) {
      for (final number in likesGrid.querySelectorAll('.num')) {
        likes += int.tryParse(_elementText(number).trim()) ?? 0;
      }
    }

    final cleanedTime = _cleanTime(timeRaw);
    return BangumiComment(
      commentID: commentID,
      subjectID: subjectID,
      subjectTitle: subjectTitle,
      username: username,
      userID: userID,
      userURL: userURL,
      rating: rating,
      interestStatus: status,
      postedAt: parseTimestamp(cleanedTime, now: now),
      postedAtRaw: timeRaw,
      text: bodyText,
      likes: likes,
      likeEmojis: emojis,
      page: page,
    );
  }

  static Element? _findUserLink(Element item) {
    for (final link in item.querySelectorAll('a.l')) {
      final href = link.attributes['href'] ?? '';
      if (href.startsWith('/user/')) return link;
    }
    return null;
  }

  static Map<String, dynamic>? _parseLikesData(Document document) {
    for (final script in document.querySelectorAll('script')) {
      final match = _likesDataPattern.firstMatch(script.text);
      if (match == null) continue;
      try {
        final decoded = jsonDecode(match.group(1)!);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return decoded.cast<String, dynamic>();
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  static Iterable<_LikeGroup> _likesGroups(Object? entry) sync* {
    final values = switch (entry) {
      Map map => map.values,
      List list => list,
      _ => const <Object?>[],
    };
    for (final value in values) {
      if (value is! Map) continue;
      final total = value['total'];
      final emoji = value['emoji'];
      yield _LikeGroup(
        total: total is num ? total.toInt() : int.tryParse('$total') ?? 0,
        emoji: emoji is String ? emoji : '',
      );
    }
  }

  static CommentPageInfo _parsePageInfo(
    Document document, {
    required int fallbackPage,
  }) {
    final edge = document.querySelector('span.p_edge');
    if (edge != null) {
      final match = _paginationPattern.firstMatch(_elementText(edge));
      if (match != null) {
        final current = int.tryParse(match.group(1)!);
        final total = int.tryParse(match.group(2)!);
        if (current != null && total != null) {
          return CommentPageInfo(
            page: current,
            totalPages: total < 1 ? 1 : total,
          );
        }
      }
    }

    var maxPage = 1;
    for (final link in document.querySelectorAll('a[href]')) {
      final href = link.attributes['href'] ?? '';
      final match = _pageLinkPattern.firstMatch(href);
      final value = match == null ? null : int.tryParse(match.group(1)!);
      if (value != null && value > maxPage) maxPage = value;
    }
    return CommentPageInfo(
      page: fallbackPage,
      totalPages: maxPage < 1 ? 1 : maxPage,
    );
  }

  static String _parseSubjectTitle(Document document) {
    final heading = document.querySelector('h1.nameSingle');
    if (heading == null) return '';
    final anchor = heading.querySelector('a');
    final title = _elementText(anchor ?? heading).trim();
    return title;
  }

  static String _elementText(Element element) => _textWithBreaks(element);

  static String _textWithBreaks(Node node) {
    if (node is Text) return node.data;
    if (node is Element && node.localName == 'br') return '\n';
    return node.nodes.map(_textWithBreaks).join();
  }

  static String _normalizeText(String text) {
    return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  static String _cleanTime(String text) {
    return text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  static int? _intGroup(RegExpMatch match, int group) {
    final value = match.group(group);
    return value == null ? null : int.tryParse(value);
  }

  static String _isoString(DateTime date) {
    final local = date.toLocal();
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${local.year.toString().padLeft(4, '0')}-'
        '${pad(local.month)}-${pad(local.day)}T'
        '${pad(local.hour)}:${pad(local.minute)}:${pad(local.second)}';
  }
}

class _LikeGroup {
  final int total;
  final String emoji;

  const _LikeGroup({required this.total, required this.emoji});
}

bool _listEquals<T>(List<T> left, List<T> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}
