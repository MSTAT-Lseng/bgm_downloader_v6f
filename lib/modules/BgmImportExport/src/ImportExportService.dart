// BgmImportExport
// File-based import and export using the same stores as the app.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';

import '../../BgmFavorite/BgmFavorite.dart';
import '../../BgmSourceModule/BgmSourceModule.dart';
import '../../BgmURLRewrite/BgmURLRewrite.dart';
import 'BgmImportExport.dart';
import 'ImportExportError.dart';
import 'ImportExportModels.dart';
import 'ImportExportZip.dart';

/// Serializes backup and restore operations on the supplied stores.
class ImportExportService {
  final FavoriteStore _favorites;
  final SourceModuleStore _sources;
  final URLRewriteStore _rules;
  final DateTime Function() _now;
  Future<void> _pending = Future.value();

  ImportExportService({
    FavoriteStore? favoriteStore,
    SourceModuleStore? sourceModuleStore,
    URLRewriteStore? urlRewriteStore,
    DateTime Function()? now,
  }) : _favorites = favoriteStore ?? FavoriteStore(),
       _sources = sourceModuleStore ?? SourceModuleStore(),
       _rules = urlRewriteStore ?? URLRewriteStore.shared,
       _now = now ?? DateTime.now;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    // The caller receives the error, but the next operation can still run.
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Exports a complete ZIP to [to] or the app's temporary directory.
  Future<File> exportArchive({Directory? to}) => _enqueue(() async {
    try {
      final timestamp = _now();
      final directory = to ?? await _temporaryDirectory();
      final fileName = _fileName(timestamp);
      final destination = File(
        '${directory.path}${Platform.pathSeparator}$fileName',
      );
      final favorites = await _favorites.listFavorites();
      final records = await _sources.listSources();
      await _rules.prepare();
      final rules = _rules.listRules();
      final usedNames = <String>{};
      final manifest = ImportExportManifest(
        exportedAt: timestamp,
        favoritesFile: favorites.isEmpty
            ? null
            : ImportExportFormat.defaultFavoritesPath,
        sources: [
          for (final record in records)
            ExportedSourceDescriptor(
              packageName: record.packageName,
              name: record.name,
              versionName: record.versionName,
              versionCode: record.versionCode,
              archiveFile: _sourcePath(record, usedNames),
              isEnabled: record.isEnabled,
              sortOrder: record.sortOrder,
            ),
        ],
        urlRewriteFile: rules.isEmpty
            ? null
            : ImportExportFormat.defaultURLRewritePath,
      );

      final file = await ImportExportZip.writeArchive(
        destination: destination,
        modificationDate: timestamp,
        entries: _exportEntries(manifest, favorites, rules),
      );
      BgmImportExport.logger.i(
        'Exported $fileName (favorites=${favorites.length}, '
        'sources=${records.length}, rules=${rules.length})',
      );
      return file;
    } catch (error, stack) {
      BgmImportExport.logger.e(
        'Export failed',
        error: error,
        stackTrace: stack,
      );
      throw ImportExportError.exportFailed(
        error is ImportExportError ? error.detail : error.toString(),
      );
    }
  });

  static Future<Directory> _temporaryDirectory() async {
    try {
      return await getTemporaryDirectory();
    } on MissingPluginException {
      return Directory.systemTemp;
    } on PlatformException {
      return Directory.systemTemp;
    }
  }

