// BgmFavorite
// Errors raised by the local favorite store.

import 'dart:io';

/// Errors raised when validating, reading, decoding, or saving favorite records.
sealed class FavoriteStoreError implements Exception {
  const FavoriteStoreError();

  /// The subject ID was less than 1.
  const factory FavoriteStoreError.invalidSubjectID(int subjectID) =
      InvalidFavoriteSubjectIDError;

  /// The rating was outside the supported range of 1 through 10.
  const factory FavoriteStoreError.invalidRating(int rating) =
      InvalidFavoriteRatingError;

  /// The backing file existed but could not be read.
  const factory FavoriteStoreError.loadFailed(File file, String detail) =
      FavoriteLoadFailedError;

  /// The backing file did not contain a valid favorites list.
  const factory FavoriteStoreError.corruptedFile(File file) =
      CorruptedFavoritesFileError;

  /// The favorites list could not be encoded or written.
  const factory FavoriteStoreError.saveFailed(File file, String detail) =
      FavoriteSaveFailedError;

  /// Localized Chinese error description suitable for display.
  String get message;

  @override
  String toString() => message;
}

final class InvalidFavoriteSubjectIDError extends FavoriteStoreError {
  final int subjectID;

  const InvalidFavoriteSubjectIDError(this.subjectID);

  @override
  String get message => '无效的条目 ID：$subjectID';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InvalidFavoriteSubjectIDError && other.subjectID == subjectID;

  @override
  int get hashCode => Object.hash(InvalidFavoriteSubjectIDError, subjectID);
}

final class InvalidFavoriteRatingError extends FavoriteStoreError {
  final int rating;

  const InvalidFavoriteRatingError(this.rating);

  @override
  String get message => '无效的评分：$rating（有效范围为 1 到 10）';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InvalidFavoriteRatingError && other.rating == rating;

  @override
  int get hashCode => Object.hash(InvalidFavoriteRatingError, rating);
}

final class FavoriteLoadFailedError extends FavoriteStoreError {
  final File file;
  final String detail;

  const FavoriteLoadFailedError(this.file, this.detail);

  @override
  String get message => '读取收藏数据失败（${_fileName(file)}）：$detail';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FavoriteLoadFailedError &&
          other.file.path == file.path &&
          other.detail == detail;

  @override
  int get hashCode => Object.hash(FavoriteLoadFailedError, file.path, detail);
}

final class CorruptedFavoritesFileError extends FavoriteStoreError {
  final File file;

  const CorruptedFavoritesFileError(this.file);

  @override
  String get message => '收藏数据已损坏（${_fileName(file)}）';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CorruptedFavoritesFileError && other.file.path == file.path;

  @override
  int get hashCode => Object.hash(CorruptedFavoritesFileError, file.path);
}

final class FavoriteSaveFailedError extends FavoriteStoreError {
  final File file;
  final String detail;

  const FavoriteSaveFailedError(this.file, this.detail);

  @override
  String get message => '保存收藏数据失败（${_fileName(file)}）：$detail';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FavoriteSaveFailedError &&
          other.file.path == file.path &&
          other.detail == detail;

  @override
  int get hashCode => Object.hash(FavoriteSaveFailedError, file.path, detail);
}

String _fileName(File file) {
  final path = file.path;
  final slashIndex = path.lastIndexOf('/');
  final backslashIndex = path.lastIndexOf('\\');
  final separatorIndex = slashIndex > backslashIndex
      ? slashIndex
      : backslashIndex;
  return separatorIndex >= 0 ? path.substring(separatorIndex + 1) : path;
}
