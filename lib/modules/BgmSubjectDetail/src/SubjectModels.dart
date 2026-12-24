// BgmSubjectDetail
// Response models for GET /v0/subjects/{subject_id}.
// Field definitions follow https://bangumi.github.io/api/#/条目/getSubjectById and the `Subject` schema.

/// Cover image URLs of a subject (schema `Images`).
class SubjectImages {
  final String large;
  final String common;
  final String medium;
  final String small;
  final String grid;

  const SubjectImages({
    required this.large,
    required this.common,
    required this.medium,
    required this.small,
    required this.grid,
  });

  factory SubjectImages.fromJson(Map<String, dynamic> json) {
    return SubjectImages(
      large: _expectString(json, 'large'),
      common: _expectString(json, 'common'),
      medium: _expectString(json, 'medium'),
      small: _expectString(json, 'small'),
      grid: _expectString(json, 'grid'),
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
        other is SubjectImages &&
            other.large == large &&
            other.common == common &&
            other.medium == medium &&
            other.small == small &&
            other.grid == grid;
  }

  @override
  int get hashCode => Object.hash(large, common, medium, small, grid);
}

/// Rating detail of a subject.
class SubjectRating {
  /// Ranking position among all subjects.
  final int rank;

  /// Total number of ratings.
  final int total;

  /// Number of votes per score, keyed by `"1"` through `"10"`.
  final Map<String, int> count;

  /// Average score.
  final double score;

  const SubjectRating({
    required this.rank,
    required this.total,
    required this.count,
    required this.score,
  });

  factory SubjectRating.fromJson(Map<String, dynamic> json) {
    final rawCount = json['count'];
    if (rawCount is! Map) {
      throw const FormatException('Expected "count" to be a JSON object.');
    }
    final parsedCount = <String, int>{};
    for (final entry in rawCount.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! num) {
        throw const FormatException(
          'Expected "count" entries to map String keys to numeric values.',
        );
      }
      parsedCount[key] = value.toInt();
    }

    return SubjectRating(
      rank: _expectInt(json, 'rank'),
      total: _expectInt(json, 'total'),
      count: Map<String, int>.unmodifiable(parsedCount),
      score: _expectDouble(json, 'score'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'rank': rank,
    'total': total,
    'count': Map<String, int>.from(count),
    'score': score,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectRating &&
            other.rank == rank &&
            other.total == total &&
            _mapEquals(other.count, count) &&
            other.score == score;
  }

  @override
  int get hashCode => Object.hash(rank, total, _mapHash(count), score);
}

/// Collection counts of a subject.
class SubjectCollection {
  final int wish;
  final int collect;
  final int doing;
  final int onHold;
  final int dropped;

  const SubjectCollection({
    required this.wish,
    required this.collect,
    required this.doing,
    required this.onHold,
    required this.dropped,
  });

  factory SubjectCollection.fromJson(Map<String, dynamic> json) {
    return SubjectCollection(
      wish: _expectInt(json, 'wish'),
      collect: _expectInt(json, 'collect'),
      doing: _expectInt(json, 'doing'),
      onHold: _expectInt(json, 'on_hold'),
      dropped: _expectInt(json, 'dropped'),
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
        other is SubjectCollection &&
            other.wish == wish &&
            other.collect == collect &&
            other.doing == doing &&
            other.onHold == onHold &&
            other.dropped == dropped;
  }

  @override
  int get hashCode => Object.hash(wish, collect, doing, onHold, dropped);
}

/// A wiki tag maintained by Bangumi wiki editors (schema `SubjectTags` item).
class SubjectTag {
  final String name;

  /// Number of users who tagged this subject with this tag.
  final int count;

  /// Total usage count of this tag across all subjects.
  final int totalCount;

  const SubjectTag({
    required this.name,
    required this.count,
    required this.totalCount,
  });

