// BgmURLRewrite
// File-backed store and URLRewriting implementation.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmURLRewrite.dart';
import 'URLRewriteBuiltInRules.dart';
import 'URLRewriteEngine.dart';
import 'URLRewriteRule.dart';
import 'URLRewriteStoreError.dart';

/// Summary of importing a batch of URL rewrite rules.
class URLRewriteImportSummary {
  final int inserted;
  final int updated;
  final int skipped;
  final int invalid;

  const URLRewriteImportSummary({
    required this.inserted,
    required this.updated,
    required this.skipped,
    required this.invalid,
  });

  bool get didChange => inserted > 0 || updated > 0;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is URLRewriteImportSummary &&
            other.inserted == inserted &&
            other.updated == updated &&
            other.skipped == skipped &&
            other.invalid == invalid;
  }

  @override
  int get hashCode => Object.hash(inserted, updated, skipped, invalid);
}

/// Persistent store for URL rewrite rules.
///
/// The array order is the exact match priority order (index 0 is tried first).
/// Call [prepare] at app startup before mutating [shared] so disk storage is
/// initialized under `<applicationSupportDirectory>/BgmDownloader/url-rewrite-rules.json`.
class URLRewriteStore implements URLRewriting {
  static final URLRewriteStore shared = URLRewriteStore();

  final List<URLRewriteBuiltInRule> _builtInRules;
  final DateTime Function() _now;

  File? _file;
  bool _prepared = false;
  bool _disposed = false;

  List<URLRewriteRule> _rules = <URLRewriteRule>[];
  final Map<String, RegExp> _regexCache = <String, RegExp>{};
  final Set<String> _invalidPatterns = <String>{};

  final StreamController<void> _didChangeController =
      StreamController<void>.broadcast();

  URLRewriteStore({
    File? file,
    this._builtInRules = URLRewriteBuiltInRules.all,
    DateTime Function()? now,
  }) : _file = file,
       _now = now ?? DateTime.now {
    if (file != null) {
      _rules = _loadRules(file, _now);
      _prepared = true;
      _syncBuiltInRules(_builtInRules, persistChanges: true);
    } else {
      // Keep bundled rules active in memory even before prepare() resolves the
      // platform application-support path.
      _syncBuiltInRules(_builtInRules, persistChanges: false);
    }
  }

  /// Emits after every successful rule mutation or startup sync that changes
  /// the stored rule list.
  Stream<void> get onDidChange => _didChangeController.stream;

  /// Resolves the default JSON rules file path, loads persisted rules (backing
  /// up corrupt files), and synchronizes built-in rules. Idempotent.
  Future<void> prepare() async {
    if (_prepared) {
      return;
    }
    final file = _file ?? await _resolveDefaultFile();
    _file = file;
    _rules = _loadRules(file, _now);
    _prepared = true;
    final didChange = _syncBuiltInRules(_builtInRules, persistChanges: true);
    if (didChange) {
      _emitDidChange();
    }
  }

  /// Returns an immutable snapshot of stored rules in match priority order.
  List<URLRewriteRule> listRules() => List<URLRewriteRule>.unmodifiable(_rules);

  @override
  Uri rewrittenURL(Uri url) {
    final result = URLRewriteEngine.rewrite(
      url,
      rules: _rules,
      regexProvider: _compiledRegex,
    );
    if (result.url != url && result.rule != null) {
      BgmURLRewrite.logger.v(
        "Rewrote URL via rule '${result.rule!.name}': $url -> ${result.url}",
      );
    }
    return result.url;
  }

