// BgmSubjectDetail
// Response models for GET /v0/episodes (operation getEpisodes, schemas Episode / Paged[Episode]).
// Field definitions follow https://bangumi.github.io/api/#/章节/getEpisodes and the OpenAPI v0 spec.

/// Chapter type (`EpType` in the API spec).
enum SubjectEpisodeType {
  /// 本篇 (main story).
  mainStory(0, shortTitle: '本篇', fullTitle: '本篇'),

  /// 特别篇 (special).
  special(1, shortTitle: 'SP', fullTitle: '特别篇'),

  /// OP.
  opening(2, shortTitle: 'OP', fullTitle: 'OP'),

  /// ED.
  ending(3, shortTitle: 'ED', fullTitle: 'ED'),

  /// 预告/宣传/广告 (preview / trailer / advertisement).
  preview(4, shortTitle: '预告', fullTitle: '预告'),

  /// MAD.
  mad(5, shortTitle: 'MAD', fullTitle: 'MAD'),

  /// 其他 (other).
  other(6, shortTitle: '其他', fullTitle: '其他');

  const SubjectEpisodeType(
    this.rawValue, {
    required this.shortTitle,
    required this.fullTitle,
  });

  final int rawValue;

  /// Short Chinese label for compact UI controls such as filter chips.
  final String shortTitle;

  /// Full Chinese label for detail views.
  final String fullTitle;

  static SubjectEpisodeType? fromRawValue(int value) => switch (value) {
    0 => SubjectEpisodeType.mainStory,
    1 => SubjectEpisodeType.special,
    2 => SubjectEpisodeType.opening,
    3 => SubjectEpisodeType.ending,
    4 => SubjectEpisodeType.preview,
    5 => SubjectEpisodeType.mad,
    6 => SubjectEpisodeType.other,
    _ => null,
  };
}

/// Broadcast status of an episode relative to a reference date.
enum SubjectEpisodeAirStatus {
  /// Already aired before the reference date.
  aired,

  /// Airing on the reference date.
  airingToday,

  /// Not yet aired, or air date is empty/unparseable.
  upcoming,
}

/// A single chapter returned by `GET /v0/episodes` (schema `Episode`).
class SubjectEpisode {
  final int id;

  /// Raw chapter type. Use [episodeType] for a typed value.
  final int type;

  final String name;
  final String nameCn;

  /// Sort order among chapters of the same type, and the episode number.
  final double sort;

  /// Episode number within the subject, starting at 1. Meaningless for
  /// non-main-story chapters.
  final double? ep;

  /// Air date string; may be empty.
  final String airdate;

  final int comment;

  /// Raw duration string as entered on the wiki; may be empty.
  final String duration;

  /// Chapter description; may be empty.
  final String desc;

  /// Disc number for music tracks.
  final int disc;

  /// Server-parsed duration in seconds; `0` when the server cannot parse it.
  final int? durationSeconds;

  /// Owning subject ID; not present in every response.
  final int? subjectID;

  const SubjectEpisode({
    required this.id,
    required this.type,
    required this.name,
    required this.nameCn,
    required this.sort,
    this.ep,
    required this.airdate,
    required this.comment,
    required this.duration,
    required this.desc,
    required this.disc,
    this.durationSeconds,
    this.subjectID,
  });