  factory SubjectTag.fromJson(Map<String, dynamic> json) {
    return SubjectTag(
      name: _expectString(json, 'name'),
      count: _expectInt(json, 'count'),
      totalCount: _expectInt(json, 'total_count'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'count': count,
    'total_count': totalCount,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectTag &&
            other.name == name &&
            other.count == count &&
            other.totalCount == totalCount;
  }

  @override
  int get hashCode => Object.hash(name, count, totalCount);
}

/// A labelled value inside an infobox array entry.
class SubjectInfoboxKeyValue {
  final String key;
  final String value;

  const SubjectInfoboxKeyValue({required this.key, required this.value});

  factory SubjectInfoboxKeyValue.fromJson(Map<String, dynamic> json) {
    return SubjectInfoboxKeyValue(
      key: _expectString(json, 'k'),
      value: _expectString(json, 'v'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{'k': key, 'v': value};

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectInfoboxKeyValue &&
            other.key == key &&
            other.value == value;
  }

  @override
  int get hashCode => Object.hash(key, value);
}

/// An unlabelled value inside an infobox array entry.
class SubjectInfoboxValueItem {
  final String value;

  const SubjectInfoboxValueItem({required this.value});

  factory SubjectInfoboxValueItem.fromJson(Map<String, dynamic> json) {
    return SubjectInfoboxValueItem(value: _expectString(json, 'v'));
  }

  Map<String, dynamic> toJson() => <String, dynamic>{'v': value};

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectInfoboxValueItem && other.value == value;
  }

  @override
  int get hashCode => value.hashCode;
}

/// Value union for one item of the subject infobox (schema `WikiV0` item).
sealed class SubjectInfoboxValue {
  const SubjectInfoboxValue();

  const factory SubjectInfoboxValue.string(String value) =
      SubjectInfoboxStringValue;

  const factory SubjectInfoboxValue.keyValues(
    List<SubjectInfoboxKeyValue> items,
  ) = SubjectInfoboxKeyValuesValue;

  const factory SubjectInfoboxValue.values(
    List<SubjectInfoboxValueItem> items,
  ) = SubjectInfoboxValuesValue;

  factory SubjectInfoboxValue.fromJson(Object? json) {
    if (json is String) {
      return SubjectInfoboxValue.string(json);
    }
    if (json is List) {
      // Match Swift decoding order: try labelled `{k, v}` list first, then
      // fall back to unlabelled `{v}` items (which also preserves mixed lists).
      try {
        final keyValues = json
            .map(
              (item) =>
                  SubjectInfoboxKeyValue.fromJson(_expectMap(item, 'value[]')),
            )
            .toList(growable: false);
        return SubjectInfoboxValue.keyValues(
          List<SubjectInfoboxKeyValue>.unmodifiable(keyValues),
        );
      } on FormatException {
        final values = json
            .map(
              (item) =>
                  SubjectInfoboxValueItem.fromJson(_expectMap(item, 'value[]')),
            )
            .toList(growable: false);
        return SubjectInfoboxValue.values(
          List<SubjectInfoboxValueItem>.unmodifiable(values),
        );
      }
    }
    throw const FormatException(
      'Expected a string or a list of infobox value items.',
    );
  }

  Object toJson();
}

final class SubjectInfoboxStringValue extends SubjectInfoboxValue {
  final String value;

  const SubjectInfoboxStringValue(this.value);

  @override
  Object toJson() => value;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectInfoboxStringValue && other.value == value;
  }

  @override
  int get hashCode => Object.hash(SubjectInfoboxStringValue, value);
}

final class SubjectInfoboxKeyValuesValue extends SubjectInfoboxValue {
  final List<SubjectInfoboxKeyValue> items;

  const SubjectInfoboxKeyValuesValue(this.items);

  @override
  Object toJson() => items.map((item) => item.toJson()).toList(growable: false);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectInfoboxKeyValuesValue &&
            _listEquals(other.items, items);
  }

  @override
  int get hashCode =>
      Object.hash(SubjectInfoboxKeyValuesValue, Object.hashAll(items));
}

final class SubjectInfoboxValuesValue extends SubjectInfoboxValue {
  final List<SubjectInfoboxValueItem> items;

  const SubjectInfoboxValuesValue(this.items);

  @override
  Object toJson() => items.map((item) => item.toJson()).toList(growable: false);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectInfoboxValuesValue && _listEquals(other.items, items);
  }

