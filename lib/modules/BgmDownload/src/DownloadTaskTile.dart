// BgmDownload
// List row rendering downloading, queued, completed, and failed download tasks.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'DownloadManager.dart';
import 'DownloadModels.dart';

/// Displays a single [DownloadTaskRecord] and subscribes to throttled progress
/// events for active tasks without forcing the enclosing list to rebuild.
class DownloadTaskTile extends StatefulWidget {
  final DownloadTaskRecord task;
  final DownloadManager manager;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onDelete;
  final VoidCallback onSaveToPhotos;
  final VoidCallback onSaveToFiles;
  final VoidCallback onShare;
  final VoidCallback? onTap;
  final bool isRemoving;
  final VoidCallback? onRemoveAnimationCompleted;

  const DownloadTaskTile({
    super.key,
    required this.task,
    required this.manager,
    required this.onCancel,
    required this.onRetry,
    required this.onDelete,
    required this.onSaveToPhotos,
    required this.onSaveToFiles,
    required this.onShare,
    this.onTap,
    this.isRemoving = false,
    this.onRemoveAnimationCompleted,
  });

  @override
  State<DownloadTaskTile> createState() => _DownloadTaskTileState();
}

class _DownloadTaskTileState extends State<DownloadTaskTile>
    with SingleTickerProviderStateMixin {
  static const Duration _removeAnimationDuration = Duration(milliseconds: 260);

  late DownloadTaskState _state;
  StreamSubscription<DownloadTaskProgressEvent>? _progressSub;
  AnimationController? _removeController;
  CurvedAnimation? _removeCurve;
  bool _hasStartedRemove = false;

  @override
  void initState() {
    super.initState();
    _state = widget.task.state;
    _subscribeIfActive();
    if (widget.isRemoving) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startRemoveAnimation();
      });
    }
  }

  @override
  void didUpdateWidget(DownloadTaskTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final taskChanged =
        oldWidget.task.id != widget.task.id ||
        oldWidget.task.state != widget.task.state;
    final managerChanged = !identical(oldWidget.manager, widget.manager);
    if (taskChanged) {
      _state = widget.task.state;
    }
    if (taskChanged || managerChanged) {
      _unsubscribe();
      _subscribeIfActive();
    }
    if (widget.isRemoving && !oldWidget.isRemoving) {
      _startRemoveAnimation();
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    _removeCurve?.dispose();
    _removeController?.dispose();
    super.dispose();
  }

  void _startRemoveAnimation() {
    if (_hasStartedRemove || !mounted) return;
    _hasStartedRemove = true;
    _unsubscribe();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onRemoveAnimationCompleted?.call();
      });
      return;
    }
    final controller = _removeController ??= AnimationController(
      vsync: this,
      duration: _removeAnimationDuration,
    );
    _removeCurve ??= CurvedAnimation(
      parent: controller,
      curve: Curves.easeInOutCubic,
    );
    setState(() {});
    unawaited(
      controller.forward().then((_) {
        if (mounted) {
          widget.onRemoveAnimationCompleted?.call();
        }
      }),
    );
  }

  void _subscribeIfActive() {
    if (!_state.isActive) return;
    _progressSub = widget.manager.progressStream.listen((event) {
      if (event.id != widget.task.id || !mounted) return;
      if (event.state is DownloadTaskDownloading) {
        setState(() => _state = event.state);
      }
    });
  }

  void _unsubscribe() {
    unawaited(_progressSub?.cancel());
    _progressSub = null;
  }

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final blue = CupertinoColors.systemBlue.resolveFrom(context);
    final orange = CupertinoColors.systemOrange.resolveFrom(context);
    final red = CupertinoColors.systemRed.resolveFrom(context);
    final state = _state;
    final sourceSubtitle = widget.task.sourceSubtitle;

    final IconData leadingIcon;
    final Color leadingColor;
    switch (state) {
      case DownloadTaskDownloading():
        leadingIcon = CupertinoIcons.arrow_down_circle_fill;
        leadingColor = blue;
      case DownloadTaskQueued():
        leadingIcon = CupertinoIcons.clock_fill;
        leadingColor = orange;
      case DownloadTaskCompleted():
        leadingIcon = CupertinoIcons.play_rectangle_fill;
        leadingColor = blue;
      case DownloadTaskFailed():
        leadingIcon = CupertinoIcons.exclamationmark_circle_fill;
        leadingColor = red;
    }

    final deleteLabel = state.isCompleted || state.isFailed ? '删除' : '取消';
    final groupedBackground = CupertinoColors.systemGroupedBackground
        .resolveFrom(context);

    Widget tile = GlassListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      leading: SizedBox(
        width: 28,
        height: 28,
        child: Icon(leadingIcon, size: 24, color: leadingColor),
      ),
      title: Text(
        widget.task.displayTitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: labelColor,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (sourceSubtitle.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              sourceSubtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: secondaryLabel),
            ),
          ],
          const SizedBox(height: 4),
          _buildStateDetail(context, state, blue, orange, red, secondaryLabel),
        ],
      ),
      trailing: _buildTrailingActions(
        context,
        state,
        blue: blue,
        red: red,
        secondaryLabel: secondaryLabel,
        tertiaryLabel: tertiaryLabel,
      ),
      onTap: state.isCompleted || state.isFailed ? widget.onTap : null,
      swipeSlotBackgroundColor: groupedBackground,
      trailingSwipeActions: <GlassSwipeAction>[
        GlassSwipeAction(
          icon: const Icon(CupertinoIcons.trash),
          label: Text(deleteLabel),
          isDestructive: true,
          onTap: widget.onDelete,
        ),
      ],
      contextMenuActions: _buildContextMenuActions(state),
    );

    final removeCurve = _removeCurve;
    if (removeCurve != null) {
      tile = IgnorePointer(
        child: AnimatedBuilder(
          animation: removeCurve,
          builder: (context, child) {
            final t = removeCurve.value.clamp(0.0, 1.0);
            return ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: 1.0 - t,
                child: FractionalTranslation(
                  translation: Offset(-0.18 * t, 0.0),
                  child: Opacity(opacity: 1.0 - t, child: child),
                ),
              ),
            );
          },
          child: tile,
        ),
      );
    }

    return tile;
  }

  Widget _buildStateDetail(
    BuildContext context,
    DownloadTaskState state,
    Color blue,
    Color orange,
    Color red,
    Color secondaryLabel,
  ) {
    const tabular = <FontFeature>[FontFeature.tabularFigures()];
    switch (state) {
      case DownloadTaskDownloading(
        :final phase,
        :final progress,
        :final downloadedBytes,
        :final totalBytes,
      ):
        final clamped = progress.clamp(0.0, 1.0);
        final String statusText;
        final String? percentText;
        switch (phase) {
          case DownloadActivePhase.resolving:
            statusText = phase.displayTitle;
            percentText = null;
          case DownloadActivePhase.downloading:
            final downloadedText = formatDownloadBytes(downloadedBytes);
            if (totalBytes != null && totalBytes > 0) {
              statusText =
                  '已下载 $downloadedText / ${formatDownloadBytes(totalBytes)}';
            } else {
              statusText = downloadedBytes > 0
                  ? '已下载 $downloadedText'
                  : '正在连接…';
            }
            percentText = '${(clamped * 100).round()}%';
          case DownloadActivePhase.remuxing:
            statusText = phase.displayTitle;
            percentText = '${(clamped * 100).round()}%';
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 2),
            _LinearProgressTrack(
              value: phase == DownloadActivePhase.resolving ? 0.0 : clamped,
              color: blue,
              trackColor: CupertinoColors.tertiarySystemFill.resolveFrom(
                context,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Expanded(
                  child: Text(
                    statusText,
                    style: TextStyle(
                      fontSize: 12,
                      color: secondaryLabel,
                      fontFeatures: tabular,
                    ),
                  ),
                ),
                if (percentText != null) ...<Widget>[
                  const SizedBox(width: 8),
                  Text(
                    percentText,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: blue,
                      fontFeatures: tabular,
                    ),
                  ),
                ],
              ],
            ),
          ],
        );

      case DownloadTaskQueued():
        return Text(
          '即将开始下载',
          style: TextStyle(fontSize: 12, color: orange, fontFeatures: tabular),
        );

      case DownloadTaskCompleted(:final fileSize):
        return Text(
          '已完成 · ${formatDownloadBytes(fileSize)}',
          style: TextStyle(
            fontSize: 12,
            color: secondaryLabel,
            fontFeatures: tabular,
          ),
        );

      case DownloadTaskFailed(:final reason):
        return Text(
          '下载失败：$reason',
          style: TextStyle(fontSize: 12, color: red, fontFeatures: tabular),
        );
    }
  }

  Widget _buildPlainIconButton({
    required IconData icon,
    required double iconSize,
    required Color color,
    required String semanticLabel,
    required VoidCallback onPressed,
  }) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: onPressed,
        child: Icon(icon, size: iconSize, color: color),
      ),
    );
  }

  Widget _buildTrailingActions(
    BuildContext context,
    DownloadTaskState state, {
    required Color blue,
    required Color red,
    required Color secondaryLabel,
    required Color tertiaryLabel,
  }) {
    switch (state) {
      case DownloadTaskDownloading():
      case DownloadTaskQueued():
        return _buildPlainIconButton(
          icon: CupertinoIcons.xmark_circle_fill,
          iconSize: 24,
          color: tertiaryLabel,
          semanticLabel: '取消下载',
          onPressed: widget.onCancel,
        );

      case DownloadTaskCompleted():
        return GlassMenu(
          menuSemanticLabel: '更多操作',
          useRootOverlay: true,
          autoAdjustToScreen: true,
          menuWidth: 200,
          menuPadding: const EdgeInsets.all(12),
          items: <Widget>[
            GlassMenuItem(
              title: '保存到相册',
              icon: const Icon(CupertinoIcons.photo_on_rectangle),
              onTap: widget.onSaveToPhotos,
            ),
            GlassMenuItem(
              title: '保存到系统文件',
              icon: const Icon(CupertinoIcons.folder),
              onTap: widget.onSaveToFiles,
            ),
            GlassMenuItem(
              title: '分享',
              icon: const Icon(CupertinoIcons.share),
              onTap: widget.onShare,
            ),
            const GlassMenuDivider(),
            GlassMenuItem(
              title: '删除',
              icon: const Icon(CupertinoIcons.trash),
              isDestructive: true,
              onTap: widget.onDelete,
            ),
          ],
          triggerBuilder: (context, toggleMenu) => _buildPlainIconButton(
            icon: CupertinoIcons.ellipsis_circle,
            iconSize: 26,
            color: secondaryLabel,
            semanticLabel: '更多操作',
            onPressed: toggleMenu,
          ),
        );

      case DownloadTaskFailed():
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _buildPlainIconButton(
              icon: CupertinoIcons.arrow_clockwise_circle,
              iconSize: 24,
              color: blue,
              semanticLabel: '重试下载',
              onPressed: widget.onRetry,
            ),
            _buildPlainIconButton(
              icon: CupertinoIcons.trash_circle,
              iconSize: 24,
              color: red,
              semanticLabel: '删除任务',
              onPressed: widget.onDelete,
            ),
          ],
        );
    }
  }

  List<GlassContextMenuAction> _buildContextMenuActions(
    DownloadTaskState state,
  ) {
    switch (state) {
      case DownloadTaskCompleted():
        return <GlassContextMenuAction>[
          GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.photo_on_rectangle),
            onPressed: widget.onSaveToPhotos,
            child: const Text('保存到相册'),
          ),
          GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.folder),
            onPressed: widget.onSaveToFiles,
            child: const Text('保存到系统文件'),
          ),
          GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.share),
            onPressed: widget.onShare,
            child: const Text('分享'),
          ),
          GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.trash),
            isDestructive: true,
            onPressed: widget.onDelete,
            child: const Text('删除'),
          ),
        ];

      case DownloadTaskFailed():
        return <GlassContextMenuAction>[
          GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.arrow_clockwise),
            onPressed: widget.onRetry,
            child: const Text('重试'),
          ),
          GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.trash),
            isDestructive: true,
            onPressed: widget.onDelete,
            child: const Text('删除'),
          ),
        ];

      case DownloadTaskQueued():
      case DownloadTaskDownloading():
        return <GlassContextMenuAction>[
          GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.xmark_circle),
            isDestructive: true,
            onPressed: widget.onCancel,
            child: const Text('取消下载'),
          ),
        ];
    }
  }
}

class _LinearProgressTrack extends StatelessWidget {
  final double value;
  final Color color;
  final Color trackColor;

  const _LinearProgressTrack({
    required this.value,
    required this.color,
    required this.trackColor,
  });

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 4,
        child: ColoredBox(
          color: trackColor,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: clamped,
              heightFactor: 1.0,
              child: ColoredBox(color: color),
            ),
          ),
        ),
      ),
    );
  }
}