  factory SubjectEpisode.fromJson(Map<String, dynamic> json) {
    return SubjectEpisode(
      id: _expectInt(json, 'id'),
      type: _expectInt(json, 'type'),
      name: _expectString(json, 'name'),
      nameCn: _expectString(json, 'name_cn'),
      sort: _expectDouble(json, 'sort'),
      ep: _optionalDouble(json, 'ep'),
      airdate: _expectString(json, 'airdate'),
      comment: _expectInt(json, 'comment'),
      duration: _expectString(json, 'duration'),
      desc: _expectString(json, 'desc'),
      disc: _expectInt(json, 'disc'),
      durationSeconds: _optionalInt(json, 'duration_seconds'),
      subjectID: _optionalInt(json, 'subject_id'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'type': type,
    'name': name,
    'name_cn': nameCn,
    'sort': sort,
    'ep': ep,
    'airdate': airdate,
    'comment': comment,
    'duration': duration,
    'desc': desc,
    'disc': disc,
    'duration_seconds': durationSeconds,
    'subject_id': subjectID,
  };

  /// Typed chapter type, or `null` for an unrecognized raw value.
  SubjectEpisodeType? get episodeType => SubjectEpisodeType.fromRawValue(type);

  /// Formatted episode number derived from [sort], stripping redundant `.0`
  /// decimals.
  String get displayNumber => _formatEpisodeNumber(sort);

  /// Compact episode label used in titles and accessibility text (e.g.
  /// `第 6 话`, `SP 1`).
  String get episodeLabel {
    final known = episodeType;
    if (known == null || known == SubjectEpisodeType.mainStory) {
      return '第 $displayNumber 话';
    }
    return '${known.shortTitle} $displayNumber';
  }

  /// Chinese title when non-empty, otherwise the trimmed original title.
  String get displayTitle {
    final trimmedCn = nameCn.trim();
    if (trimmedCn.isNotEmpty) {
      return trimmedCn;
    }
    return name.trim();
  }

  /// Trimmed original title when both [nameCn] and [name] are non-empty and
  /// differ.
  String? get distinctOriginalTitle {
    final trimmedCn = nameCn.trim();
    final trimmedName = name.trim();
    if (trimmedCn.isEmpty || trimmedName.isEmpty || trimmedCn == trimmedName) {
      return null;
    }
    return trimmedName;
  }

  /// Display duration string, falling back to [durationSeconds] when raw
  /// [duration] is empty.
  String? get formattedDuration {
    final trimmed = duration.trim();
    if (trimmed.isNotEmpty) {
      return trimmed;
    }
    final seconds = durationSeconds;
    if (seconds == null || seconds <= 0) {
      return null;
    }
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainingSeconds = seconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = remainingSeconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }

  /// Normalized episode description with unified line endings and trimmed
  /// outer whitespace.
  String get normalizedDescription =>
      desc.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

  /// Broadcast status computed from [airdate] relative to [relativeTo].
  SubjectEpisodeAirStatus airStatus({DateTime? relativeTo}) {
    final trimmed = airdate.trim();
    if (trimmed.isEmpty) {
      return SubjectEpisodeAirStatus.upcoming;
    }

    final parts = trimmed.split('-');
    final today = relativeTo ?? DateTime.now();
    final todayYear = today.year;
    final todayMonth = today.month;
    final todayDay = today.day;

    switch (parts.length) {
      case 3:
        final year = int.tryParse(parts[0]);
        final month = int.tryParse(parts[1]);
        final day = int.tryParse(parts[2]);
        if (year == null ||
            month == null ||
            day == null ||
            !_isValidCalendarDate(year, month, day)) {
          return SubjectEpisodeAirStatus.upcoming;
        }
        final comparison = _compareDateParts(
          year,
          month,
          day,
          todayYear,
          todayMonth,
          todayDay,
        );
        if (comparison < 0) {
          return SubjectEpisodeAirStatus.aired;
        }
        if (comparison == 0) {
          return SubjectEpisodeAirStatus.airingToday;
        }
        return SubjectEpisodeAirStatus.upcoming;

      case 2:
        final year = int.tryParse(parts[0]);
        final month = int.tryParse(parts[1]);
        if (year == null || month == null || month < 1 || month > 12) {
          return SubjectEpisodeAirStatus.upcoming;
        }
        if (year < todayYear || (year == todayYear && month < todayMonth)) {
          return SubjectEpisodeAirStatus.aired;
        }
        return SubjectEpisodeAirStatus.upcoming;

      case 1:
        if (parts[0].length != 4) {
          return SubjectEpisodeAirStatus.upcoming;
        }
        final year = int.tryParse(parts[0]);
        if (year == null) {
          return SubjectEpisodeAirStatus.upcoming;
        }
        return year < todayYear
            ? SubjectEpisodeAirStatus.aired
            : SubjectEpisodeAirStatus.upcoming;

      default:
        return SubjectEpisodeAirStatus.upcoming;
    }
  }

  static bool _isValidCalendarDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) {
      return false;
    }
    final resolved = DateTime(year, month, day);
    return resolved.year == year &&
        resolved.month == month &&
        resolved.day == day;
  }