  @override
  int get hashCode =>
      Object.hash(SubjectInfoboxValuesValue, Object.hashAll(items));
}

/// One entry of the subject infobox (schema `WikiV0` item).
class SubjectInfoboxEntry {
  final String key;
  final SubjectInfoboxValue value;

  const SubjectInfoboxEntry({required this.key, required this.value});

  factory SubjectInfoboxEntry.fromJson(Map<String, dynamic> json) {
    return SubjectInfoboxEntry(
      key: _expectString(json, 'key'),
      value: SubjectInfoboxValue.fromJson(json['value']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'key': key,
    'value': value.toJson(),
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectInfoboxEntry &&
            other.key == key &&
            other.value == value;
  }

  @override
  int get hashCode => Object.hash(key, value);
}

/// Subject type: 1 book, 2 anime, 3 music, 4 game, 6 real. There is no `5`.
enum SubjectType {
  book(1),
  anime(2),
  music(3),
  game(4),
  real(6);

  const SubjectType(this.rawValue);

  final int rawValue;

  static SubjectType? fromRawValue(int value) => switch (value) {
    1 => SubjectType.book,
    2 => SubjectType.anime,
    3 => SubjectType.music,
    4 => SubjectType.game,
    6 => SubjectType.real,
    _ => null,
  };
}

/// Full subject detail returned by `GET /v0/subjects/{subject_id}` (schema
/// `Subject`).
class SubjectDetail {
  final int id;

  /// Raw subject type as returned by the API. Use [subjectType] for a typed
  /// value.
  final int type;

  final String name;
  final String nameCn;
  final String summary;

  /// Whether this is the main entry of a book series.
  final bool series;

  final bool nsfw;
  final bool locked;

  /// Air date in `YYYY-MM-DD` format; optional in practice.
  final String? date;

  /// Platform such as `TV`, `Web`; optional in practice.
  final String? platform;

  final SubjectImages images;

  /// Wiki infobox; optional in practice.
  final List<SubjectInfoboxEntry>? infobox;

  /// Number of volumes, parsed from the wiki for books.
  final int volumes;

  /// Number of episodes (for books: chapters), parsed from the wiki.
  final int eps;

  /// Number of episodes stored in the database.
  final int totalEpisodes;

  final SubjectRating rating;
  final SubjectCollection collection;

  /// Tags maintained by wiki editors.
  final List<String> metaTags;

  final List<SubjectTag> tags;

  const SubjectDetail({
    required this.id,
    required this.type,
    required this.name,
    required this.nameCn,
    required this.summary,
    required this.series,
    required this.nsfw,
    required this.locked,
    this.date,
    this.platform,
    required this.images,
    this.infobox,
    required this.volumes,
    required this.eps,
    required this.totalEpisodes,
    required this.rating,
    required this.collection,
    required this.metaTags,
    required this.tags,
  });

  factory SubjectDetail.fromJson(Map<String, dynamic> json) {
    final rawInfobox = json['infobox'];
    List<SubjectInfoboxEntry>? parsedInfobox;
    if (rawInfobox != null) {
      if (rawInfobox is! List) {
        throw const FormatException('Expected "infobox" to be a JSON array.');
      }
      parsedInfobox = List<SubjectInfoboxEntry>.unmodifiable(
        rawInfobox.map(
          (item) => SubjectInfoboxEntry.fromJson(_expectMap(item, 'infobox[]')),
        ),
      );
    }

    final rawMetaTags = json['meta_tags'];
    if (rawMetaTags is! List) {
      throw const FormatException('Expected "meta_tags" to be a JSON array.');
    }
    final parsedMetaTags = List<String>.unmodifiable(
      rawMetaTags.map((item) {
        if (item is String) {
          return item;
        }
        throw const FormatException('Expected "meta_tags" items to be String.');
      }),
    );

    final rawTags = json['tags'];
    if (rawTags is! List) {
      throw const FormatException('Expected "tags" to be a JSON array.');
    }
    final parsedTags = List<SubjectTag>.unmodifiable(
      rawTags.map((item) => SubjectTag.fromJson(_expectMap(item, 'tags[]'))),
    );

    return SubjectDetail(
      id: _expectInt(json, 'id'),
      type: _expectInt(json, 'type'),
      name: _expectString(json, 'name'),
      nameCn: _expectString(json, 'name_cn'),
      summary: _expectString(json, 'summary'),
      series: _expectBool(json, 'series'),
      nsfw: _expectBool(json, 'nsfw'),
      locked: _expectBool(json, 'locked'),
      date: _optionalString(json, 'date'),
      platform: _optionalString(json, 'platform'),
      images: SubjectImages.fromJson(_expectMap(json['images'], 'images')),
      infobox: parsedInfobox,
      volumes: _expectInt(json, 'volumes'),
      eps: _expectInt(json, 'eps'),
      totalEpisodes: _expectInt(json, 'total_episodes'),
      rating: SubjectRating.fromJson(_expectMap(json['rating'], 'rating')),
      collection: SubjectCollection.fromJson(
        _expectMap(json['collection'], 'collection'),
      ),
      metaTags: parsedMetaTags,
      tags: parsedTags,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'type': type,
    'name': name,
    'name_cn': nameCn,
    'summary': summary,
    'series': series,
    'nsfw': nsfw,
    'locked': locked,
    'date': date,
    'platform': platform,
    'images': images.toJson(),
    'infobox': infobox?.map((entry) => entry.toJson()).toList(growable: false),
    'volumes': volumes,
    'eps': eps,
    'total_episodes': totalEpisodes,
    'rating': rating.toJson(),
    'collection': collection.toJson(),
    'meta_tags': List<String>.from(metaTags),
    'tags': tags.map((tag) => tag.toJson()).toList(growable: false),
  };

  /// Typed subject type, or `null` for an unrecognized raw value.
  SubjectType? get subjectType => SubjectType.fromRawValue(type);

  /// Chinese title when available, otherwise the original title.
  String get displayTitle {
    final trimmed = nameCn.trim();
    return trimmed.isEmpty ? name : trimmed;
  }

  /// Preferred cover URL, preferring the largest variant and upgrading `http`
  /// to `https`.
  Uri? get preferredCoverURL {
    final candidates = <String>[
      images.large,
      images.medium,
      images.common,
      images.small,
      images.grid,
    ];
    for (final candidate in candidates) {
      final trimmed = candidate.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final parsed = Uri.tryParse(trimmed);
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

  /// Infobox entries keyed by their wiki key, with the first value used when
  /// keys repeat.
  Map<String, SubjectInfoboxValue> get infoboxByKey {
    final result = <String, SubjectInfoboxValue>{};
    for (final entry in infobox ?? const <SubjectInfoboxEntry>[]) {
      result.putIfAbsent(entry.key, () => entry.value);
    }
    return result;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectDetail &&
            other.id == id &&
            other.type == type &&
            other.name == name &&
            other.nameCn == nameCn &&
            other.summary == summary &&
            other.series == series &&
            other.nsfw == nsfw &&
            other.locked == locked &&
            other.date == date &&
            other.platform == platform &&
            other.images == images &&
            _nullableListEquals(other.infobox, infobox) &&
            other.volumes == volumes &&
            other.eps == eps &&
            other.totalEpisodes == totalEpisodes &&
            other.rating == rating &&
            other.collection == collection &&
            _listEquals(other.metaTags, metaTags) &&
            _listEquals(other.tags, tags);
  }

  @override
  int get hashCode => Object.hash(
    id,
    type,
    name,
    nameCn,
    summary,
    series,
    nsfw,
    locked,
    date,
    platform,
    images,
    infobox == null ? null : Object.hashAll(infobox!),
    volumes,
    eps,
    totalEpisodes,
    rating,
    collection,
    Object.hashAll(metaTags),
    Object.hashAll(tags),
  );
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

double _expectDouble(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is num) {
    return value.toDouble();
  }
  throw FormatException('Expected "$key" to be a number.');
}

bool _expectBool(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is bool) {
    return value;
  }
  throw FormatException('Expected "$key" to be a bool.');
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

bool _nullableListEquals<T>(List<T>? a, List<T>? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a == null || b == null) {
    return false;
  }
  return _listEquals(a, b);
}

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

int _mapHash<K, V>(Map<K, V> map) {
  final entries = map.entries.toList()
    ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
  return Object.hashAll(
    entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}
