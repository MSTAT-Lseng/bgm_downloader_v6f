// BgmDownload
// Coordinator for persistent download queue, concurrency limits, and file management.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmDownload.dart';
import 'DownloadError.dart';
import 'DownloadModels.dart';
import 'VideoStreamDownloader.dart';

/// Persisted download queue manager enforcing
/// [PlaybackPreferences.maxConcurrentDownloads].
class DownloadManager extends ChangeNotifier {
  static const Duration _progressThrottleInterval = Duration(milliseconds: 150);

  final Directory? _configuredRootDirectory;
  final PlaybackPreferences _playbackPreferences;
  final VideoStreamDownloader _downloader;

  Directory? _rootDirectory;
  Directory? _filesDirectory;
  Directory? _tempDirectory;
  File? _tasksFile;

  List<DownloadTaskRecord> _tasks = <DownloadTaskRecord>[];
  DownloadStreamResolver? _defaultStreamResolver;
  final Map<String, DownloadStreamResolver> _taskResolvers =
      <String, DownloadStreamResolver>{};
  final Map<String, DownloadCancellationToken> _activeTokens =
      <String, DownloadCancellationToken>{};
  final Map<String, DateTime> _lastProgressBroadcast = <String, DateTime>{};
  final StreamController<DownloadTaskProgressEvent> _progressController =
      StreamController<DownloadTaskProgressEvent>.broadcast();

  Future<void> _writeQueue = Future.value();
  Future<void>? _prepareFuture;
  bool _isDisposed = false;

  DownloadManager({
    Directory? rootDirectory,
    PlaybackPreferences? playbackPreferences,
    DownloadStreamResolver? streamResolver,
    VideoStreamDownloader? downloader,
  }) : _configuredRootDirectory = rootDirectory,
       _playbackPreferences = playbackPreferences ?? PlaybackPreferences.shared,
       _defaultStreamResolver = streamResolver,
       _downloader = downloader ?? VideoStreamDownloader() {
    _playbackPreferences.addListener(_onPreferencesChanged);
  }

  List<DownloadTaskRecord> get tasks => List.unmodifiable(_tasks);

  Stream<DownloadTaskProgressEvent> get progressStream =>
      _progressController.stream;

  /// Resolves `<applicationSupportDirectory>/BgmDownloader/Downloads`.
  static Future<Directory> resolveDefaultRootDirectory() async {
    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    return Directory(
      '${base.path}${Platform.pathSeparator}BgmDownloader${Platform.pathSeparator}Downloads',
    );
  }

  /// Prepares storage directories, recovers interrupted tasks, and pumps the queue.
  Future<void> prepare() => _prepareFuture ??= _doPrepare();

