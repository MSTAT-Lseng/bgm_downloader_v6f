// BgmSearch
// Response models for POST /v0/search/subjects.

import 'package:flutter/foundation.dart' show listEquals, mapEquals;

/// Individual cover variants can be absent.
class SearchImages {
  final String? large;
  final String? common;
  final String? medium;
  final String? small;
  final String? grid;

  const SearchImages({
    this.large,
    this.common,
    this.medium,
    this.small,
    this.grid,
  });

  factory SearchImages.fromJson(Map<String, dynamic> json) => SearchImages(
    large: _field<String?>(json, 'large'),
    common: _field<String?>(json, 'common'),
    medium: _field<String?>(json, 'medium'),
    small: _field<String?>(json, 'small'),
    grid: _field<String?>(json, 'grid'),
  );

  Map<String, dynamic> toJson() => {
    'large': large,
    'common': common,
    'medium': medium,
    'small': small,
    'grid': grid,
  };

  @override
  bool operator ==(Object other) =>
      other is SearchImages &&
      other.large == large &&
      other.common == common &&
      other.medium == medium &&
      other.small == small &&
      other.grid == grid;

  @override
  int get hashCode => Object.hash(large, common, medium, small, grid);
}

class SearchRating {
  final int? rank;
  final int? total;

  /// Vote counts keyed by score, from "1" to "10".
  final Map<String, int>? count;
  final double? score;

  const SearchRating({this.rank, this.total, this.count, this.score});

  factory SearchRating.fromJson(Map<String, dynamic> json) {
    final counts = _field<Map<String, dynamic>?>(json, 'count');
    return SearchRating(
      rank: _field<int?>(json, 'rank'),
      total: _field<int?>(json, 'total'),
      count: counts == null
          ? null
          : Map<String, int>.unmodifiable({
              for (final key in counts.keys) key: _field<int>(counts, key),
            }),
      score: _field<num?>(json, 'score')?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
    'rank': rank,
    'total': total,
    'count': count,
    'score': score,
  };

  @override
  bool operator ==(Object other) =>
      other is SearchRating &&
      other.rank == rank &&
      other.total == total &&
      mapEquals(other.count, count) &&
      other.score == score;

  @override
  int get hashCode => Object.hash(
    rank,
    total,
    count == null
        ? null
        : Object.hashAllUnordered(count!.entries.map((e) => (e.key, e.value))),
    score,
  );
}

/// The search result fields needed for a row and a subject detail preview.
class SearchSubject {
  final int id;
  final String name;
  final String? nameCn;
  final String? date;
  final SearchImages? images;
  final SearchRating? rating;

  const SearchSubject({
    required this.id,
    required this.name,
    this.nameCn,
    this.date,
    this.images,
    this.rating,
  });

  factory SearchSubject.fromJson(Map<String, dynamic> json) {
    final images = _field<Map<String, dynamic>?>(json, 'images');
    final rating = _field<Map<String, dynamic>?>(json, 'rating');
    return SearchSubject(
      id: _field<int>(json, 'id'),
      name: _field<String>(json, 'name'),
      nameCn: _field<String?>(json, 'name_cn'),
      date: _field<String?>(json, 'date'),
      images: images == null ? null : SearchImages.fromJson(images),
      rating: rating == null ? null : SearchRating.fromJson(rating),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'name_cn': nameCn,
    'date': date,
    'images': images?.toJson(),
    'rating': rating?.toJson(),
  };

  String get displayTitle {
    final title = nameCn?.trim() ?? '';
    return title.isEmpty ? name : title;
  }

  /// Select the largest usable cover and upgrade cleartext URLs for Android.
  Uri? get preferredCoverURL {
    final covers = images;
    if (covers == null) return null;
    for (final candidate in [
      covers.large,
      covers.common,
      covers.medium,
      covers.small,
      covers.grid,
    ]) {
      final raw = candidate?.trim();
      if (raw == null || raw.isEmpty) continue;
      final url = Uri.tryParse(raw);
      if (url == null || url.host.isEmpty) continue;
      final scheme = url.scheme.toLowerCase();
      if (scheme == 'http') return url.replace(scheme: 'https');
      if (scheme == 'https') return url;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is SearchSubject &&
      other.id == id &&
      other.name == name &&
      other.nameCn == nameCn &&
      other.date == date &&
      other.images == images &&
      other.rating == rating;

  @override
  int get hashCode => Object.hash(id, name, nameCn, date, images, rating);
}

/// One page, including the pagination values returned by the server.
class SearchSubjectPage {
  final List<SearchSubject> data;
  final int total;
  final int limit;
  final int offset;

  const SearchSubjectPage({
    required this.data,
    required this.total,
    required this.limit,
    required this.offset,
  });

  factory SearchSubjectPage.fromJson(Map<String, dynamic> json) {
    final data = _field<List<dynamic>>(json, 'data');
    return SearchSubjectPage(
      data: List<SearchSubject>.unmodifiable(
        data.map((item) {
          if (item is! Map<String, dynamic>) {
            throw const FormatException('Expected a search subject object.');
          }
          return SearchSubject.fromJson(item);
        }),
      ),
      total: _field<int>(json, 'total'),
      limit: _field<int>(json, 'limit'),
      offset: _field<int>(json, 'offset'),
    );
  }

  Map<String, dynamic> toJson() => {
    'data': data.map((item) => item.toJson()).toList(growable: false),
    'total': total,
    'limit': limit,
    'offset': offset,
  };

  @override
  bool operator ==(Object other) =>
      other is SearchSubjectPage &&
      other.total == total &&
      other.limit == limit &&
      other.offset == offset &&
      listEquals(other.data, data);

  @override
  int get hashCode => Object.hash(Object.hashAll(data), total, limit, offset);
}

T _field<T>(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is T) return value;
  throw FormatException('Expected "$key" to be of type $T.');
}
