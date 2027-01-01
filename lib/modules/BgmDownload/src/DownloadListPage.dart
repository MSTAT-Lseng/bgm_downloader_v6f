// BgmDownload
// Download management page with status filter bar, progress updates, and file actions.

import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmDownload.dart';
import 'DownloadManager.dart';
import 'DownloadModels.dart';
import 'DownloadStatusFilterBar.dart';
import 'DownloadTaskTile.dart';
import 'PhotoVideoSaver.dart';

class _DownloadSection {
  final DownloadStatusCategory category;
  final List<DownloadTaskRecord> tasks;

  const _DownloadSection({required this.category, required this.tasks});
}

typedef _GallerySaveStatus = ({String title, String message, bool done});

/// Entry page displaying downloading, queued, completed, and failed video tasks.
class DownloadListPage extends StatefulWidget {
  final DownloadManager manager;
  final void Function(DownloadTaskRecord task, File file)? onPlayVideo;

  const DownloadListPage({super.key, required this.manager, this.onPlayVideo});

  @override
  State<DownloadListPage> createState() => _DownloadListPageState();
}

class _DownloadListPageState extends State<DownloadListPage> {
  static const double _appBarToolbarHeight = 60.0;

  DownloadFilter _selectedFilter = const DownloadFilterAll();
  Map<DownloadFilter, int> _filterCounts = const <DownloadFilter, int>{};
  List<_DownloadSection> _sections = const <_DownloadSection>[];
  int _totalTaskCount = 0;
  bool _isSavingToPhotos = false;
  bool _isConfirmingDelete = false;
  final Set<String> _removingTaskIds = <String>{};

  @override
  void initState() {
    super.initState();
    widget.manager.addListener(_rebuildSections);
    _rebuildSections();
  }