  Future<void> _doPrepare() async {
    final root =
        _configuredRootDirectory ?? await resolveDefaultRootDirectory();
    _rootDirectory = root;
    _filesDirectory = Directory('${root.path}${Platform.pathSeparator}Files');
    _tempDirectory = Directory('${root.path}${Platform.pathSeparator}Temp');
    _tasksFile = File('${root.path}${Platform.pathSeparator}tasks.json');

    await _filesDirectory!.create(recursive: true);
    await _tempDirectory!.create(recursive: true);
    await _clearStaleTempDirectories();
    await _loadAndRecoverTasks();
    if (!_isDisposed) {
      notifyListeners();
      _scheduleNextTasksIfNeeded();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _playbackPreferences.removeListener(_onPreferencesChanged);
    for (final token in _activeTokens.values) {
      token.cancel();
    }
    _activeTokens.clear();
    unawaited(_progressController.close());
    super.dispose();
  }

  void _onPreferencesChanged() {
    if (_isDisposed || _rootDirectory == null) return;
    _scheduleNextTasksIfNeeded();
  }

  /// Installs or replaces the default stream resolver used for queued and retried tasks.
  void setStreamResolver(DownloadStreamResolver? resolver) {
    _defaultStreamResolver = resolver;
  }

  /// Returns the existing download status for an episode identified by
  /// `(sourcePackageName, playPageURL)`.
  DownloadExistingEpisodeStatus? existingStatus({
    required String sourcePackageName,
    required Uri playPageURL,
  }) {
    for (final record in _tasks) {
      if (record.sourcePackageName != sourcePackageName ||
          record.playPageURL != playPageURL) {
        continue;
      }
      return switch (record.state) {
        DownloadTaskQueued() ||
        DownloadTaskDownloading() => DownloadExistingEpisodeStatus.active,
        DownloadTaskCompleted() =>
          localFile(record) != null
              ? DownloadExistingEpisodeStatus.completed
              : null,
        DownloadTaskFailed() => null,
      };
    }
    return null;
  }

  /// Enqueues a batch of selected episodes, skipping duplicates that are active
  /// or already completed with an existing local file.
  void enqueueBatch({
    required String seriesTitle,
    required String sourcePackageName,
    required String sourceName,
    required String lineTitle,
    required List<DownloadCatalogEpisode> episodes,
    DownloadStreamResolver? preferredResolver,
  }) {
    if (_isDisposed) return;
    unawaited(
      _enqueueBatchInternal(
        seriesTitle: seriesTitle,
        sourcePackageName: sourcePackageName,
        sourceName: sourceName,
        lineTitle: lineTitle,
        episodes: episodes,
        preferredResolver: preferredResolver,
      ),
    );
  }

  Future<void> _enqueueBatchInternal({
    required String seriesTitle,
    required String sourcePackageName,
    required String sourceName,
    required String lineTitle,
    required List<DownloadCatalogEpisode> episodes,
    DownloadStreamResolver? preferredResolver,
  }) async {
    await prepare();
    if (_isDisposed) return;

    var didMutate = false;
    final now = DateTime.now().toUtc();

    for (final episode in episodes) {
      final existingIndex = _tasks.indexWhere(
        (task) =>
            task.sourcePackageName == sourcePackageName &&
            task.playPageURL == episode.playPageURL,
      );
      if (existingIndex >= 0) {
        final existing = _tasks[existingIndex];
        switch (existing.state) {
          case DownloadTaskQueued():
          case DownloadTaskDownloading():
            continue;
          case DownloadTaskCompleted():
            if (localFile(existing) != null) {
              continue;
            }
            _tasks[existingIndex] = existing.copyWith(
              state: const DownloadTaskQueued(),
            );
            if (preferredResolver != null) {
              _taskResolvers[existing.id] = preferredResolver;
            }
            didMutate = true;
          case DownloadTaskFailed():
            _tasks[existingIndex] = existing.copyWith(
              state: const DownloadTaskQueued(),
            );
            if (preferredResolver != null) {
              _taskResolvers[existing.id] = preferredResolver;
            }
            didMutate = true;
        }
      } else {
        final record = DownloadTaskRecord(
          seriesTitle: seriesTitle,
          episodeTitle: episode.title,
          lineTitle: lineTitle,
          sourcePackageName: sourcePackageName,
          sourceName: sourceName,
          playPageURL: episode.playPageURL,
          createdAt: now,
          state: const DownloadTaskQueued(),
        );
        _tasks.add(record);
        if (preferredResolver != null) {
          _taskResolvers[record.id] = preferredResolver;
        }
        didMutate = true;
      }
    }

    if (didMutate) {
      _persistTasks();
      notifyListeners();
    }
    _scheduleNextTasksIfNeeded();
  }

  /// Cancels an active or queued task and removes its record and temporary files.
  void cancelTask(String id) {
    removeTask(id);
  }

  /// Resets a failed task back into the queued state and pumps the scheduler.
  void retryTask(String id) {
    if (_isDisposed) return;
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0 || !_tasks[index].state.isFailed) return;
    _tasks[index] = _tasks[index].copyWith(state: const DownloadTaskQueued());
    _persistTasks();
    notifyListeners();
    _scheduleNextTasksIfNeeded();
  }