  /// Inserts a new user rule at index 0 (highest priority) and persists.
  URLRewriteRule addRule({
    required String name,
    required String originalURLPattern,
    required String replacementURL,
    required int version,
  }) {
    final trimmedName = name.trim();
    final trimmedPattern = originalURLPattern.trim();
    final trimmedReplacement = replacementURL.trim();

    _validateFields(
      name: trimmedName,
      pattern: trimmedPattern,
      version: version,
    );

    if (_rules.any((rule) => rule.name == trimmedName)) {
      throw URLRewriteStoreError.duplicateName(trimmedName);
    }

    final newRule = URLRewriteRule(
      name: trimmedName,
      originalURLPattern: trimmedPattern,
      replacementURL: trimmedReplacement,
      version: version,
      isBuiltIn: false,
      createdAt: _now(),
    );
    final updated = <URLRewriteRule>[newRule, ..._rules];
    _persist(updated);
    _rules = updated;
    _emitDidChange();
    return newRule;
  }

  /// Updates an existing rule in place. Built-in rules only allow editing
  /// [replacementURL].
  void updateRule({
    required String id,
    required String name,
    required String originalURLPattern,
    required String replacementURL,
    required int version,
  }) {
    final trimmedName = name.trim();
    final trimmedPattern = originalURLPattern.trim();
    final trimmedReplacement = replacementURL.trim();

    final index = _rules.indexWhere((rule) => rule.id == id);
    if (index == -1) {
      throw const URLRewriteStoreError.ruleNotFound();
    }

    final updated = List<URLRewriteRule>.of(_rules);
    final existing = updated[index];

    if (existing.isBuiltIn) {
      if (trimmedName != existing.name ||
          trimmedPattern != existing.originalURLPattern ||
          version != existing.version) {
        throw const URLRewriteStoreError.builtInRuleFieldLocked();
      }
      updated[index] = existing.copyWith(replacementURL: trimmedReplacement);
    } else {
      _validateFields(
        name: trimmedName,
        pattern: trimmedPattern,
        version: version,
      );
      final hasDuplicate = _rules.asMap().entries.any(
        (entry) => entry.key != index && entry.value.name == trimmedName,
      );
      if (hasDuplicate) {
        throw URLRewriteStoreError.duplicateName(trimmedName);
      }
      updated[index] = existing.copyWith(
        name: trimmedName,
        originalURLPattern: trimmedPattern,
        replacementURL: trimmedReplacement,
        version: version,
      );
    }

    _persist(updated);
    _rules = updated;
    _emitDidChange();
  }

  /// Deletes a user rule by [id]. Built-in rules cannot be deleted.
  void deleteRule(String id) {
    final index = _rules.indexWhere((rule) => rule.id == id);
    if (index == -1) {
      throw const URLRewriteStoreError.ruleNotFound();
    }
    if (_rules[index].isBuiltIn) {
      throw const URLRewriteStoreError.builtInRuleNotDeletable();
    }

    final updated = List<URLRewriteRule>.of(_rules)..removeAt(index);
    _persist(updated);
    _rules = updated;
    _emitDidChange();
  }

  /// Moves a rule from [from] to [to] index and persists the new priority order.
  void moveRule({required int from, required int to}) {
    if (from < 0 || from >= _rules.length || to < 0 || to >= _rules.length) {
      throw const URLRewriteStoreError.ruleNotFound();
    }
    if (from == to) {
      return;
    }

    final updated = List<URLRewriteRule>.of(_rules);
    final moved = updated.removeAt(from);
    updated.insert(to, moved);
    _persist(updated);
    _rules = updated;
    _emitDidChange();
  }

