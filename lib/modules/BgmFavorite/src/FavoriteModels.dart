// BgmFavorite
// Models for locally stored favorite records and UI display helpers.

import 'package:cupertino_ui/cupertino_ui.dart';

/// Collection state of a favorited subject, using the Bangumi collection categories.
enum FavoriteStatus {
  wish('wish', displayName: '想看', symbolName: 'bookmark.fill'),
  doing('doing', displayName: '在看', symbolName: 'play.circle.fill'),
  collect('collect', displayName: '看过', symbolName: 'checkmark.circle.fill'),
  onHold('on_hold', displayName: '搁置', symbolName: 'pause.circle.fill'),
  dropped('dropped', displayName: '抛弃', symbolName: 'xmark.circle.fill');

  const FavoriteStatus(
    this.rawValue, {
    required this.displayName,
    required this.symbolName,
  });

  /// Bangumi API / JSON serialization value.
  final String rawValue;

  /// Chinese label for display.
  final String displayName;

  /// SF Symbol name representing this collection state (shared with the iOS schema).
  final String symbolName;

  /// Semantic accent color used for status badges and controls.
  CupertinoDynamicColor get accentColor => switch (this) {
    FavoriteStatus.wish => CupertinoColors.systemPink,
    FavoriteStatus.doing => CupertinoColors.systemBlue,
    FavoriteStatus.collect => CupertinoColors.systemGreen,
    FavoriteStatus.onHold => CupertinoColors.systemOrange,
    FavoriteStatus.dropped => CupertinoColors.systemGrey,
  };

  /// Cupertino icon corresponding to [symbolName].
  IconData get icon => switch (this) {
    FavoriteStatus.wish => CupertinoIcons.bookmark_fill,
    FavoriteStatus.doing => CupertinoIcons.play_circle_fill,
    FavoriteStatus.collect => CupertinoIcons.checkmark_circle_fill,
    FavoriteStatus.onHold => CupertinoIcons.pause_circle_fill,
    FavoriteStatus.dropped => CupertinoIcons.xmark_circle_fill,
  };

  /// Serializes this status to its Bangumi raw string value.
  String toJson() => rawValue;

  /// Parses a Bangumi raw string value, or returns `null` if unrecognized.
  static FavoriteStatus? tryFromRawValue(String rawValue) {
    for (final status in FavoriteStatus.values) {
      if (status.rawValue == rawValue) {
        return status;
      }
    }
    return null;
  }

  /// Parses a Bangumi raw string value, throwing [FormatException] if unrecognized.
  static FavoriteStatus fromRawValue(String rawValue) {
    final status = tryFromRawValue(rawValue);
    if (status == null) {
      throw FormatException('Unknown FavoriteStatus raw value: $rawValue');
    }
    return status;
  }
}

/// Filter selection for the favorites list.
sealed class FavoriteFilter {
  const FavoriteFilter();

  const factory FavoriteFilter.all() = AllFavoriteFilter;
  const factory FavoriteFilter.status(FavoriteStatus status) =
      StatusFavoriteFilter;

  /// Ordered filter options shown in the favorites filter bar.
  static final List<FavoriteFilter> allFilters =
      List<FavoriteFilter>.unmodifiable(<FavoriteFilter>[
        const FavoriteFilter.all(),
        ...FavoriteStatus.values.map(FavoriteFilter.status),
      ]);

  /// Chinese label for display.
  String get displayName;

  /// Returns entries matching this filter, preserving their original order.
  List<FavoriteEntry> filter(List<FavoriteEntry> entries);
}

final class AllFavoriteFilter extends FavoriteFilter {
  const AllFavoriteFilter();

  @override
  String get displayName => '全部';

  @override
  List<FavoriteEntry> filter(List<FavoriteEntry> entries) =>
      List<FavoriteEntry>.of(entries);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is AllFavoriteFilter;

  @override
  int get hashCode => (AllFavoriteFilter).hashCode;

  @override
  String toString() => 'FavoriteFilter.all()';
}

final class StatusFavoriteFilter extends FavoriteFilter {
  final FavoriteStatus status;

  const StatusFavoriteFilter(this.status);

  @override
  String get displayName => status.displayName;

  @override
  List<FavoriteEntry> filter(List<FavoriteEntry> entries) =>
      entries.where((entry) => entry.status == status).toList(growable: false);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StatusFavoriteFilter && other.status == status;

  @override
  int get hashCode => Object.hash(StatusFavoriteFilter, status);