  @override
  void didUpdateWidget(DownloadListPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager)) {
      oldWidget.manager.removeListener(_rebuildSections);
      widget.manager.addListener(_rebuildSections);
      _rebuildSections();
    }
  }

  @override
  void dispose() {
    widget.manager.removeListener(_rebuildSections);
    if (_removingTaskIds.isNotEmpty) {
      final pendingIds = List<String>.of(_removingTaskIds);
      _removingTaskIds.clear();
      for (final id in pendingIds) {
        widget.manager.removeTask(id);
      }
    }
    super.dispose();
  }

  void _rebuildSections() {
    final allTasks = widget.manager.tasks;
    final liveIds = <String>{for (final task in allTasks) task.id};
    _removingTaskIds.retainAll(liveIds);
    final counts = <DownloadFilter, int>{
      const DownloadFilterAll(): allTasks.length,
    };
    for (final task in allTasks) {
      final key = DownloadFilterCategory(task.state.category);
      counts[key] = (counts[key] ?? 0) + 1;
    }

    final filtered = allTasks.where(_selectedFilter.matches).toList();
    final built = <_DownloadSection>[];
    for (final category in DownloadStatusCategory.values) {
      final group = filtered
          .where((task) => task.state.category == category)
          .toList();
      if (category == DownloadStatusCategory.finished) {
        group.sort((a, b) => _sortTimestamp(b).compareTo(_sortTimestamp(a)));
      }
      if (group.isNotEmpty) {
        built.add(_DownloadSection(category: category, tasks: group));
      }
    }

    if (!mounted) {
      _totalTaskCount = allTasks.length;
      _filterCounts = counts;
      _sections = built;
      return;
    }
    setState(() {
      _totalTaskCount = allTasks.length;
      _filterCounts = counts;
      _sections = built;
    });
  }

  static DateTime _sortTimestamp(DownloadTaskRecord task) {
    return switch (task.state) {
      DownloadTaskCompleted(:final completedAt) => completedAt,
      DownloadTaskFailed(:final failedAt) => failedAt,
      DownloadTaskQueued() || DownloadTaskDownloading() => task.createdAt,
    };
  }

  void _beginAnimatedRemoval(String taskId) {
    if (_removingTaskIds.contains(taskId)) return;
    if (!mounted || (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      widget.manager.removeTask(taskId);
      return;
    }
    setState(() => _removingTaskIds.add(taskId));
  }

  void _completeAnimatedRemoval(String taskId) {
    _removingTaskIds.remove(taskId);
    widget.manager.removeTask(taskId);
  }

  void _handleTaskTapped(DownloadTaskRecord task) {
    switch (task.state) {
      case DownloadTaskCompleted():
        final file = widget.manager.localFile(task);
        if (file == null) {
          unawaited(_presentAlert(title: '无法播放', message: '本地视频文件不存在。'));
          return;
        }
        widget.onPlayVideo?.call(task, file);

      case DownloadTaskFailed(:final reason):
        unawaited(
          showGlassConfirmationDialog<void>(
            context: context,
            title: '下载失败',
            message: '${task.displayTitle}\n$reason',
            cancelLabel: '取消',
            actions: <GlassConfirmationDialogAction>[
              GlassConfirmationDialogAction(
                label: '重试',
                onPressed: () => widget.manager.retryTask(task.id),
              ),
              GlassConfirmationDialogAction(
                label: '删除',
                isDestructive: true,
                onPressed: () => _beginAnimatedRemoval(task.id),
              ),
            ],
          ),
        );

      case DownloadTaskQueued():
      case DownloadTaskDownloading():
        break;
    }
  }

  void _confirmDelete(DownloadTaskRecord task) {
    if (_isConfirmingDelete || !mounted) return;
    _isConfirmingDelete = true;
    final title = task.state.isCompleted || task.state.isFailed
        ? '删除视频'
        : '取消下载';
    final message = task.state.isCompleted
        ? '确定要删除「${task.displayTitle}」及其本地视频文件吗？'
        : '确定要移除「${task.displayTitle}」吗？';
    unawaited(
      showGlassConfirmationDialog<void>(
        context: context,
        title: title,
        message: message,
        cancelLabel: '取消',
        actions: <GlassConfirmationDialogAction>[
          GlassConfirmationDialogAction(
            label: title,
            isDestructive: true,
            onPressed: () => _beginAnimatedRemoval(task.id),
          ),
        ],
      ).whenComplete(() {
        _isConfirmingDelete = false;
      }),
    );
  }

  Future<void> _saveToPhotos(DownloadTaskRecord task) async {
    if (_isSavingToPhotos || !mounted) return;
    final file = widget.manager.localFile(task);
    if (file == null) {
      await _presentAlert(title: '无法保存', message: '本地视频文件不存在。');
      return;
    }

    _isSavingToPhotos = true;
    final statusNotifier = ValueNotifier<_GallerySaveStatus>((
      title: '正在保存到相册',
      message: task.displayTitle,
      done: false,
    ));
    final rootNavigator = Navigator.of(context, rootNavigator: true);

    final dialogFuture = showCupertinoDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => ValueListenableBuilder<_GallerySaveStatus>(
        valueListenable: statusNotifier,
        builder: (dialogContext, status, _) => PopScope(
          canPop: status.done,
          child: GlassDialog(
            title: status.title,
            message: status.message,
            content: status.done
                ? null
                : const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: CupertinoActivityIndicator(),
                  ),
            actions: status.done
                ? <GlassDialogAction>[
                    GlassDialogAction(
                      label: '好',
                      isPrimary: true,
                      onPressed: () => Navigator.of(dialogContext).pop(),
                    ),
                  ]
                : const <GlassDialogAction>[
                    GlassDialogAction(label: '请稍候', onPressed: null),
                  ],
          ),
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    unawaited(dialogFuture);

    var showPermissionDialog = false;
    try {
      final friendlyName = PhotoVideoSaver.friendlyFileNameFor(task, file);
      await PhotoVideoSaver.save(
        file,
        displayName: friendlyName,
        onProgress: (progress) {
          if (statusNotifier.value.done) return;
          statusNotifier.value = switch (progress.stage) {
            PhotoVideoSaveStage.remuxing => (
              title: '正在转换为 MP4',
              message: '正在封装视频 · ${progress.percent}%',
              done: false,
            ),
            PhotoVideoSaveStage.saving => (
              title: '正在保存到相册',
              message: task.displayTitle,
              done: false,
            ),
          };
        },
      );
      statusNotifier.value = (
        title: '已保存到相册',
        message: '「${task.displayTitle}」已写入系统相册。',
        done: true,
      );
    } on PhotoVideoSavePermissionDeniedException {
      showPermissionDialog = true;
      if (rootNavigator.canPop()) {
        rootNavigator.pop();
      }
    } catch (error, stack) {
      BgmDownload.logger.e(
        'Failed to save video to gallery for task ${task.id}',
        error: error,
        stackTrace: stack,
      );
      statusNotifier.value = (
        title: '保存到相册失败',
        message: '无法转换或保存此视频，建议改用“保存到系统文件”。',
        done: true,
      );
    } finally {
      await dialogFuture;
      statusNotifier.dispose();
      _isSavingToPhotos = false;
    }

    if (showPermissionDialog && mounted) {
      await GlassDialog.show<void>(
        context: context,
        title: '没有相册权限',
        message: '请在系统设置中允许访问存储权限以保存视频。',
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(),
          ),
          GlassDialogAction(
            label: '前往设置',
            isPrimary: true,
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(PhotoVideoSaver.openAppSettings());
            },
          ),
        ],
      );
    }
  }

  Future<void> _saveToFiles(DownloadTaskRecord task) async {
    final file = widget.manager.localFile(task);
    if (file == null) {
      await _presentAlert(title: '无法保存', message: '本地视频文件不存在。');
      return;
    }
    try {
      final fileName = PhotoVideoSaver.friendlyFileNameFor(task, file);
      final mimeType = PhotoVideoSaver.mimeTypeForExtension(fileName);
      await PhotoVideoSaver.saveToSystemFiles(
        file,
        fileName: fileName,
        mimeType: mimeType,
      );
    } catch (error, stack) {
      BgmDownload.logger.e(
        'Failed to save video to system files for task ${task.id}',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        await _presentAlert(title: '导出失败', message: error.toString());
      }
    }
  }

  Future<void> _shareVideo(DownloadTaskRecord task) async {
    final file = widget.manager.localFile(task);
    if (file == null) {
      await _presentAlert(title: '无法分享', message: '本地视频文件不存在。');
      return;
    }
    try {
      final fileName = PhotoVideoSaver.friendlyFileNameFor(task, file);
      final mimeType = PhotoVideoSaver.mimeTypeForExtension(fileName);
      final ok = await PhotoVideoSaver.shareVideo(
        file,
        friendlyFileName: fileName,
        mimeType: mimeType,
      );
      if (!ok && mounted) {
        await _presentAlert(title: '分享失败', message: '无法调起系统分享面板。');
      }
    } catch (error, stack) {
      BgmDownload.logger.e(
        'Failed to share video for task ${task.id}',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        await _presentAlert(title: '分享失败', message: '无法准备分享文件。');
      }
    }
  }

  Future<void> _presentAlert({
    required String title,
    required String message,
  }) async {
    if (!mounted) return;
    await GlassDialog.show<void>(
      context: context,
      title: title,
      message: message,
      actions: <GlassDialogAction>[
        GlassDialogAction(
          label: '好',
          isPrimary: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaPadding = MediaQuery.paddingOf(context);
    final topInset = mediaPadding.top + _appBarToolbarHeight;
    final systemBackground = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final groupedBackground = CupertinoColors.systemGroupedBackground
        .resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);

    return GlassScaffold(
      backgroundColor: systemBackground,
      topEdgeFade: false,
      appBar: GlassAppBar(
        title: const Text('缓存下载'),
        toolbarHeight: _appBarToolbarHeight,
        surfaceStyle: GlassAppBarSurfaceStyle.transparent,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: Material(
        type: MaterialType.transparency,
        child: Column(
          children: <Widget>[
            SizedBox(height: topInset),
            DownloadStatusFilterBar(
              selectedFilter: _selectedFilter,
              counts: _filterCounts,
              onSelectFilter: (filter) {
                _selectedFilter = filter;
                _rebuildSections();
              },
            ),
            Expanded(
              child: ColoredBox(
                color: groupedBackground,
                child: _sections.isEmpty
                    ? _buildEmptyState(
                        secondaryLabel: secondaryLabel,
                        tertiaryLabel: tertiaryLabel,
                        bottomPadding: mediaPadding.bottom,
                      )
                    : GlassSwipeActionScope(
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(
                            parent: BouncingScrollPhysics(),
                          ),
                          slivers: <Widget>[
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 12),
                            ),
                            for (
                              var i = 0;
                              i < _sections.length;
                              i++
                            ) ...<Widget>[
                              if (i > 0)
                                const SliverToBoxAdapter(
                                  child: SizedBox(height: 16),
                                ),
                              SliverToBoxAdapter(
                                child: GlassGroupedSection(
                                  surfaceStyle: GlassSurfaceStyle.solid,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  header: Text(
                                    _sections[i].category.displayName,
                                  ),
                                  children: <Widget>[
                                    for (final record in _sections[i].tasks)
                                      DownloadTaskTile(
                                        key: ValueKey<String>(record.id),
                                        task: record,
                                        manager: widget.manager,
                                        isRemoving: _removingTaskIds.contains(
                                          record.id,
                                        ),
                                        onRemoveAnimationCompleted: () =>
                                            _completeAnimatedRemoval(record.id),
                                        onTap: () => _handleTaskTapped(record),
                                        onCancel: () =>
                                            _beginAnimatedRemoval(record.id),
                                        onRetry: () =>
                                            widget.manager.retryTask(record.id),
                                        onDelete: () => _confirmDelete(record),
                                        onSaveToPhotos: () =>
                                            unawaited(_saveToPhotos(record)),
                                        onSaveToFiles: () =>
                                            unawaited(_saveToFiles(record)),
                                        onShare: () =>
                                            unawaited(_shareVideo(record)),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: mediaPadding.bottom + 24.0,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState({
    required Color secondaryLabel,
    required Color tertiaryLabel,
    required double bottomPadding,
  }) {
    final isAllEmpty = _totalTaskCount == 0;
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(32, 0, 32, bottomPadding + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              CupertinoIcons.arrow_down_circle,
              size: 36,
              color: tertiaryLabel,
            ),
            const SizedBox(height: 8),
            Text(
              isAllEmpty ? '暂无下载任务' : '暂无「${_selectedFilter.displayName}」任务',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: secondaryLabel,
              ),
            ),
            if (isAllEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '在番剧播放页点击右上角下载图标即可缓存剧集',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: tertiaryLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