  /// Merges imported rules into the local store.
  ///
  /// - Imported `id` and `isBuiltIn` values are ignored.
  /// - Invalid entries (empty name/pattern, uncompilable regex, negative
  ///   version, or duplicate name within the same batch after the first) are
  ///   counted as `invalid`.
  /// - New rules are inserted as one block at index 0 in archive order.
  /// - Existing built-in rules are always skipped.
  /// - Existing user rules are updated in place only when
  ///   `imported.version > local.version`.
  URLRewriteImportSummary importRules(List<URLRewriteRule> imported) {
    final updatedRules = List<URLRewriteRule>.of(_rules);
    final seenBatchNames = <String>{};
    final newEntries = <URLRewriteRule>[];
    var inserted = 0;
    var updated = 0;
    var skipped = 0;
    var invalid = 0;

    for (final candidate in imported) {
      final trimmedName = candidate.name.trim();
      final trimmedPattern = candidate.originalURLPattern.trim();
      final trimmedReplacement = candidate.replacementURL.trim();

      final isValidPattern = _tryCompile(trimmedPattern) != null;
      if (trimmedName.isEmpty ||
          trimmedPattern.isEmpty ||
          candidate.version < 0 ||
          !isValidPattern ||
          seenBatchNames.contains(trimmedName)) {
        invalid++;
        continue;
      }
      seenBatchNames.add(trimmedName);

      final existingIndex = updatedRules.indexWhere(
        (rule) => rule.name == trimmedName,
      );
      if (existingIndex != -1) {
        final existing = updatedRules[existingIndex];
        if (existing.isBuiltIn) {
          skipped++;
        } else if (candidate.version > existing.version) {
          updatedRules[existingIndex] = existing.copyWith(
            originalURLPattern: trimmedPattern,
            replacementURL: trimmedReplacement,
            version: candidate.version,
          );
          updated++;
        } else {
          skipped++;
        }
      } else {
        newEntries.add(
          URLRewriteRule(
            name: trimmedName,
            originalURLPattern: trimmedPattern,
            replacementURL: trimmedReplacement,
            version: candidate.version,
            isBuiltIn: false,
            createdAt: candidate.createdAt,
          ),
        );
        inserted++;
      }
    }

    if (newEntries.isNotEmpty) {
      updatedRules.insertAll(0, newEntries);
    }

    final summary = URLRewriteImportSummary(
      inserted: inserted,
      updated: updated,
      skipped: skipped,
      invalid: invalid,
    );
    if (summary.didChange) {
      _persist(updatedRules);
      _rules = updatedRules;
      _emitDidChange();
    }
    return summary;
  }

