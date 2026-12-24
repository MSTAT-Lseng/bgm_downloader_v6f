// BgmURLRewrite
// JSON-serializable model for a single URL rewrite rule.

import 'dart:math' as math;

/// A single URL rewrite rule stored in match order.
class URLRewriteRule {
  static final math.Random _random = math.Random.secure();

  final String id;
  final String name;
  final String originalURLPattern;
  final String replacementURL;
  final int version;
  final bool isBuiltIn;
  final DateTime createdAt;

  URLRewriteRule({
    String? id,
    required this.name,
    required this.originalURLPattern,
    required this.replacementURL,
    this.version = 1,
    this.isBuiltIn = false,
    DateTime? createdAt,
  }) : id = id ?? generateId(),
       createdAt = (createdAt ?? DateTime.now()).toUtc();

  /// Generates a random RFC 4122 version 4 UUID string.
  static String generateId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  factory URLRewriteRule.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final name = json['name'];
    final originalURLPattern = json['original_url'];
    final rawReplacement = json['replacement_url'];
    final rawVersion = json['version'];
    final rawIsBuiltIn = json['is_built_in'];
    final rawCreatedAt = json['created_at'];

    if (name is! String ||
        originalURLPattern is! String ||
        rawVersion is! num) {
      throw const FormatException('Invalid URLRewriteRule JSON payload.');
    }
    if (rawId != null && rawId is! String) {
      throw const FormatException('Expected "id" to be a String.');
    }
    if (rawReplacement != null && rawReplacement is! String) {
      throw const FormatException('Expected "replacement_url" to be a String.');
    }
    if (rawIsBuiltIn != null && rawIsBuiltIn is! bool) {
      throw const FormatException('Expected "is_built_in" to be a bool.');
    }

    DateTime? createdAt;
    if (rawCreatedAt != null) {
      if (rawCreatedAt is! String) {
        throw const FormatException(
          'Expected "created_at" to be an ISO-8601 String.',
        );
      }
      createdAt = DateTime.parse(rawCreatedAt).toUtc();
    }

    return URLRewriteRule(
      id: rawId as String?,
      name: name,
      originalURLPattern: originalURLPattern,
      replacementURL: (rawReplacement as String?) ?? '',
      version: rawVersion.toInt(),
      isBuiltIn: (rawIsBuiltIn as bool?) ?? false,
      createdAt: createdAt,
    );
  }

  /// Serializes this rule using sorted snake_case keys matching the iOS schema.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'created_at': createdAt.toUtc().toIso8601String(),
    'id': id,
    'is_built_in': isBuiltIn,
    'name': name,
    'original_url': originalURLPattern,
    'replacement_url': replacementURL,
    'version': version,
  };

  URLRewriteRule copyWith({
    String? id,
    String? name,
    String? originalURLPattern,
    String? replacementURL,
    int? version,
    bool? isBuiltIn,
    DateTime? createdAt,
  }) {
    return URLRewriteRule(
      id: id ?? this.id,
      name: name ?? this.name,
      originalURLPattern: originalURLPattern ?? this.originalURLPattern,
      replacementURL: replacementURL ?? this.replacementURL,
      version: version ?? this.version,
      isBuiltIn: isBuiltIn ?? this.isBuiltIn,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is URLRewriteRule &&
            other.id == id &&
            other.name == name &&
            other.originalURLPattern == originalURLPattern &&
            other.replacementURL == replacementURL &&
            other.version == version &&
            other.isBuiltIn == isBuiltIn &&
            other.createdAt.toUtc().millisecondsSinceEpoch ==
                createdAt.toUtc().millisecondsSinceEpoch;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    originalURLPattern,
    replacementURL,
    version,
    isBuiltIn,
    createdAt.toUtc().millisecondsSinceEpoch,
  );
}
