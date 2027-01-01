// BgmDownload
// Public data models for download catalogs, stream resolution, and persisted task state.

import 'dart:math';

/// A single episode item passed into the download selection sheet and enqueue API.
final class DownloadCatalogEpisode {
  final String title;
  final Uri playPageURL;

  const DownloadCatalogEpisode({
    required this.title,
    required this.playPageURL,
  });

  @override
  bool operator ==(Object other) =>
      other is DownloadCatalogEpisode &&
      other.title == title &&
      other.playPageURL == playPageURL;

  @override
  int get hashCode => Object.hash(title, playPageURL);
}

/// A play line containing an ordered list of episodes.
final class DownloadCatalogLine {
  final String title;
  final List<DownloadCatalogEpisode> episodes;

  DownloadCatalogLine({
    required this.title,
    required List<DownloadCatalogEpisode> episodes,
  }) : episodes = List.unmodifiable(episodes);
}

/// Existing download status shown next to episodes in the selection sheet.
enum DownloadExistingEpisodeStatus {
  active('已在队列'),
  completed('已下载');

  const DownloadExistingEpisodeStatus(this.displayTitle);

  final String displayTitle;
}

/// Resolved playable stream URL with request headers and optional per-URL cookie provider.
final class DownloadResolvedStream {
  final Uri url;
  final Map<String, String> headers;
  final String? Function(Uri url)? cookieProvider;

  DownloadResolvedStream({
    required this.url,
    Map<String, String> headers = const <String, String>{},
    this.cookieProvider,
  }) : headers = Map.unmodifiable(headers);
}

/// Result returned by a [DownloadStreamResolver] for a single episode.
sealed class DownloadStreamResolution {
  const DownloadStreamResolution();
}

final class DownloadStreamResolved extends DownloadStreamResolution {
  final DownloadResolvedStream stream;

  const DownloadStreamResolved(this.stream);
}

final class DownloadStreamRequiresWebView extends DownloadStreamResolution {
  const DownloadStreamRequiresWebView();
}

final class DownloadStreamRequiresCookieVerification
    extends DownloadStreamResolution {
  const DownloadStreamRequiresCookieVerification();
}

final class DownloadStreamUnresolved extends DownloadStreamResolution {
  final String? message;

  const DownloadStreamUnresolved([this.message]);
}

/// Host-supplied callback resolving an episode's play page URL into a downloadable stream.
typedef DownloadStreamResolver = Future<DownloadStreamResolution> Function(
  String sourcePackageName,
  Uri playPageURL,
);

/// Sub-phase reported while a download task is active.
enum DownloadActivePhase {
  resolving('resolving', '正在解析视频链接…'),
  downloading('downloading', '正在下载'),
  remuxing('remuxing', '正在封装视频…');

  const DownloadActivePhase(this.rawValue, this.displayTitle);

  final String rawValue;
  final String displayTitle;

  static DownloadActivePhase fromRawValue(String raw) => values.firstWhere(
    (phase) => phase.rawValue == raw,
    orElse: () => DownloadActivePhase.downloading,
  );
}

/// Top-level section categories displayed in the download management page.
enum DownloadStatusCategory {
  downloading('正在下载'),
  queued('待下载'),
  finished('已下载');

  const DownloadStatusCategory(this.displayName);

  final String displayName;
}

/// Filter pills displayed at the top of the download list view.
sealed class DownloadFilter {
  const DownloadFilter();

  static const List<DownloadFilter> allFilters = <DownloadFilter>[
    DownloadFilterAll(),
    DownloadFilterCategory(DownloadStatusCategory.downloading),
    DownloadFilterCategory(DownloadStatusCategory.queued),
    DownloadFilterCategory(DownloadStatusCategory.finished),
  ];

  String get displayName;

  bool matches(DownloadTaskRecord task);
}

final class DownloadFilterAll extends DownloadFilter {
  const DownloadFilterAll();

  @override
  String get displayName => '全部';

  @override
  bool matches(DownloadTaskRecord task) => true;

  @override
  bool operator ==(Object other) => other is DownloadFilterAll;

  @override
  int get hashCode => (DownloadFilterAll).hashCode;
}

final class DownloadFilterCategory extends DownloadFilter {
  final DownloadStatusCategory category;

  const DownloadFilterCategory(this.category);

  @override
  String get displayName => category.displayName;

