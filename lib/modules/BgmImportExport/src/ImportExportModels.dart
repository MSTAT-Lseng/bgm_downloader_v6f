// BgmImportExport
// Versioned archive schema and per-section import results.

import '../../BgmCore/BgmCore.dart';
import '../../BgmFavorite/BgmFavorite.dart';
import '../../BgmURLRewrite/BgmURLRewrite.dart';
import 'BgmImportExport.dart';
import 'ImportExportError.dart';

abstract final class ImportExportFormat {
  static const currentVersion = 1;
  static const manifestFileName = 'import-export.json';
  static const favoritesDirectoryName = 'favorites';
  static const favoritesFileName = 'favorites.json';
  static const sourcesDirectoryName = 'sources';
  static const urlRewriteDirectoryName = 'url-rewrite';
  static const urlRewriteFileName = 'rules.json';
  static const playbackDirectoryName = 'playback';
  static const playbackPreferencesFileName = 'preferences.json';
  static const defaultFavoritesPath =
      '$favoritesDirectoryName/$favoritesFileName';
  static const defaultURLRewritePath =
      '$urlRewriteDirectoryName/$urlRewriteFileName';
  static const defaultPlaybackPreferencesPath =
      '$playbackDirectoryName/$playbackPreferencesFileName';

  // Swift's ISO-8601 decoder expects whole seconds.
  static String timestamp(DateTime value) =>
      '${value.toUtc().toIso8601String().split('.').first}Z';

  static final _isoDate = RegExp(
    r'^(\d{4})-(\d\d)-(\d\d)T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d'
    r'(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
  );

  // DateTime.parse normalizes invalid dates. An overflow into a later month
  // must not let an invalid favorite replace a real, newer local entry.
  static DateTime? parseTimestamp(Object? value) {
    if (value is! String) return null;
    final match = _isoDate.firstMatch(value);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final date = DateTime.utc(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    return DateTime.tryParse(value);
  }
}

final class ImportExportManifest {
  final String moduleVersion;
  final DateTime exportedAt;
  final String? favoritesFile;
  final List<ExportedSourceDescriptor> sources;
  final String? urlRewriteFile;
  final String? playbackPreferencesFile;

  const ImportExportManifest({
    this.moduleVersion = BgmImportExport.version,
    required this.exportedAt,
    this.favoritesFile,
    required this.sources,
    this.urlRewriteFile,
    this.playbackPreferencesFile,
  });

  factory ImportExportManifest.fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['format_version'] is! int) {
      throw const ImportExportError.malformedManifest('缺少有效的格式版本。');
    }
    final version = json['format_version'] as int;
    if (version != ImportExportFormat.currentVersion) {
      throw ImportExportError.unsupportedFormatVersion(version);
    }
    final module = json['module_version'];
    final timestamp = ImportExportFormat.parseTimestamp(json['exported_at']);
    final favorites = json['favorites_file'];
    final rules = json['url_rewrite_file'];
    final playback = json['playback_preferences_file'];
    final sources = json['sources'];
    if (module is! String ||
        timestamp == null ||
        sources is! List ||
        favorites is! String? ||
        rules is! String? ||
        playback is! String?) {
      throw const ImportExportError.malformedManifest('清单字段缺失或类型错误。');
    }
    return ImportExportManifest(
      moduleVersion: module,
      exportedAt: timestamp,
      favoritesFile: favorites,
      sources: sources
          .map(ExportedSourceDescriptor.fromJson)
          .toList(growable: false),
      urlRewriteFile: rules,
      playbackPreferencesFile: playback,
    );
  }

  Map<String, Object?> toJson() => {
    'exported_at': ImportExportFormat.timestamp(exportedAt),
    if (favoritesFile != null) 'favorites_file': favoritesFile,
    'format_version': ImportExportFormat.currentVersion,
    'module_version': moduleVersion,
    if (playbackPreferencesFile != null)
      'playback_preferences_file': playbackPreferencesFile,
    'sources': sources,
    if (urlRewriteFile != null) 'url_rewrite_file': urlRewriteFile,
  };
}