  /// Closes the [onDidChange] broadcast stream controller.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    unawaited(_didChangeController.close());
  }

  bool _syncBuiltInRules(
    List<URLRewriteBuiltInRule> builtInRules, {
    required bool persistChanges,
  }) {
    final builtInNames = builtInRules.map((rule) => rule.name).toSet();
    final updated = List<URLRewriteRule>.of(_rules);
    var didChange = false;

    // (a) Remove stored built-in rules no longer present in the bundled list.
    final countBeforeRemoval = updated.length;
    updated.removeWhere(
      (rule) => rule.isBuiltIn && !builtInNames.contains(rule.name),
    );
    if (updated.length != countBeforeRemoval) {
      didChange = true;
    }

    // (b) Update existing rules or collect newly added built-in rules.
    final toInsert = <URLRewriteRule>[];
    final timestamp = _now();
    for (final builtIn in builtInRules) {
      final existingIndex = updated.indexWhere(
        (rule) => rule.name == builtIn.name,
      );
      if (existingIndex != -1) {
        final existing = updated[existingIndex];
        if (existing.isBuiltIn) {
          if (builtIn.version > existing.version) {
            updated[existingIndex] = existing.copyWith(
              originalURLPattern: builtIn.originalURLPattern,
              replacementURL: builtIn.replacementURL,
              version: builtIn.version,
            );
            didChange = true;
          }
        } else {
          // Convert a colliding user rule in place to the built-in definition.
          updated[existingIndex] = existing.copyWith(
            originalURLPattern: builtIn.originalURLPattern,
            replacementURL: builtIn.replacementURL,
            version: builtIn.version,
            isBuiltIn: true,
          );
          didChange = true;
        }
      } else {
        toInsert.add(
          URLRewriteRule(
            name: builtIn.name,
            originalURLPattern: builtIn.originalURLPattern,
            replacementURL: builtIn.replacementURL,
            version: builtIn.version,
            isBuiltIn: true,
            createdAt: timestamp,
          ),
        );
      }
    }

    if (toInsert.isNotEmpty) {
      updated.insertAll(0, toInsert);
      didChange = true;
    }

    if (didChange) {
      if (persistChanges && _file != null) {
        try {
          _persist(updated);
        } catch (error, stackTrace) {
          BgmURLRewrite.logger.e(
            'Failed to persist synced built-in URL rewrite rules',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      // Keep synced state in memory even if disk write fails on startup.
      _rules = updated;
    }
    return didChange;
  }

  RegExp? _compiledRegex(String pattern) {
    final cached = _regexCache[pattern];
    if (cached != null) {
      return cached;
    }
    if (_invalidPatterns.contains(pattern)) {
      return null;
    }
    try {
      final compiled = RegExp(pattern);
      _regexCache[pattern] = compiled;
      return compiled;
    } on FormatException catch (error) {
      _invalidPatterns.add(pattern);
      BgmURLRewrite.logger.w(
        "Invalid URL rewrite regex pattern '$pattern': ${error.message}",
      );
      return null;
    }
  }

  static RegExp? _tryCompile(String pattern) {
    try {
      return RegExp(pattern);
    } on FormatException {
      return null;
    }
  }

  static void _validateFields({
    required String name,
    required String pattern,
    required int version,
  }) {
    if (name.isEmpty) {
      throw const URLRewriteStoreError.emptyName();
    }
    if (pattern.isEmpty) {
      throw const URLRewriteStoreError.emptyPattern();
    }
    try {
      RegExp(pattern);
    } on FormatException catch (error) {
      throw URLRewriteStoreError.invalidPattern(error.message);
    }
    if (version < 0) {
      throw const URLRewriteStoreError.invalidVersion();
    }
  }

  void _persist(List<URLRewriteRule> rulesToSave) {
    final file = _file;
    if (file == null) {
      return;
    }
    try {
      final encoded = jsonEncode(
        rulesToSave.map((rule) => rule.toJson()).toList(growable: false),
      );
      file.parent.createSync(recursive: true);
      final temp = File('${file.path}.tmp');
      temp.writeAsStringSync(encoded, flush: true);
      temp.renameSync(file.path);
    } catch (error) {
      throw URLRewriteStoreError.persistenceFailed(error.toString());
    }
  }

  static Future<File> _resolveDefaultFile() async {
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
      '${Platform.pathSeparator}url-rewrite-rules.json',
    );
  }

  static List<URLRewriteRule> _loadRules(File file, DateTime Function() now) {
    if (!file.existsSync()) {
      return <URLRewriteRule>[];
    }
    try {
      final raw = file.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const FormatException(
          'Expected URL rewrite rules root to be a JSON array.',
        );
      }
      return decoded
          .map((item) {
            if (item is Map<String, dynamic>) {
              return URLRewriteRule.fromJson(item);
            }
            if (item is Map) {
              return URLRewriteRule.fromJson(item.cast<String, dynamic>());
            }
            throw const FormatException(
              'Expected each URL rewrite rule entry to be a JSON object.',
            );
          })
          .toList(growable: true);
    } catch (error, stackTrace) {
      BgmURLRewrite.logger.e(
        'Failed to decode URL rewrite rules at ${file.path}',
        error: error,
        stackTrace: stackTrace,
      );
      final stamp = _formatBackupStamp(now());
      final backup = File(
        '${file.parent.path}${Platform.pathSeparator}'
        'url-rewrite-rules.corrupt-$stamp.json',
      );
      try {
        file.renameSync(backup.path);
      } catch (backupError, backupStackTrace) {
        BgmURLRewrite.logger.e(
          'Failed to back up corrupt URL rewrite rules file',
          error: backupError,
          stackTrace: backupStackTrace,
        );
      }
      return <URLRewriteRule>[];
    }
  }

  static String _formatBackupStamp(DateTime date) {
    final local = date.toLocal();
    final yyyy = local.year.toString().padLeft(4, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$yyyy$mm$dd-$hh$min$ss';
  }

  void _emitDidChange() {
    if (!_disposed && !_didChangeController.isClosed) {
      _didChangeController.add(null);
    }
  }
}