  @override
  String toString() => 'FavoriteFilter.status(${status.name})';
}

/// Optional subject display metadata resolved externally from `subjectID`.
class FavoriteSubjectMetadata {
  final String title;
  final Uri? coverURL;
  final String? airDate;
  final double? ratingScore;
  final int? ratingTotal;

  const FavoriteSubjectMetadata({
    required this.title,
    this.coverURL,
    this.airDate,
    this.ratingScore,
    this.ratingTotal,
  });

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FavoriteSubjectMetadata &&
            other.title == title &&
            other.coverURL == coverURL &&
            other.airDate == airDate &&
            other.ratingScore == ratingScore &&
            other.ratingTotal == ratingTotal;
  }

  @override
  int get hashCode =>
      Object.hash(title, coverURL, airDate, ratingScore, ratingTotal);
}

/// A locally stored favorite record.
///
/// Display metadata such as title and cover is intentionally not stored here;
/// consumers can resolve it from [subjectID] when needed.
class FavoriteEntry {
  /// Bangumi subject ID; used as the stable identity of a favorite.
  final int subjectID;
  final FavoriteStatus status;

  /// User score from 1 through 10, or `null` when not rated.
  final int? rating;
  final String? comment;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Stable identifier matching [subjectID].
  int get id => subjectID;

  FavoriteEntry({
    required this.subjectID,
    required this.status,
    this.rating,
    this.comment,
    required DateTime createdAt,
    required DateTime updatedAt,
  }) : createdAt = createdAt.toUtc(),
       updatedAt = updatedAt.toUtc();

  factory FavoriteEntry.fromJson(Map<String, dynamic> json) {
    final rawSubjectID = json['subject_id'];
    final rawStatus = json['status'];
    final rawRating = json['rating'];
    final rawComment = json['comment'];
    final rawCreatedAt = json['created_at'];
    final rawUpdatedAt = json['updated_at'];

    if (rawSubjectID is! int) {
      throw const FormatException('Expected "subject_id" to be an int.');
    }
    if (rawStatus is! String) {
      throw const FormatException('Expected "status" to be a String.');
    }
    if (rawRating != null && rawRating is! int) {
      throw const FormatException('Expected "rating" to be an int or null.');
    }
    if (rawComment != null && rawComment is! String) {
      throw const FormatException('Expected "comment" to be a String or null.');
    }
    if (rawCreatedAt is! String) {
      throw const FormatException(
        'Expected "created_at" to be an ISO-8601 String.',
      );
    }
    if (rawUpdatedAt is! String) {
      throw const FormatException(
        'Expected "updated_at" to be an ISO-8601 String.',
      );
    }

    return FavoriteEntry(
      subjectID: rawSubjectID,
      status: FavoriteStatus.fromRawValue(rawStatus),
      rating: rawRating as int?,
      comment: rawComment as String?,
      createdAt: DateTime.parse(rawCreatedAt).toUtc(),
      updatedAt: DateTime.parse(rawUpdatedAt).toUtc(),
    );
  }

  /// Serializes this entry with sorted snake_case keys matching the iOS schema.
  ///
  /// Timestamps use whole-second UTC ISO-8601 (`YYYY-MM-DDTHH:MM:SSZ`) without
  /// fractional seconds so Swift's `JSONDecoder.DateDecodingStrategy.iso8601`
  /// accepts exported files directly.
  Map<String, dynamic> toJson() => <String, dynamic>{
    if (comment != null) 'comment': comment,
    'created_at': _formatIso8601Utc(createdAt),
    if (rating != null) 'rating': rating,
    'status': status.rawValue,
    'subject_id': subjectID,
    'updated_at': _formatIso8601Utc(updatedAt),
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FavoriteEntry &&
            other.subjectID == subjectID &&
            other.status == status &&
            other.rating == rating &&
            other.comment == comment &&
            other.createdAt == createdAt &&
            other.updatedAt == updatedAt;
  }

  @override
  int get hashCode =>
      Object.hash(subjectID, status, rating, comment, createdAt, updatedAt);

  static String _formatIso8601Utc(DateTime value) {
    final utc = value.toUtc();
    final year = utc.year.toString().padLeft(4, '0');
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    final hour = utc.hour.toString().padLeft(2, '0');
    final minute = utc.minute.toString().padLeft(2, '0');
    final second = utc.second.toString().padLeft(2, '0');
    return '$year-$month-${day}T$hour:$minute:${second}Z';
  }
}