final class ExportedSourceDescriptor {
  final String packageName;
  final String name;
  final String versionName;
  final int versionCode;
  final String archiveFile;
  final bool isEnabled;
  final int sortOrder;

  const ExportedSourceDescriptor({
    required this.packageName,
    required this.name,
    required this.versionName,
    required this.versionCode,
    required this.archiveFile,
    required this.isEnabled,
    required this.sortOrder,
  });

  factory ExportedSourceDescriptor.fromJson(Object? json) {
    if (json case {
      'package_name': String packageName,
      'name': String name,
      'version_name': String versionName,
      'version_code': int versionCode,
      'archive_file': String archiveFile,
      'is_enabled': bool isEnabled,
      'sort_order': int sortOrder,
    }) {
      return ExportedSourceDescriptor(
        packageName: packageName,
        name: name,
        versionName: versionName,
        versionCode: versionCode,
        archiveFile: archiveFile,
        isEnabled: isEnabled,
        sortOrder: sortOrder,
      );
    }
    throw const ImportExportError.malformedManifest('搜索源信息缺失或类型错误。');
  }

  Map<String, Object> toJson() => {
    'archive_file': archiveFile,
    'is_enabled': isEnabled,
    'name': name,
    'package_name': packageName,
    'sort_order': sortOrder,
    'version_code': versionCode,
    'version_name': versionName,
  };
}

enum ImportExportPayloadKind {
  fullArchive,
  favoritesFile,
  searchSourceArchive,
  urlRewriteRulesFile,
  playbackPreferencesFile,
}

typedef PlaybackPreferencesImportSummary = ({
  LongPressPlaybackRate longPressPlaybackRate,
  DoubleTapSeekDuration doubleTapSeekDuration,
  ConcurrentDownloadLimit? maxConcurrentDownloads,
  bool didChange,
});

typedef FavoritesImportOutcome = ImportSectionOutcome<FavoriteImportSummary>;
typedef URLRewriteImportOutcome = ImportSectionOutcome<URLRewriteImportSummary>;
typedef PlaybackPreferencesImportOutcome =
    ImportSectionOutcome<PlaybackPreferencesImportSummary>;

/// An omitted section has neither a summary nor an error message.
final class ImportSectionOutcome<T extends Object> {
  final T? summary;
  final String? message;

  const ImportSectionOutcome.notPresent() : summary = null, message = null;
  const ImportSectionOutcome.imported(T value)
    : summary = value,
      message = null;
  const ImportSectionOutcome.failed(String reason)
    : summary = null,
      message = reason;

  bool get isFailure => message != null;
  bool get isPresent => summary != null || isFailure;

  @override
  bool operator ==(Object other) =>
      other is ImportSectionOutcome<T> &&
      other.summary == summary &&
      other.message == message;

  @override
  int get hashCode => Object.hash(summary, message);
}

sealed class SourceImportOutcome {
  final String name;

  const SourceImportOutcome(this.name);

  bool get isFailure => this is SourceImportFailed;
  bool get didChange =>
      this is SourceImportInstalled || this is SourceImportUpdated;
}

final class SourceImportInstalled extends SourceImportOutcome {
  final String versionName;

  const SourceImportInstalled(super.name, this.versionName);
}

final class SourceImportUpdated extends SourceImportOutcome {
  final String previousVersionName;
  final String versionName;

  const SourceImportUpdated(
    super.name,
    this.previousVersionName,
    this.versionName,
  );
}

final class SourceImportSkippedUpToDate extends SourceImportOutcome {
  final String installedVersionName;
  final int installedVersionCode;
  final String? candidateVersionName;
  final int candidateVersionCode;

  const SourceImportSkippedUpToDate(
    super.name, {
    required this.installedVersionName,
    required this.installedVersionCode,
    required this.candidateVersionName,
    required this.candidateVersionCode,
  });
}

