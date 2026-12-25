// BgmFavorite
// Result summary returned when merging a batch of imported favorite entries.

/// Counts describing how a batch of imported entries was merged into the local store.
class FavoriteImportSummary {
  /// Entries added because the subject was not favorited locally.
  final int inserted;

  /// Local entries replaced because the imported entry was updated more recently.
  final int overwritten;

  /// Imported entries ignored because the local entry is at least as recent.
  final int keptLocal;

  const FavoriteImportSummary({
    required this.inserted,
    required this.overwritten,
    required this.keptLocal,
  });

  /// Whether the batch contained no entries at all.
  bool get isEmpty => inserted == 0 && overwritten == 0 && keptLocal == 0;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FavoriteImportSummary &&
            other.inserted == inserted &&
            other.overwritten == overwritten &&
            other.keptLocal == keptLocal;
  }

  @override
  int get hashCode => Object.hash(inserted, overwritten, keptLocal);

  @override
  String toString() =>
      'FavoriteImportSummary(inserted: $inserted, overwritten: $overwritten, keptLocal: $keptLocal)';
}