  @override
  bool matches(DownloadTaskRecord task) => task.state.category == category;

  @override
  bool operator ==(Object other) =>
      other is DownloadFilterCategory && other.category == category;

  @override
  int get hashCode => category.hashCode;
}

/// Persisted lifecycle state of a download task.
sealed class DownloadTaskState {
  const DownloadTaskState();

  DownloadStatusCategory get category;

  bool get isActive => this is DownloadTaskDownloading;
  bool get isQueued => this is DownloadTaskQueued;
  bool get isCompleted => this is DownloadTaskCompleted;
  bool get isFailed => this is DownloadTaskFailed;

  Map<String, Object?> toJson();

  factory DownloadTaskState.fromJson(Map<String, Object?> json) {
    final kind = json['kind'];
    return switch (kind) {
      'queued' => const DownloadTaskQueued(),
      'downloading' => DownloadTaskDownloading(
        phase: DownloadActivePhase.fromRawValue(
          json['phase'] as String? ?? 'downloading',
        ),
        progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
        downloadedBytes: (json['downloaded_bytes'] as num?)?.toInt() ?? 0,
        totalBytes: (json['total_bytes'] as num?)?.toInt(),
      ),
      'completed' => DownloadTaskCompleted(
        relativeFilePath: json['relative_file_path'] as String? ?? '',
        fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
        completedAt: _parseIsoDate(json['completed_at']),
      ),
      'failed' => DownloadTaskFailed(
        reason: json['reason'] as String? ?? '下载失败',
        failedAt: _parseIsoDate(json['failed_at']),
      ),
      _ => throw FormatException('Unknown download task state kind: $kind'),
    };
  }
}

final class DownloadTaskQueued extends DownloadTaskState {
  const DownloadTaskQueued();

  @override
  DownloadStatusCategory get category => DownloadStatusCategory.queued;

  @override
  Map<String, Object?> toJson() => <String, Object?>{'kind': 'queued'};

  @override
  bool operator ==(Object other) => other is DownloadTaskQueued;

  @override
  int get hashCode => (DownloadTaskQueued).hashCode;
}

final class DownloadTaskDownloading extends DownloadTaskState {
  final DownloadActivePhase phase;
  final double progress;
  final int downloadedBytes;
  final int? totalBytes;

  const DownloadTaskDownloading({
    required this.phase,
    required this.progress,
    required this.downloadedBytes,
    this.totalBytes,
  });

  @override
  DownloadStatusCategory get category => DownloadStatusCategory.downloading;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'downloaded_bytes': downloadedBytes,
    'kind': 'downloading',
    'phase': phase.rawValue,
    'progress': progress,
    if (totalBytes != null) 'total_bytes': totalBytes,
  };

  @override
  bool operator ==(Object other) =>
      other is DownloadTaskDownloading &&
      other.phase == phase &&
      other.progress == progress &&
      other.downloadedBytes == downloadedBytes &&
      other.totalBytes == totalBytes;

  @override
  int get hashCode => Object.hash(phase, progress, downloadedBytes, totalBytes);
}

final class DownloadTaskCompleted extends DownloadTaskState {
  final String relativeFilePath;
  final int fileSize;
  final DateTime completedAt;

  const DownloadTaskCompleted({
    required this.relativeFilePath,
    required this.fileSize,
    required this.completedAt,
  });

  @override
  DownloadStatusCategory get category => DownloadStatusCategory.finished;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'completed_at': _formatIsoDate(completedAt),
    'file_size': fileSize,
    'kind': 'completed',
    'relative_file_path': relativeFilePath,
  };

  @override
  bool operator ==(Object other) =>
      other is DownloadTaskCompleted &&
      other.relativeFilePath == relativeFilePath &&
      other.fileSize == fileSize &&
      other.completedAt.toUtc() == completedAt.toUtc();

  @override
  int get hashCode =>
      Object.hash(relativeFilePath, fileSize, completedAt.toUtc());
}

final class DownloadTaskFailed extends DownloadTaskState {
  final String reason;
  final DateTime failedAt;

  const DownloadTaskFailed({required this.reason, required this.failedAt});

  @override
  DownloadStatusCategory get category => DownloadStatusCategory.finished;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'failed_at': _formatIsoDate(failedAt),
    'kind': 'failed',
    'reason': reason,
  };

  @override
  bool operator ==(Object other) =>
      other is DownloadTaskFailed &&
      other.reason == reason &&
      other.failedAt.toUtc() == failedAt.toUtc();

  @override
  int get hashCode => Object.hash(reason, failedAt.toUtc());
}