final class SourceImportFailed extends SourceImportOutcome {
  final String message;

  const SourceImportFailed(super.name, this.message);
}

final class ImportExportResult {
  final ImportExportPayloadKind payloadKind;
  final FavoritesImportOutcome favorites;
  final List<SourceImportOutcome> sources;
  final URLRewriteImportOutcome urlRewrite;
  final PlaybackPreferencesImportOutcome playbackPreferences;

  ImportExportResult({
    required this.payloadKind,
    this.favorites = const FavoritesImportOutcome.notPresent(),
    List<SourceImportOutcome> sources = const [],
    this.urlRewrite = const URLRewriteImportOutcome.notPresent(),
    this.playbackPreferences =
        const PlaybackPreferencesImportOutcome.notPresent(),
  }) : sources = List.unmodifiable(sources);

  bool get hasFailures =>
      favorites.isFailure ||
      urlRewrite.isFailure ||
      playbackPreferences.isFailure ||
      sources.any((source) => source.isFailure);

  bool get didChangeContent {
    final summary = favorites.summary;
    return (summary != null &&
            (summary.inserted > 0 || summary.overwritten > 0)) ||
        urlRewrite.summary?.didChange == true ||
        playbackPreferences.summary?.didChange == true ||
        sources.any((source) => source.didChange);
  }

  String get summaryMessage {
    final lines = <String>[];
    if (favorites.summary case final summary?) {
      if (summary.isEmpty) {
        lines.add('收藏：没有可导入的新内容');
      } else {
        var detail = '收藏：新增 ${summary.inserted} 条，覆盖 ${summary.overwritten} 条';
        if (summary.keptLocal > 0) {
          detail += '，保留本地较新的 ${summary.keptLocal} 条';
        }
        lines.add(detail);
      }
    } else if (favorites.message case final message?) {
      lines.add('收藏导入失败：$message');
    }

    for (final source in sources) {
      final name = '搜索源“${source.name}”';
      lines.add(switch (source) {
        SourceImportInstalled() => '$name已导入（${source.versionName}）',
        SourceImportUpdated() =>
          '$name已从 ${source.previousVersionName} 更新到 ${source.versionName}',
        SourceImportSkippedUpToDate() =>
          '$name无需导入（本地 ${source.installedVersionName} / 版本代码 ${source.installedVersionCode} 已是最新）',
        SourceImportFailed() => '$name导入失败：${source.message}',
      });
    }

    if (urlRewrite.summary case final summary?) {
      if (!summary.didChange && summary.skipped == 0 && summary.invalid == 0) {
        lines.add('URL 重写：没有可导入的新内容');
      } else {
        var detail = 'URL 重写：新增 ${summary.inserted} 条，更新 ${summary.updated} 条';
        if (summary.skipped > 0) detail += '，跳过 ${summary.skipped} 条';
        if (summary.invalid > 0) detail += '，无效 ${summary.invalid} 条';
        lines.add(detail);
      }
    } else if (urlRewrite.message case final message?) {
      lines.add('URL 重写导入失败：$message');
    }

    if (playbackPreferences.summary case final summary?) {
      if (summary.didChange) {
        var detail =
            '播放与下载设置：长按播放倍速 ${summary.longPressPlaybackRate.displayTitle}，'
            '双击快进时长 ${summary.doubleTapSeekDuration.displayTitle}';
        final limit = summary.maxConcurrentDownloads;
        if (limit != null) {
          detail += '，同时下载视频数 ${limit.displayTitle}';
        }
        lines.add(detail);
      } else {
        lines.add('播放与下载设置：与本地一致，无需更新');
      }
    } else if (playbackPreferences.message case final message?) {
      lines.add('播放与下载设置导入失败：$message');
    }
    return lines.isEmpty ? '压缩包中没有可导入的内容' : lines.join('\n');
  }
}