  /// Cancels (if active), deletes local files, and removes a task record permanently.
  void removeTask(String id) {
    _activeTokens.remove(id)?.cancel();
    _taskResolvers.remove(id);
    _lastProgressBroadcast.remove(id);

    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;

    final record = _tasks.removeAt(index);
    final filesDir = _filesDirectory;
    final tempDir = _tempDirectory;
    if (record.state case DownloadTaskCompleted(:final relativeFilePath)
        when filesDir != null && relativeFilePath.isNotEmpty) {
      final file = File(
        '${filesDir.path}${Platform.pathSeparator}$relativeFilePath',
      );
      unawaited(_deleteFileQuietly(file));
    }
    if (tempDir != null) {
      final taskTempDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}${record.id}',
      );
      unawaited(_deleteDirectoryQuietly(taskTempDir));
    }

    _persistTasks();
    if (!_isDisposed) {
      notifyListeners();
      _scheduleNextTasksIfNeeded();
    }
  }

  /// Resolves the on-disk local video [File] for a completed task, or `null` if missing.
  File? localFile(DownloadTaskRecord task) {
    final filesDir = _filesDirectory;
    if (filesDir == null) return null;
    if (task.state case DownloadTaskCompleted(:final relativeFilePath)) {
      if (relativeFilePath.isEmpty) return null;
      final file = File(
        '${filesDir.path}${Platform.pathSeparator}$relativeFilePath',
      );
      return file.existsSync() ? file : null;
    }
    return null;
  }

  void _scheduleNextTasksIfNeeded() {
    if (_isDisposed || _filesDirectory == null || _tempDirectory == null) {
      return;
    }
    final maxConcurrent = _playbackPreferences.maxConcurrentDownloads.count;
    var didStartAny = false;
    while (_activeTokens.length < maxConcurrent) {
      final nextIndex = _tasks.indexWhere((task) => task.state.isQueued);
      if (nextIndex < 0) break;
      final record = _tasks[nextIndex];
      if (_activeTokens.containsKey(record.id)) break;

      final activeRecord = record.copyWith(
        state: const DownloadTaskDownloading(
          phase: DownloadActivePhase.resolving,
          progress: 0.0,
          downloadedBytes: 0,
        ),
      );
      _tasks[nextIndex] = activeRecord;
      didStartAny = true;
      _startWorker(activeRecord);
    }
    if (didStartAny) {
      _persistTasks();
      notifyListeners();
    }
  }

  void _startWorker(DownloadTaskRecord record) {
    final taskId = record.id;
    final token = DownloadCancellationToken();
    _activeTokens[taskId] = token;
    final resolver = _taskResolvers[taskId] ?? _defaultStreamResolver;
    final destinationDir = _filesDirectory!;
    final taskTempDir = Directory(
      '${_tempDirectory!.path}${Platform.pathSeparator}$taskId',
    );

    unawaited(() async {
      try {
        if (resolver == null) {
          _finishTaskWithFailure(
            taskId,
            const DownloadError.resolverNotConfigured().message,
          );
          return;
        }

        final resolution = await resolver(
          record.sourcePackageName,
          record.playPageURL,
        );
        if (token.isCancelled || !_activeTokens.containsKey(taskId)) return;

        switch (resolution) {
          case DownloadStreamResolved(:final stream):
            final scheme = stream.url.scheme.toLowerCase();
            if (scheme != 'http' && scheme != 'https') {
              _finishTaskWithFailure(taskId, '不支持的视频链接协议');
              return;
            }
            _updateTaskState(
              taskId,
              const DownloadTaskDownloading(
                phase: DownloadActivePhase.downloading,
                progress: 0.0,
                downloadedBytes: 0,
              ),
              forceBroadcast: true,
            );
            final output = await _downloader.download(
              stream: stream,
              destinationDirectory: destinationDir,
              tempDirectory: taskTempDir,
              baseFileName: taskId,
              cancellationToken: token,
              onProgress: (update) => _handleProgress(taskId, update),
            );
            if (token.isCancelled || !_activeTokens.containsKey(taskId)) {
              await _deleteFileQuietly(output.file);
              return;
            }
            _finishTaskWithSuccess(
              taskId,
              relativeFilePath: output.file.uri.pathSegments.last,
              fileSize: output.fileSize,
            );

          case DownloadStreamRequiresWebView():
            _finishTaskWithFailure(taskId, '该视频需要前往网页观看');

          case DownloadStreamRequiresCookieVerification():
            _finishTaskWithFailure(taskId, '需要完成搜索源安全验证');

          case DownloadStreamUnresolved(:final message):
            final trimmed = message?.trim() ?? '';
            _finishTaskWithFailure(
              taskId,
              trimmed.isNotEmpty ? trimmed : '未解析到视频链接',
            );
        }
      } on DownloadCancelledException {
        return;
      } catch (error, stack) {
        if (token.isCancelled || !_activeTokens.containsKey(taskId)) return;
        BgmDownload.logger.e(
          'Download task $taskId failed',
          error: error,
          stackTrace: stack,
        );
        _finishTaskWithFailure(taskId, error.toString());
      } finally {
        await _deleteDirectoryQuietly(taskTempDir);
      }
    }());
  }

  void _handleProgress(String id, VideoDownloadProgress update) {
    if (_isDisposed || !_activeTokens.containsKey(id)) return;
    final state = DownloadTaskDownloading(
      phase: update.phase,
      progress: update.progress.clamp(0.0, 1.0),
      downloadedBytes: update.downloadedBytes,
      totalBytes: update.totalBytes,
    );
    final force =
        update.phase == DownloadActivePhase.remuxing || update.progress >= 1.0;
    _updateTaskState(id, state, forceBroadcast: force);
  }

  void _updateTaskState(
    String id,
    DownloadTaskState state, {
    required bool forceBroadcast,
  }) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;

    DownloadActivePhase? previousPhase;
    if (_tasks[index].state case DownloadTaskDownloading(:final phase)) {
      previousPhase = phase;
    }
    _tasks[index] = _tasks[index].copyWith(state: state);

    final now = DateTime.now();
    final last = _lastProgressBroadcast[id];
    final phaseChanged = switch (state) {
      DownloadTaskDownloading(:final phase) => previousPhase != phase,
      _ => true,
    };

    if (forceBroadcast ||
        phaseChanged ||
        last == null ||
        now.difference(last) >= _progressThrottleInterval) {
      _lastProgressBroadcast[id] = now;
      if (!_progressController.isClosed) {
        _progressController.add(
          DownloadTaskProgressEvent(id: id, state: state),
        );
      }
    }
  }

  void _finishTaskWithSuccess(
    String id, {
    required String relativeFilePath,
    required int fileSize,
  }) {
    _activeTokens.remove(id);
    _taskResolvers.remove(id);
    _lastProgressBroadcast.remove(id);

    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    _tasks[index] = _tasks[index].copyWith(
      state: DownloadTaskCompleted(
        relativeFilePath: relativeFilePath,
        fileSize: fileSize,
        completedAt: DateTime.now().toUtc(),
      ),
    );
    BgmDownload.logger.i(
      'Completed download task $id ($relativeFilePath, $fileSize bytes)',
    );
    _persistTasks();
    if (!_isDisposed) {
      notifyListeners();
      _scheduleNextTasksIfNeeded();
    }
  }

  void _finishTaskWithFailure(String id, String reason) {
    _activeTokens.remove(id);
    _taskResolvers.remove(id);
    _lastProgressBroadcast.remove(id);

    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    _tasks[index] = _tasks[index].copyWith(
      state: DownloadTaskFailed(
        reason: reason,
        failedAt: DateTime.now().toUtc(),
      ),
    );
    BgmDownload.logger.w('Failed download task $id: $reason');
    _persistTasks();
    if (!_isDisposed) {
      notifyListeners();
      _scheduleNextTasksIfNeeded();
    }
  }

  Future<void> _clearStaleTempDirectories() async {
    final tempDir = _tempDirectory;
    if (tempDir == null) return;
    try {
      await for (final entity in tempDir.list()) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _loadAndRecoverTasks() async {
    final file = _tasksFile;
    if (file == null || !await file.exists()) {
      _tasks = <DownloadTaskRecord>[];
      return;
    }

    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        _tasks = <DownloadTaskRecord>[];
        return;
      }
      final loaded = <DownloadTaskRecord>[];
      final now = DateTime.now().toUtc();
      var didModify = false;

      for (final item in decoded) {
        if (item is! Map<String, Object?>) continue;
        var record = DownloadTaskRecord.fromJson(item);
        switch (record.state) {
          case DownloadTaskQueued():
          case DownloadTaskDownloading():
            record = record.copyWith(
              state: DownloadTaskFailed(
                reason: '应用退出导致下载中断，点击重试可继续下载',
                failedAt: now,
              ),
            );
            didModify = true;
          case DownloadTaskCompleted(:final relativeFilePath):
            final target = File(
              '${_filesDirectory!.path}${Platform.pathSeparator}$relativeFilePath',
            );
            if (relativeFilePath.isEmpty || !await target.exists()) {
              record = record.copyWith(
                state: DownloadTaskFailed(reason: '本地视频文件不存在', failedAt: now),
              );
              didModify = true;
            }
          case DownloadTaskFailed():
            break;
        }
        loaded.add(record);
      }

      _tasks = loaded;
      if (didModify) {
        _persistTasks();
      }
    } catch (error, stack) {
      BgmDownload.logger.e(
        'Failed to load download tasks manifest',
        error: error,
        stackTrace: stack,
      );
      _tasks = <DownloadTaskRecord>[];
    }
  }

  void _persistTasks() {
    final file = _tasksFile;
    if (file == null) return;
    final payload = jsonEncode([for (final task in _tasks) task.toJson()]);
    _writeQueue = _writeQueue.then((_) async {
      try {
        await file.parent.create(recursive: true);
        final tmpFile = File('${file.path}.tmp');
        await tmpFile.writeAsString(payload, flush: true);
        await tmpFile.rename(file.path);
      } catch (error, stack) {
        BgmDownload.logger.e(
          'Failed to persist download tasks manifest',
          error: error,
          stackTrace: stack,
        );
      }
    });
  }

  static Future<void> _deleteFileQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<void> _deleteDirectoryQuietly(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}