  static int _compareDateParts(int y1, int m1, int d1, int y2, int m2, int d2) {
    if (y1 != y2) {
      return y1.compareTo(y2);
    }
    if (m1 != m2) {
      return m1.compareTo(m2);
    }
    return d1.compareTo(d2);
  }

  static String _formatEpisodeNumber(double value) {
    if (!value.isFinite) {
      return '';
    }
    if (value.truncateToDouble() == value &&
        value >= -9007199254740992 &&
        value <= 9007199254740992) {
      return value.toInt().toString();
    }
    var formatted = value.toStringAsFixed(2);
    while (formatted.endsWith('0')) {
      formatted = formatted.substring(0, formatted.length - 1);
    }
    if (formatted.endsWith('.')) {
      formatted = formatted.substring(0, formatted.length - 1);
    }
    return formatted;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectEpisode &&
            other.id == id &&
            other.type == type &&
            other.name == name &&
            other.nameCn == nameCn &&
            other.sort == sort &&
            other.ep == ep &&
            other.airdate == airdate &&
            other.comment == comment &&
            other.duration == duration &&
            other.desc == desc &&
            other.disc == disc &&
            other.durationSeconds == durationSeconds &&
            other.subjectID == subjectID;
  }

  @override
  int get hashCode => Object.hash(
    id,
    type,
    name,
    nameCn,
    sort,
    ep,
    airdate,
    comment,
    duration,
    desc,
    disc,
    durationSeconds,
    subjectID,
  );
}

/// A paginated episode list (schema `Paged[Episode]`).
class SubjectEpisodePage {
  final int total;
  final int limit;
  final int offset;
  final List<SubjectEpisode> data;

  const SubjectEpisodePage({
    required this.total,
    required this.limit,
    required this.offset,
    required this.data,
  });

  factory SubjectEpisodePage.fromJson(Map<String, dynamic> json) {
    // The API documents defaults of 0 / 0 / 0 / [] for these fields; tolerate
    // omission.
    final rawData = json['data'];
    final parsedData = <SubjectEpisode>[];
    if (rawData != null) {
      if (rawData is! List) {
        throw const FormatException('Expected "data" to be a JSON array.');
      }
      for (final item in rawData) {
        if (item is Map<String, dynamic>) {
          parsedData.add(SubjectEpisode.fromJson(item));
        } else if (item is Map) {
          parsedData.add(SubjectEpisode.fromJson(item.cast<String, dynamic>()));
        } else {
          throw const FormatException(
            'Expected each episode entry to be a JSON object.',
          );
        }
      }
    }

    return SubjectEpisodePage(
      total: _optionalInt(json, 'total') ?? 0,
      limit: _optionalInt(json, 'limit') ?? 0,
      offset: _optionalInt(json, 'offset') ?? 0,
      data: List<SubjectEpisode>.unmodifiable(parsedData),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'total': total,
    'limit': limit,
    'offset': offset,
    'data': data.map((episode) => episode.toJson()).toList(growable: false),
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectEpisodePage &&
            other.total == total &&
            other.limit == limit &&
            other.offset == offset &&
            _listEquals(other.data, data);
  }

  @override
  int get hashCode => Object.hash(total, limit, offset, Object.hashAll(data));
}

String _expectString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is String) {
    return value;
  }
  throw FormatException('Expected "$key" to be a String.');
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

double _expectDouble(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is num) {
    return value.toDouble();
  }
  throw FormatException('Expected "$key" to be a number.');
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
