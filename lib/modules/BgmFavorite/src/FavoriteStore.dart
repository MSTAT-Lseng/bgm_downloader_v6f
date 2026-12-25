// BgmFavorite
// Local, file-backed store for the user's favorites. No network access.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';

import 'BgmFavorite.dart';
import 'FavoriteImportSummary.dart';
import 'FavoriteModels.dart';
import 'FavoriteStoreError.dart';

/// Stores favorites as a JSON array in a single file under application support.
///
/// Operations are serialized through an internal async queue, so multiple
/// callers can safely share a store instance. Each operation reloads the file,
/// keeping separate instances consistent with each other.
///
/// Usage:
/// ```dart
/// final store = FavoriteStore();
/// await store.addOrUpdateFavorite(subjectID: 12, status: FavoriteStatus.doing);
/// final favorites = await store.listFavorites();
/// ```
class FavoriteStore {
  final File? _configuredFile;
  final DateTime Function() _now;

  File? _resolvedFile;
  Future<void> _queueTail = Future<void>.value();

  /// Creates a store backed by [file] (defaults to [resolveDefaultFile]).
  ///
  /// [now] provides timestamps for new or updated entries and can be injected
  /// for deterministic tests. The default clock returns UTC truncated to whole
  /// seconds so returned timestamps match their serialized ISO-8601 values.
  FavoriteStore({File? file, DateTime Function()? now})
    : _configuredFile = file,
      _now = now ?? _defaultNow;

