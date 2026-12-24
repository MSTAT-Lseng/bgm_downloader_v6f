// BgmCalendar
// Response models for the daily broadcast endpoint (GET /calendar).
// Field definitions follow https://bangumi.github.io/api/#/条目/getCalendar and Legacy_SubjectSmall.

/// Broadcast weekday information.
class CalendarWeekday {
  /// English abbreviation, e.g. `Mon`.
  final String en;

  /// Chinese name, e.g. `星期一`.
  final String cn;

  /// Japanese name, e.g. `月耀日`.
  final String ja;

  /// Weekday number: 1 is Monday, 7 is Sunday.
  final int id;

  const CalendarWeekday({
    required this.en,
    required this.cn,
    required this.ja,
    required this.id,
  });

  factory CalendarWeekday.fromJson(Map<String, dynamic> json) {
    return CalendarWeekday(
      en: _expectString(json, 'en'),
      cn: _expectString(json, 'cn'),
      ja: _expectString(json, 'ja'),
      id: _expectInt(json, 'id'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'en': en,
    'cn': cn,
    'ja': ja,
    'id': id,
  };

  /// Chinese weekday title for display, falling back to a local mapping when
  /// [cn] is empty.
  String get displayTitle {
    final trimmed = cn.trim();
    if (trimmed.isNotEmpty) {
      return trimmed;
    }
    return switch (id) {
      1 => '星期一',
      2 => '星期二',
      3 => '星期三',
      4 => '星期四',
      5 => '星期五',
      6 => '星期六',
      7 => '星期日',
      _ => en,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CalendarWeekday &&
            other.en == en &&
            other.cn == cn &&
            other.ja == ja &&
            other.id == id;
  }

  @override
  int get hashCode => Object.hash(en, cn, ja, id);
}

/// Cover image URLs for a subject. This field may be `null` in the response.
class CalendarImages {
  final String? large;
  final String? common;
  final String? medium;
  final String? small;
  final String? grid;

  const CalendarImages({
    this.large,
    this.common,
    this.medium,
    this.small,
    this.grid,
  });

  factory CalendarImages.fromJson(Map<String, dynamic> json) {
    return CalendarImages(
      large: _optionalString(json, 'large'),
      common: _optionalString(json, 'common'),
      medium: _optionalString(json, 'medium'),
      small: _optionalString(json, 'small'),
      grid: _optionalString(json, 'grid'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'large': large,
    'common': common,
    'medium': medium,
    'small': small,
    'grid': grid,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CalendarImages &&
            other.large == large &&
            other.common == common &&
            other.medium == medium &&
            other.small == small &&
            other.grid == grid;
  }

  @override
  int get hashCode => Object.hash(large, common, medium, small, grid);
}

/// Rating information for a subject.
class CalendarRating {
  /// Total number of ratings.
  final int? total;

  /// Number of votes per score, keyed by `"1"` through `"10"`.
  final Map<String, int>? count;

  /// Average score.
  final double? score;

  const CalendarRating({this.total, this.count, this.score});

  factory CalendarRating.fromJson(Map<String, dynamic> json) {
    final rawCount = json['count'];
    Map<String, int>? parsedCount;
    if (rawCount != null) {
      if (rawCount is! Map) {
        throw const FormatException('Expected "count" to be a JSON object.');
      }
      final result = <String, int>{};
      for (final entry in rawCount.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! num) {
          throw const FormatException(
            'Expected "count" entries to map String keys to numeric values.',
          );
        }
        result[key] = value.toInt();
      }
      parsedCount = Map<String, int>.unmodifiable(result);
    }

    return CalendarRating(
      total: _optionalInt(json, 'total'),
      count: parsedCount,
      score: _optionalDouble(json, 'score'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'total': total,
    'count': count == null ? null : Map<String, int>.from(count!),
    'score': score,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CalendarRating &&
            other.total == total &&
            _mapEquals(other.count, count) &&
            other.score == score;
  }

  @override
  int get hashCode => Object.hash(total, _mapHash(count), score);
}

/// Collection counts for a subject. The API usually returns only a subset of
/// fields.
class CalendarCollection {
  /// Wishlisted.
  final int? wish;

  /// Completed.
  final int? collect;

  /// In progress.
  final int? doing;

  /// On hold.
  final int? onHold;

  /// Dropped.
  final int? dropped;

  const CalendarCollection({
    this.wish,
    this.collect,
    this.doing,
    this.onHold,
    this.dropped,
  });

  factory CalendarCollection.fromJson(Map<String, dynamic> json) {
    return CalendarCollection(
      wish: _optionalInt(json, 'wish'),
      collect: _optionalInt(json, 'collect'),
      doing: _optionalInt(json, 'doing'),
      onHold: _optionalInt(json, 'on_hold'),
      dropped: _optionalInt(json, 'dropped'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'wish': wish,
    'collect': collect,
    'doing': doing,
    'on_hold': onHold,
    'dropped': dropped,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CalendarCollection &&
            other.wish == wish &&
            other.collect == collect &&
            other.doing == doing &&
            other.onHold == onHold &&
            other.dropped == dropped;
  }

  @override
  int get hashCode => Object.hash(wish, collect, doing, onHold, dropped);
}

/// A subject in the daily broadcast schedule (corresponds to
/// `Legacy_SubjectSmall`).
class CalendarSubject {
  /// Subject ID.
  final int id;

  /// URL of the subject on bangumi.
  final String url;

  /// Subject type: 1 book, 2 anime, 3 music, 4 game, 6 real.
  final int type;

  /// Original title.
  final String name;

  /// Chinese title; may be an empty string.
  final String nameCn;

  /// Summary; may be an empty string.
  final String summary;

  /// First air date in `YYYY-MM-DD` format.
  final String airDate;

  /// Broadcast weekday: 1 is Monday, 7 is Sunday.
  final int airWeekday;

  /// Cover images; may be `null`.
  final CalendarImages? images;

  /// Number of episodes.
  final int? eps;

  /// Number of episodes (synonymous field returned by the API).
  final int? epsCount;

  /// Rating.
  final CalendarRating? rating;

  /// Ranking.
  final int? rank;

  /// Collection counts.
  final CalendarCollection? collection;

  const CalendarSubject({
    required this.id,
    required this.url,
    required this.type,
    required this.name,
    required this.nameCn,
    required this.summary,
    required this.airDate,
    required this.airWeekday,
    this.images,
    this.eps,
    this.epsCount,
    this.rating,
    this.rank,
    this.collection,
  });

  factory CalendarSubject.fromJson(Map<String, dynamic> json) {
    final rawImages = json['images'];
    final rawRating = json['rating'];
    final rawCollection = json['collection'];

    return CalendarSubject(
      id: _expectInt(json, 'id'),
      url: _expectString(json, 'url'),
      type: _expectInt(json, 'type'),
      name: _expectString(json, 'name'),
      nameCn: _optionalString(json, 'name_cn') ?? '',
      summary: _optionalString(json, 'summary') ?? '',
      airDate: _optionalString(json, 'air_date') ?? '',
      airWeekday: _expectInt(json, 'air_weekday'),
      images: rawImages == null
          ? null
          : CalendarImages.fromJson(_expectMap(rawImages, 'images')),
      eps: _optionalInt(json, 'eps'),
      epsCount: _optionalInt(json, 'eps_count'),
      rating: rawRating == null
          ? null
          : CalendarRating.fromJson(_expectMap(rawRating, 'rating')),
      rank: _optionalInt(json, 'rank'),
      collection: rawCollection == null
          ? null
          : CalendarCollection.fromJson(
              _expectMap(rawCollection, 'collection'),
            ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'url': url,
    'type': type,
    'name': name,
    'name_cn': nameCn,
    'summary': summary,
    'air_date': airDate,
    'air_weekday': airWeekday,
    'images': images?.toJson(),
    'eps': eps,
    'eps_count': epsCount,
    'rating': rating?.toJson(),
    'rank': rank,
    'collection': collection?.toJson(),
  };

  /// Chinese title when available, otherwise the original title.
  String get displayTitle {
    final trimmed = nameCn.trim();
    return trimmed.isEmpty ? name : trimmed;
  }

  /// Preferred cover image URL for card display, preferring the
  /// highest-resolution variant and upgrading `http` to `https` when needed.
  Uri? get preferredCoverURL {
    final candidates = <String?>[
      images?.large,
      images?.common,
      images?.medium,
      images?.small,
      images?.grid,
    ];

    for (final candidate in candidates) {
      final raw = candidate?.trim();
      if (raw == null || raw.isEmpty) {
        continue;
      }
      final parsed = Uri.tryParse(raw);
      if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
        continue;
      }
      if (parsed.scheme.toLowerCase() == 'http') {
        return parsed.replace(scheme: 'https');
      }
      return parsed;
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CalendarSubject &&
            other.id == id &&
            other.url == url &&
            other.type == type &&
            other.name == name &&
            other.nameCn == nameCn &&
            other.summary == summary &&
            other.airDate == airDate &&
            other.airWeekday == airWeekday &&
            other.images == images &&
            other.eps == eps &&
            other.epsCount == epsCount &&
            other.rating == rating &&
            other.rank == rank &&
            other.collection == collection;
  }

  @override
  int get hashCode => Object.hash(
    id,
    url,
    type,
    name,
    nameCn,
    summary,
    airDate,
    airWeekday,
    images,
    eps,
    epsCount,
    rating,
    rank,
    collection,
  );
}

/// Subjects for one weekday.
class CalendarDay {
  final CalendarWeekday weekday;
  final List<CalendarSubject> items;

  const CalendarDay({required this.weekday, required this.items});

  factory CalendarDay.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    if (rawItems is! List) {
      throw const FormatException('Expected "items" to be a JSON array.');
    }
    final parsedItems = rawItems
        .map((item) => CalendarSubject.fromJson(_expectMap(item, 'items[]')))
        .toList(growable: false);

    return CalendarDay(
      weekday: CalendarWeekday.fromJson(_expectMap(json['weekday'], 'weekday')),
      items: List<CalendarSubject>.unmodifiable(parsedItems),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'weekday': weekday.toJson(),
    'items': items.map((item) => item.toJson()).toList(growable: false),
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CalendarDay &&
            other.weekday == weekday &&
            _listEquals(other.items, items);
  }

  @override
  int get hashCode => Object.hash(weekday, Object.hashAll(items));
}

Map<String, dynamic> _expectMap(Object? value, String field) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.cast<String, dynamic>();
  }
  throw FormatException('Expected "$field" to be a JSON object.');
}

String _expectString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is String) {
    return value;
  }
  throw FormatException('Expected "$key" to be a String.');
}

String? _optionalString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is String) {
    return value;
  }
  throw FormatException('Expected "$key" to be a String or null.');
}

int _expectInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is num) {
    return value.toInt();
  }
  throw FormatException('Expected "$key" to be a number.');
}

int? _optionalInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is num) {
    return value.toInt();
  }
  throw FormatException('Expected "$key" to be a number or null.');
}

double? _optionalDouble(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is num) {
    return value.toDouble();
  }
  throw FormatException('Expected "$key" to be a number or null.');
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _mapEquals<K, V>(Map<K, V>? a, Map<K, V>? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a == null || b == null || a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

int _mapHash<K, V>(Map<K, V>? map) {
  if (map == null) {
    return 0;
  }
  final entries = map.entries.toList()
    ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
  return Object.hashAll(
    entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}
