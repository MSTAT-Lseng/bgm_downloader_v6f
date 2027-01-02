// BgmSubjectDetail
// Response models for GET /v0/subjects/{subject_id}/characters
// (getRelatedCharactersBySubjectId).

/// Image URLs shared by characters and actors (schema `PersonImages`).
class SubjectPersonImages {
  final String large;
  final String medium;
  final String small;
  final String grid;

  const SubjectPersonImages({
    required this.large,
    required this.medium,
    required this.small,
    required this.grid,
  });

  factory SubjectPersonImages.fromJson(Map<String, dynamic> json) {
    return SubjectPersonImages(
      large: _expectString(json, 'large'),
      medium: _expectString(json, 'medium'),
      small: _expectString(json, 'small'),
      grid: _expectString(json, 'grid'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'large': large,
    'medium': medium,
    'small': small,
    'grid': grid,
  };

  /// Preferred URL for compact avatars, upgrading `http` to `https`.
  Uri? get preferredAvatarURL =>
      _resolvePreferredURL(<String>[medium, large, grid, small]);

  /// Preferred URL for larger detail portraits, upgrading `http` to `https`.
  Uri? get preferredDetailImageURL =>
      _resolvePreferredURL(<String>[large, medium, grid, small]);

  static Uri? _resolvePreferredURL(List<String> candidates) {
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

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectPersonImages &&
            other.large == large &&
            other.medium == medium &&
            other.small == small &&
            other.grid == grid;
  }

  @override
  int get hashCode => Object.hash(large, medium, small, grid);
}

/// An actor credited for a character in this subject (schema `Person`).
class SubjectCharacterActor {
  final int id;
  final String name;

  /// Person type: 1 individual, 2 corporation, 3 association.
  final int type;
  final List<String> career;
  final SubjectPersonImages? images;
  final String shortSummary;
  final bool locked;

  const SubjectCharacterActor({
    required this.id,
    required this.name,
    required this.type,
    required this.career,
    this.images,
    required this.shortSummary,
    required this.locked,
  });

  factory SubjectCharacterActor.fromJson(Map<String, dynamic> json) {
    final rawCareer = json['career'];
    if (rawCareer is! List) {
      throw const FormatException('Expected "career" to be a JSON array.');
    }
    final parsedCareer = List<String>.unmodifiable(
      rawCareer.map((item) {
        if (item is String) {
          return item;
        }
        throw const FormatException('Expected "career" items to be String.');
      }),
    );

    final rawImages = json['images'];
    return SubjectCharacterActor(
      id: _expectInt(json, 'id'),
      name: _expectString(json, 'name'),
      type: _expectInt(json, 'type'),
      career: parsedCareer,
      images: rawImages == null
          ? null
          : SubjectPersonImages.fromJson(_expectMap(rawImages, 'images')),
      shortSummary: _expectString(json, 'short_summary'),
      locked: _expectBool(json, 'locked'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'type': type,
    'career': List<String>.from(career),
    'images': images?.toJson(),
    'short_summary': shortSummary,
    'locked': locked,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectCharacterActor &&
            other.id == id &&
            other.name == name &&
            other.type == type &&
            _listEquals(other.career, career) &&
            other.images == images &&
            other.shortSummary == shortSummary &&
            other.locked == locked;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    type,
    Object.hashAll(career),
    images,
    shortSummary,
    locked,
  );
}

/// A character and its role in a specific subject (schema `RelatedCharacter`).
class SubjectCharacter {
  final int id;
  final String name;
  final String summary;

  /// Character type: 1 character, 2 mechanic, 3 ship, 4 organization.
  final int type;
  final SubjectPersonImages? images;
  final String relation;
  final List<SubjectCharacterActor> actors;

  const SubjectCharacter({
    required this.id,
    required this.name,
    required this.summary,
    required this.type,
    this.images,
    required this.relation,
    this.actors = const <SubjectCharacterActor>[],
  });

  factory SubjectCharacter.fromJson(Map<String, dynamic> json) {
    final rawImages = json['images'];
    final rawActors = json['actors'];
    List<SubjectCharacterActor> parsedActors = const <SubjectCharacterActor>[];
    if (rawActors != null) {
      if (rawActors is! List) {
        throw const FormatException('Expected "actors" to be a JSON array.');
      }
      parsedActors = List<SubjectCharacterActor>.unmodifiable(
        rawActors.map(
          (item) =>
              SubjectCharacterActor.fromJson(_expectMap(item, 'actors[]')),
        ),
      );
    }

    return SubjectCharacter(
      id: _expectInt(json, 'id'),
      name: _expectString(json, 'name'),
      summary: _expectString(json, 'summary'),
      type: _expectInt(json, 'type'),
      images: rawImages == null
          ? null
          : SubjectPersonImages.fromJson(_expectMap(rawImages, 'images')),
      relation: _expectString(json, 'relation'),
      actors: parsedActors,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'summary': summary,
    'type': type,
    'images': images?.toJson(),
    'relation': relation,
    'actors': actors.map((actor) => actor.toJson()).toList(growable: false),
  };

  /// Trimmed character name with a Chinese fallback when empty.
  String get displayName {
    final trimmed = name.trim();
    return trimmed.isEmpty ? '未知角色' : trimmed;
  }

  /// Trimmed role relation label (e.g. `"主角"`, `"配角"`).
  String get trimmedRelation => relation.trim();

  /// Non-empty trimmed display names of credited actors in API order.
  List<String> get actorDisplayNames => actors
      .map((actor) => actor.name.trim())
      .where((name) => name.isNotEmpty)
      .toList(growable: false);

  /// First credited actor's display name, if any.
  String? get primaryActorName {
    final names = actorDisplayNames;
    return names.isEmpty ? null : names.first;
  }

  /// Compact subtitle combining role relation and primary actor
  /// (e.g. `"主角 · 声优名"`).
  String get subtitleText {
    final role = trimmedRelation;
    final actor = primaryActorName ?? '';
    if (role.isNotEmpty && actor.isNotEmpty) {
      return '$role · $actor';
    }
    return role.isEmpty ? actor : role;
  }

  /// Summary with normalized line endings and trimmed surrounding whitespace.
  String get normalizedSummary =>
      summary.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

  /// Localized label for Bangumi's raw character `type` integer.
  String get characterTypeDisplayName => switch (type) {
    1 => '角色',
    2 => '机体',
    3 => '舰船',
    4 => '组织',
    _ => '其他',
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectCharacter &&
            other.id == id &&
            other.name == name &&
            other.summary == summary &&
            other.type == type &&
            other.images == images &&
            other.relation == relation &&
            _listEquals(other.actors, actors);
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    summary,
    type,
    images,
    relation,
    Object.hashAll(actors),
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

int _expectInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is num) {
    return value.toInt();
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