  Stream<ImportExportZipEntry> _exportEntries(
    ImportExportManifest manifest,
    List<FavoriteEntry> favorites,
    List<URLRewriteRule> rules,
  ) async* {
    yield (
      path: ImportExportFormat.manifestFileName,
      data: utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)),
    );
    if (manifest.favoritesFile case final path?) {
      yield (path: path, data: utf8.encode(jsonEncode(favorites)));
    }
    for (final source in manifest.sources) {
      final data = await _sources.installedArchiveData(source.packageName);
      yield (path: source.archiveFile, data: data);
    }
    if (manifest.urlRewriteFile case final path?) {
      final payload = [
        for (final rule in rules)
          rule.toJson()
            ..['created_at'] = ImportExportFormat.timestamp(rule.createdAt),
      ];
      yield (path: path, data: utf8.encode(jsonEncode(payload)));
    }
  }

  static String _sourcePath(InstalledSourceRecord record, Set<String> used) {
    String sanitize(String name) => name.replaceAll(RegExp(r'[/\\]'), '_');
    final package = sanitize(record.packageName);
    var name = sanitize(record.archiveFileName);
    if (name.isEmpty || name == '.' || name == '..') name = '$package.zip';
    for (var suffix = 2; !used.add(name); suffix++) {
      name = '$package-$suffix.zip';
    }
    return '${ImportExportFormat.sourcesDirectoryName}/$name';
  }

  static String _fileName(DateTime timestamp) {
    final local = timestamp.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final date =
        '${local.year.toString().padLeft(4, '0')}${two(local.month)}${two(local.day)}';
    final time = '${two(local.hour)}${two(local.minute)}${two(local.second)}';
    final suffix = Random.secure()
        .nextInt(1 << 32)
        .toRadixString(16)
        .padLeft(8, '0')
        .toUpperCase();
    return '番剧下载-$date-$time-$suffix.zip';
  }

  /// Detects the payload from its contents, independent of the file extension.
  Future<ImportExportResult> importPayload({required File from}) =>
      _enqueue(() async {
        final payload = await ImportExportZip.readPayload(from);
        switch (payload) {
          case FullArchivePayload():
            return _importArchive(payload);
          case StandalonePayload(isZip: true):
            return ImportExportResult(
              payloadKind: ImportExportPayloadKind.searchSourceArchive,
              sources: [await _importSource(payload.data)],
            );
          case StandalonePayload():
            final json = _decodeJson(payload.data);
            final entries = _decodeList(json, _decodeFavorite);
            if (entries != null) {
              return ImportExportResult(
                payloadKind: ImportExportPayloadKind.favoritesFile,
                favorites: await _merge(entries, _favorites.importFavorites),
              );
            }
            final rules = _decodeList(json, _decodeRule);
            if (rules != null) {
              return ImportExportResult(
                payloadKind: ImportExportPayloadKind.urlRewriteRulesFile,
                urlRewrite: await _merge(rules, _importRules),
              );
            }
            throw ImportExportError.unsupportedPayload(
              from.uri.pathSegments.last,
            );
        }
      });

  Future<ImportExportResult> _importArchive(FullArchivePayload archive) async {
    final ImportExportManifest manifest;
    try {
      final data = archive.files[ImportExportFormat.manifestFileName]!;
      manifest = ImportExportManifest.fromJson(_decodeJson(data));
    } on ImportExportError catch (error) {
      BgmImportExport.logger.e('Invalid import/export manifest', error: error);
      return ImportExportResult(
        payloadKind: ImportExportPayloadKind.fullArchive,
        favorites: FavoritesImportOutcome.failed(error.errorDescription),
      );
    }

    final favorites = await _importSection(
      archive,
      manifest.favoritesFile,
      '收藏',
      _decodeFavorite,
      _favorites.importFavorites,
    );
    final outcomes = <SourceImportOutcome>[];
    final imported = <String, ExportedSourceDescriptor>{};
    for (final source in manifest.sources) {
      final Uint8List? data;
      try {
        data = archive.file(source.archiveFile);
      } on ImportExportError catch (error) {
        outcomes.add(SourceImportFailed(source.name, error.errorDescription));
        continue;
      }
      if (data == null) {
        outcomes.add(
          SourceImportFailed(
            source.name,
            '压缩包内缺少搜索源文件“${source.archiveFile}”。',
          ),
        );
        continue;
      }
      outcomes.add(
        await _importSource(data, descriptor: source, imported: imported),
      );
    }
    if (imported.isNotEmpty) await _restoreSourceState(imported);
    final rules = await _importSection(
      archive,
      manifest.urlRewriteFile,
      'URL 重写',
      _decodeRule,
      _importRules,
    );
    final result = ImportExportResult(
      payloadKind: ImportExportPayloadKind.fullArchive,
      favorites: favorites,
      sources: outcomes,
      urlRewrite: rules,
    );
    BgmImportExport.logger.i(
      'Imported archive (sources=${outcomes.length}, '
      'changed=${result.didChangeContent}, failures=${result.hasFailures})',
    );
    return result;
  }

  static Object? _decodeJson(Uint8List data) {
    try {
      return jsonDecode(utf8.decode(data));
    } on FormatException {
      return null;
    }
  }

  static List<T>? _decodeList<T>(
    Object? json,
    T Function(Map<String, dynamic>) decode,
  ) {
    if (json is! List) return null;
    final entries = <T>[];
    try {
      for (final item in json) {
        if (item is! Map<String, dynamic>) return null;
        entries.add(decode(item));
      }
    } on FormatException {
      return null;
    }
    return entries;
  }

  static FavoriteEntry _decodeFavorite(Map<String, dynamic> json) {
    if (ImportExportFormat.parseTimestamp(json['created_at']) == null ||
        ImportExportFormat.parseTimestamp(json['updated_at']) == null) {
      throw const FormatException('Invalid favorite timestamp.');
    }
    return FavoriteEntry.fromJson(json);
  }

  static URLRewriteRule _decodeRule(Map<String, dynamic> json) {
    if (json['version'] is! int) {
      throw const FormatException('Expected an integer rule version.');
    }
    if (json['created_at'] != null &&
        ImportExportFormat.parseTimestamp(json['created_at']) == null) {
      throw const FormatException('Invalid URL rewrite rule timestamp.');
    }
    return URLRewriteRule.fromJson(json);
  }

  Future<URLRewriteImportSummary> _importRules(
    List<URLRewriteRule> rules,
  ) async {
    await _rules.prepare();
    return _rules.importRules(rules);
  }

  static Future<ImportSectionOutcome<S>> _importSection<T, S extends Object>(
    FullArchivePayload archive,
    String? path,
    String label,
    T Function(Map<String, dynamic>) decode,
    Future<S> Function(List<T>) merge,
  ) async {
    if (path == null) return ImportSectionOutcome<S>.notPresent();
    final Uint8List? data;
    try {
      data = archive.file(path);
    } on ImportExportError catch (error) {
      return ImportSectionOutcome<S>.failed(error.errorDescription);
    }
    if (data == null) {
      return ImportSectionOutcome<S>.failed('压缩包内缺少$label文件“$path”。');
    }
    final items = _decodeList(_decodeJson(data), decode);
    if (items == null) {
      return ImportSectionOutcome<S>.failed('$label文件内容无效，已跳过。');
    }
    return _merge(items, merge);
  }

  static Future<ImportSectionOutcome<S>> _merge<T, S extends Object>(
    List<T> items,
    Future<S> Function(List<T>) merge,
  ) async {
    try {
      return ImportSectionOutcome<S>.imported(await merge(items));
    } catch (error, stack) {
      BgmImportExport.logger.e(
        'Failed to import ${items.length} entries of type $T',
        error: error,
        stackTrace: stack,
      );
      return ImportSectionOutcome<S>.failed(error.toString());
    }
  }

  Future<SourceImportOutcome> _importSource(
    Uint8List data, {
    ExportedSourceDescriptor? descriptor,
    Map<String, ExportedSourceDescriptor>? imported,
  }) async {
    final fallbackName = descriptor?.name ?? '搜索源';
    try {
      final outcome = await _sources.installOrUpdate(data);
      final record = outcome.record;
      // A manifest must never toggle another installed package by naming it.
      if (descriptor != null && descriptor.packageName == record.packageName) {
        imported?[record.packageName] = descriptor;
      }
      return switch (outcome) {
        SourceInstalledOutcome() => SourceImportInstalled(
          record.name,
          record.versionName,
        ),
        SourceUpdatedOutcome() => SourceImportUpdated(
          record.name,
          outcome.previousVersionName,
          record.versionName,
        ),
      };
    } catch (error, stack) {
      if (error is SourceModuleError &&
          error.kind == SourceModuleErrorKind.alreadyInstalledSameOrNewer) {
        return SourceImportSkippedUpToDate(
          descriptor?.name ?? error.packageName!,
          installedVersionName: error.installedVersionName!,
          installedVersionCode: error.installedVersionCode!,
          candidateVersionName: descriptor?.versionName,
          candidateVersionCode: error.candidateVersionCode!,
        );
      }
      BgmImportExport.logger.e(
        'Failed to import search source $fallbackName',
        error: error,
        stackTrace: stack,
      );
      return SourceImportFailed(fallbackName, error.toString());
    }
  }

  /// Reorder only the slots occupied by successfully installed or updated sources.
  Future<void> _restoreSourceState(
    Map<String, ExportedSourceDescriptor> imported,
  ) async {
    for (final source in imported.values) {
      try {
        await _sources.setEnabled(
          packageName: source.packageName,
          isEnabled: source.isEnabled,
        );
      } catch (error) {
        BgmImportExport.logger.w(
          'Failed to restore enabled state for ${source.packageName}',
          error: error,
        );
      }
    }

    try {
      var live = await _sources.listSources();
      final desired = live.map((record) => record.packageName).toList();
      final ordered = desired.where(imported.containsKey).toList()
        ..sort((a, b) {
          final byOrder = imported[a]!.sortOrder.compareTo(
            imported[b]!.sortOrder,
          );
          return byOrder != 0 ? byOrder : a.compareTo(b);
        });
      var next = 0;
      for (var i = 0; i < desired.length; i++) {
        if (imported.containsKey(desired[i])) desired[i] = ordered[next++];
      }
      for (var i = 0; i < desired.length; i++) {
        if (live[i].packageName == desired[i]) continue;
        final from = live.indexWhere(
          (record) => record.packageName == desired[i],
        );
        if (from >= 0) live = await _sources.moveSource(from: from, to: i);
      }
    } catch (error) {
      BgmImportExport.logger.w('Failed to restore source order', error: error);
    }
  }
}