  /// Resolves the default favorites backing file:
  /// `<applicationSupportDirectory>/BgmDownloader/favorites.json`.
  static Future<File> resolveDefaultFile() async {
    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } on MissingPluginException {
      base = Directory.systemTemp;
    } on PlatformException {
      base = Directory.systemTemp;
    }
    return File(
      '${base.path}${Platform.pathSeparator}BgmDownloader'
      '${Platform.pathSeparator}favorites.json',
    );
  }

  /// All favorites, most recently updated first.
  Future<List<FavoriteEntry>> listFavorites() => _enqueue(() async {
    final file = await _resolveFileLocked();
    final entries = await _loadEntries(file);
    entries.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return entries;
  });

  /// The favorite for [subjectID], or `null` when that subject is not favorited.
  Future<FavoriteEntry?> favorite(int subjectID) => _enqueue(() async {
    if (subjectID < 1) {
      throw FavoriteStoreError.invalidSubjectID(subjectID);
    }
    final file = await _resolveFileLocked();
    final entries = await _loadEntries(file);
    for (final entry in entries) {
      if (entry.subjectID == subjectID) {
        return entry;
      }
    }
    return null;
  });

  /// Adds a favorite, or replaces all mutable fields of an existing one while
  /// preserving its original [FavoriteEntry.createdAt].
  ///
  /// Returns the entry as stored, including its timestamps.
  Future<FavoriteEntry> addOrUpdateFavorite({
    required int subjectID,
    required FavoriteStatus status,
    int? rating,
    String? comment,
  }) => _enqueue(() async {
    if (subjectID < 1) {
      throw FavoriteStoreError.invalidSubjectID(subjectID);
    }
    if (rating != null && (rating < 1 || rating > 10)) {
      throw FavoriteStoreError.invalidRating(rating);
    }

    final file = await _resolveFileLocked();
    final entries = await _loadEntries(file);
    final timestamp = _now().toUtc();
    final index = entries.indexWhere((entry) => entry.subjectID == subjectID);
    final FavoriteEntry entry;

    if (index >= 0) {
      entry = FavoriteEntry(
        subjectID: subjectID,
        status: status,
        rating: rating,
        comment: comment,
        createdAt: entries[index].createdAt,
        updatedAt: timestamp,
      );
      entries[index] = entry;
    } else {
      entry = FavoriteEntry(
        subjectID: subjectID,
        status: status,
        rating: rating,
        comment: comment,
        createdAt: timestamp,
        updatedAt: timestamp,
      );
      entries.add(entry);
    }

    await _saveEntries(file, entries);
    BgmFavorite.logger.i(
      'Saved favorite subject $subjectID '
      '(status=${status.rawValue}, rating=${rating?.toString() ?? 'none'})',
    );
    return entry;
  });

  /// Removes the favorite for [subjectID].
  ///
  /// Returns `true` when an entry was removed, `false` when none existed.
  Future<bool> removeFavorite(int subjectID) => _enqueue(() async {
    if (subjectID < 1) {
      throw FavoriteStoreError.invalidSubjectID(subjectID);
    }

    final file = await _resolveFileLocked();
    final entries = await _loadEntries(file);
    final index = entries.indexWhere((entry) => entry.subjectID == subjectID);
    if (index < 0) {
      return false;
    }

    entries.removeAt(index);
    await _saveEntries(file, entries);
    BgmFavorite.logger.i('Removed favorite subject $subjectID');
    return true;
  });

  /// Merges a batch of imported entries into the store in a single atomic write.
  ///
  /// Rules:
  /// - A subject that is not favorited locally is inserted as-is.
  /// - An existing local entry is replaced only when the imported entry is
  ///   strictly newer (`updatedAt` is after the local one); otherwise the local
  ///   entry is kept.
  /// - Duplicate subject IDs inside [entries] collapse to the most recently
  ///   updated entry.
  ///
  /// The whole batch is validated before reading or writing disk, so an invalid
  /// entry aborts the import and leaves the stored collection untouched.
  Future<FavoriteImportSummary> importFavorites(
    List<FavoriteEntry> entries,
  ) => _enqueue(() async {
    final incoming = <int, FavoriteEntry>{};
    for (final entry in entries) {
      if (entry.subjectID < 1) {
        throw FavoriteStoreError.invalidSubjectID(entry.subjectID);
      }
      final rating = entry.rating;
      if (rating != null && (rating < 1 || rating > 10)) {
        throw FavoriteStoreError.invalidRating(rating);
      }
      final existing = incoming[entry.subjectID];
      if (existing != null && !entry.updatedAt.isAfter(existing.updatedAt)) {
        continue;
      }
      incoming[entry.subjectID] = entry;
    }

    final file = await _resolveFileLocked();
    final stored = await _loadEntries(file);
    var inserted = 0;
    var overwritten = 0;
    var keptLocal = 0;

    for (final entry in incoming.entries) {
      final index = stored.indexWhere((item) => item.subjectID == entry.key);
      if (index < 0) {
        stored.add(entry.value);
        inserted++;
        continue;
      }
      if (entry.value.updatedAt.isAfter(stored[index].updatedAt)) {
        stored[index] = entry.value;
        overwritten++;
      } else {
        keptLocal++;
      }
    }

    if (inserted + overwritten > 0) {
      await _saveEntries(file, stored);
    }
    BgmFavorite.logger.i(
      'Imported favorites: inserted=$inserted, overwritten=$overwritten, '
      'keptLocal=$keptLocal',
    );
    return FavoriteImportSummary(
      inserted: inserted,
      overwritten: overwritten,
      keptLocal: keptLocal,
    );
  });

  // MARK: - Persistence & serialization queue

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queueTail = _queueTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<File> _resolveFileLocked() async {
    final existing = _resolvedFile;
    if (existing != null) {
      return existing;
    }
    final resolved = _configuredFile ?? await resolveDefaultFile();
    _resolvedFile = resolved;
    return resolved;
  }

  Future<List<FavoriteEntry>> _loadEntries(File file) async {
    final bool exists;
    try {
      exists = await file.exists();
    } catch (error, stackTrace) {
      BgmFavorite.logger.e(
        'Failed to read favorites file at ${file.path}',
        error: error,
        stackTrace: stackTrace,
      );
      throw FavoriteStoreError.loadFailed(file, error.toString());
    }
    if (!exists) {
      return <FavoriteEntry>[];
    }

    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (error, stackTrace) {
      BgmFavorite.logger.e(
        'Failed to read favorites file at ${file.path}',
        error: error,
        stackTrace: stackTrace,
      );
      throw FavoriteStoreError.loadFailed(file, error.toString());
    }

    try {
      final raw = utf8.decode(bytes);
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const FormatException(
          'Expected favorites file root to be a JSON array.',
        );
      }
      return decoded
          .map((item) {
            if (item is Map<String, dynamic>) {
              return FavoriteEntry.fromJson(item);
            }
            if (item is Map) {
              return FavoriteEntry.fromJson(item.cast<String, dynamic>());
            }
            throw const FormatException(
              'Expected each favorite entry to be a JSON object.',
            );
          })
          .toList(growable: true);
    } catch (error, stackTrace) {
      BgmFavorite.logger.e(
        'Favorites file is corrupted at ${file.path}',
        error: error,
        stackTrace: stackTrace,
      );
      throw FavoriteStoreError.corruptedFile(file);
    }
  }

  Future<void> _saveEntries(File file, List<FavoriteEntry> entries) async {
    final String encoded;
    try {
      encoded = jsonEncode(
        entries.map((entry) => entry.toJson()).toList(growable: false),
      );
    } catch (error, stackTrace) {
      BgmFavorite.logger.e(
        'Failed to encode ${entries.length} favorite entries',
        error: error,
        stackTrace: stackTrace,
      );
      throw FavoriteStoreError.saveFailed(file, error.toString());
    }

    final tempFile = File('${file.path}.tmp');
    try {
      await file.parent.create(recursive: true);
      await tempFile.writeAsString(encoded, flush: true);
      await tempFile.rename(file.path);
      BgmFavorite.logger.v(
        'Persisted ${entries.length} favorite entries to disk',
      );
    } catch (error, stackTrace) {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {
        // Ignore cleanup failure and report the original write error.
      }
      BgmFavorite.logger.e(
        'Failed to write favorites file at ${file.path}',
        error: error,
        stackTrace: stackTrace,
      );
      throw FavoriteStoreError.saveFailed(file, error.toString());
    }
  }

  static DateTime _defaultNow() {
    final now = DateTime.now().toUtc();
    return DateTime.utc(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
      now.second,
    );
  }
}