/// Persisted record describing a single video download task.
final class DownloadTaskRecord {
  final String id;
  final String seriesTitle;
  final String episodeTitle;
  final String lineTitle;
  final String sourcePackageName;
  final String sourceName;
  final Uri playPageURL;
  final DateTime createdAt;
  final DownloadTaskState state;

  DownloadTaskRecord({
    String? id,
    required this.seriesTitle,
    required this.episodeTitle,
    required this.lineTitle,
    required this.sourcePackageName,
    required this.sourceName,
    required this.playPageURL,
    DateTime? createdAt,
    this.state = const DownloadTaskQueued(),
  }) : id = id ?? generateDownloadTaskId(),
       createdAt = (createdAt ?? DateTime.now()).toUtc();

  DownloadTaskRecord copyWith({DownloadTaskState? state}) => DownloadTaskRecord(
    id: id,
    seriesTitle: seriesTitle,
    episodeTitle: episodeTitle,
    lineTitle: lineTitle,
    sourcePackageName: sourcePackageName,
    sourceName: sourceName,
    playPageURL: playPageURL,
    createdAt: createdAt,
    state: state ?? this.state,
  );

  String get displayTitle {
    final series = seriesTitle.trim();
    final episode = episodeTitle.trim();
    if (series.isEmpty) return episode;
    if (episode.isEmpty) return series;
    return '$series · $episode';
  }

  String get sourceSubtitle {
    final source = sourceName.trim();
    final line = lineTitle.trim();
    if (source.isEmpty) return line;
    if (line.isEmpty) return source;
    return '$source · $line';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'created_at': _formatIsoDate(createdAt),
    'episode_title': episodeTitle,
    'id': id,
    'line_title': lineTitle,
    'play_page_url': playPageURL.toString(),
    'series_title': seriesTitle,
    'source_name': sourceName,
    'source_package_name': sourcePackageName,
    'state': state.toJson(),
  };

  factory DownloadTaskRecord.fromJson(Map<String, Object?> json) {
    final rawURL = json['play_page_url'] as String?;
    final parsedURL = rawURL != null ? Uri.tryParse(rawURL) : null;
    if (parsedURL == null) {
      throw const FormatException('Missing or invalid play_page_url');
    }
    final stateJson = json['state'];
    if (stateJson is! Map<String, Object?>) {
      throw const FormatException('Missing or invalid task state');
    }
    return DownloadTaskRecord(
      id: json['id'] as String? ?? generateDownloadTaskId(),
      seriesTitle: json['series_title'] as String? ?? '',
      episodeTitle: json['episode_title'] as String? ?? '',
      lineTitle: json['line_title'] as String? ?? '',
      sourcePackageName: json['source_package_name'] as String? ?? '',
      sourceName: json['source_name'] as String? ?? '',
      playPageURL: parsedURL,
      createdAt: _parseIsoDate(json['created_at']),
      state: DownloadTaskState.fromJson(stateJson),
    );
  }
}

/// Throttled progress notification emitted for active download tasks.
final class DownloadTaskProgressEvent {
  final String id;
  final DownloadTaskState state;

  const DownloadTaskProgressEvent({required this.id, required this.state});
}

/// Formats byte counts using decimal file units (`B`, `KB`, `MB`, `GB`).
String formatDownloadBytes(int bytes) {
  final safe = bytes < 0 ? 0 : bytes;
  if (safe < 1000) return '$safe B';
  if (safe < 1000 * 1000) return '${(safe / 1000).round()} KB';
  if (safe < 1000 * 1000 * 1000) {
    return '${(safe / (1000 * 1000)).toStringAsFixed(1)} MB';
  }
  return '${(safe / (1000 * 1000 * 1000)).toStringAsFixed(2)} GB';
}

final Random _taskIdRandom = Random.secure();

String generateDownloadTaskId() {
  final bytes = List<int>.generate(16, (_) => _taskIdRandom.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int start, int end) => bytes
      .sublist(start, end)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

String _formatIsoDate(DateTime value) =>
    '${value.toUtc().toIso8601String().split('.').first}Z';

DateTime _parseIsoDate(Object? value) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed.toUtc();
  }
  return DateTime.now().toUtc();
}
