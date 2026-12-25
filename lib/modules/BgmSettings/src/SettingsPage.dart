// BgmSettings
// Basic app information, update check, official website entry, and log settings.
// TODO: Implement 关于应用, 导入导出, 自动检查更新, and 开源 groups.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../BgmLogger/BgmLogger.dart';

/// Host-provided entry points for miscellaneous tools in Settings.
///
/// `BgmSettings` deliberately does not depend on feature modules; the app layer
/// wires these closures and leaves them `null` when unavailable.
class SettingsMiscActions {
  final VoidCallback? onOpenURLRewrite;
  final Future<void> Function()? onClearWebViewCache;

  const SettingsMiscActions({this.onOpenURLRewrite, this.onClearWebViewCache});
}

/// Settings tab entry page.
class SettingsPage extends StatefulWidget {
  final LogFileStore? logStore;
  final SettingsMiscActions? miscActions;
  final ScrollController? scrollController;
  final double? topInset;
  final double? bottomInset;

  const SettingsPage({
    super.key,
    this.logStore,
    this.miscActions,
    this.scrollController,
    this.topInset,
    this.bottomInset,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const double _appBarToolbarHeight = 60.0;
  static const double _defaultBottomBarInset = 86.0;
  static final BgmLogger _logger = BgmLogger.module('BgmSettings');

  late LogFileStore _logStore;
  late ScrollController _scrollController;
  late bool _ownsScrollController;

  StreamSubscription<void>? _clearSubscription;
  StreamSubscription<void>? _pruneSubscription;

  bool _isLoggingEnabled = true;
  int _retentionHours = LogRetentionPolicy.defaultAgeHours;
  int _loggingToggleGeneration = 0;
  bool _isClearingWebViewCache = false;

  @override
  void initState() {
    super.initState();
    _attachScrollController(widget.scrollController);
    _attachLogStore(widget.logStore ?? LogFileStore.shared);
    _syncLogState();
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.scrollController, oldWidget.scrollController)) {
      _detachScrollController();
      _attachScrollController(widget.scrollController);
    }
    final nextStore = widget.logStore ?? LogFileStore.shared;
    if (!identical(nextStore, _logStore)) {
      _detachLogStore();
      _attachLogStore(nextStore);
      _syncLogState();
    }
  }

  @override
  void dispose() {
    _detachLogStore();
    _detachScrollController();
    super.dispose();
  }

  void _attachScrollController(ScrollController? external) {
    _ownsScrollController = external == null;
    _scrollController = external ?? ScrollController();
  }

  void _detachScrollController() {
    if (_ownsScrollController) {
      _scrollController.dispose();
    }
  }

  void _attachLogStore(LogFileStore store) {
    _logStore = store;
    _clearSubscription = _logStore.onDidClear.listen((_) {
      if (mounted) {
        _syncLogStateIfChanged();
      }
    });
    _pruneSubscription = _logStore.onDidPrune.listen((_) {
      if (mounted) {
        _syncLogStateIfChanged();
      }
    });
  }

  void _detachLogStore() {
    unawaited(_clearSubscription?.cancel());
    _clearSubscription = null;
    unawaited(_pruneSubscription?.cancel());
    _pruneSubscription = null;
  }

  void _syncLogState() {
    _isLoggingEnabled = _logStore.isLoggingEnabled;
    _retentionHours = _logStore.retentionPolicy.maxAgeHours;
  }

  void _syncLogStateIfChanged() {
    final nextEnabled = _logStore.isLoggingEnabled;
    final nextHours = _logStore.retentionPolicy.maxAgeHours;
    if (nextEnabled == _isLoggingEnabled && nextHours == _retentionHours) {
      return;
    }
    setState(() {
      _isLoggingEnabled = nextEnabled;
      _retentionHours = nextHours;
    });
  }

  void _openURLRewrite() {
    final onOpen = widget.miscActions?.onOpenURLRewrite;
    if (onOpen == null) {
      return;
    }
    _logger.i('Opening URL rewrite manager from Settings');
    onOpen();
  }

  Future<void> _confirmClearWebViewCache() async {
    if (_isClearingWebViewCache ||
        widget.miscActions?.onClearWebViewCache == null ||
        !mounted) {
      return;
    }
    await showGlassConfirmationDialog<void>(
      context: context,
      title: '清理 WebView 缓存',
      message: '确定要清理全局 WebView 缓存吗？将清除网页 Cookie、登录状态及本地存储，不影响应用内其他数据。',
      cancelLabel: '取消',
      actions: <GlassConfirmationDialogAction>[
        GlassConfirmationDialogAction(
          label: '清理',
          isDestructive: true,
          onPressed: () => unawaited(_performClearWebViewCache()),
        ),
      ],
    );
  }

  Future<void> _performClearWebViewCache() async {
    final onClear = widget.miscActions?.onClearWebViewCache;
    if (_isClearingWebViewCache || onClear == null || !mounted) {
      return;
    }
    setState(() => _isClearingWebViewCache = true);
    Object? failure;
    try {
      await onClear();
    } catch (error) {
      failure = error;
    }
    if (!mounted) {
      return;
    }
    setState(() => _isClearingWebViewCache = false);
    if (failure != null) {
      _logger.e(
        'Failed to clear global WebView cache from Settings',
        error: failure,
      );
      await GlassDialog.show<void>(
        context: context,
        title: '清理失败',
        message: failure.toString(),
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '好',
            isPrimary: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    } else {
      _logger.i('Cleared global WebView cache from Settings');
      await GlassDialog.show<void>(
        context: context,
        title: '已清理',
        message: '全局 WebView 缓存已清理。',
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '好',
            isPrimary: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    }
  }

  void _handleLoggingSwitchChanged(bool next) {
    final generation = ++_loggingToggleGeneration;
    setState(() => _isLoggingEnabled = next);
    unawaited(_persistLoggingEnabled(next, generation));
  }

  Future<void> _persistLoggingEnabled(bool next, int generation) async {
    try {
      await _logStore.setLoggingEnabled(next);
      if (!next) {
        _logger.i('Logging disabled from Settings; existing logs removed');
      }
      if (!mounted || generation != _loggingToggleGeneration) {
        return;
      }
      _syncLogStateIfChanged();
    } catch (_) {
      if (!mounted || generation != _loggingToggleGeneration) {
        return;
      }
      _syncLogStateIfChanged();
      await GlassDialog.show<void>(
        context: context,
        title: '操作失败',
        message: '无法更新日志开关，请稍后重试。',
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '好',
            isPrimary: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    }
  }

  Future<void> _openLogViewer() async {
    if (!_isLoggingEnabled) {
      return;
    }
    _logger.i('Opening log viewer from Settings');
    await Navigator.of(context).push(
      GlassPageRoute<void>(builder: (_) => LogViewerPage(store: _logStore)),
    );
    if (mounted) {
      setState(_syncLogState);
    }
  }

  void _stepRetentionHours(int delta) {
    if (!_isLoggingEnabled) {
      return;
    }
    final nextHours = _retentionHours + delta;
    if (nextHours < LogRetentionPolicy.minAgeHours) {
      return;
    }
    unawaited(HapticFeedback.lightImpact());
    setState(() => _retentionHours = nextHours);
    unawaited(_logStore.setRetentionHours(nextHours));
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemGroupedBackground.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final systemBlue = CupertinoColors.systemBlue.resolveFrom(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final topInset =
        widget.topInset ?? (mediaPadding.top + _appBarToolbarHeight + 12.0);
    final bottomInset =
        widget.bottomInset ?? (mediaPadding.bottom + _defaultBottomBarInset);
    final showURLRewrite = widget.miscActions?.onOpenURLRewrite != null;
    final showClearWebViewCache =
        widget.miscActions?.onClearWebViewCache != null;
    final showMiscSection = showURLRewrite || showClearWebViewCache;

    return Material(
      type: MaterialType.transparency,
      child: ColoredBox(
        color: backgroundColor,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: <Widget>[
            SliverToBoxAdapter(child: SizedBox(height: topInset)),
            // TODO: Add 关于应用, 导入导出, 自动检查更新, and 开源 groups.
            if (showMiscSection) ...<Widget>[
              SliverToBoxAdapter(
                child: GlassGroupedSection(
                  surfaceStyle: GlassSurfaceStyle.solid,
                  header: const Text('杂项'),
                  children: <Widget>[
                    if (showURLRewrite)
                      GlassListTile(
                        leading: Icon(
                          CupertinoIcons.arrow_right_arrow_left,
                          color: systemBlue,
                        ),
                        title: const Text('URL 重写'),
                        titleStyle: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                          color: labelColor,
                        ),
                        trailing: GlassListTile.chevron,
                        onTap: _openURLRewrite,
                      ),
                    if (showClearWebViewCache)
                      GlassListTile(
                        leading: Icon(
                          CupertinoIcons.trash,
                          color: _isClearingWebViewCache
                              ? tertiaryLabel
                              : systemBlue,
                        ),
                        title: const Text('清理 WebView 缓存'),
                        titleStyle: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                          color: _isClearingWebViewCache
                              ? secondaryLabel
                              : labelColor,
                        ),
                        subtitle: _isClearingWebViewCache
                            ? Text(
                                '正在清理…',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: secondaryLabel,
                                ),
                              )
                            : null,
                        trailing: _isClearingWebViewCache
                            ? const CupertinoActivityIndicator()
                            : null,
                        onTap: _isClearingWebViewCache
                            ? null
                            : () => unawaited(_confirmClearWebViewCache()),
                      ),
                  ],
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
            ],
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('日志'),
                children: <Widget>[
                  GlassListTile(
                    leading: Icon(
                      CupertinoIcons.square_pencil,
                      color: systemBlue,
                    ),
                    title: const Text('启用日志'),
                    titleStyle: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w400,
                      color: labelColor,
                    ),
                    trailing: GlassSwitch(
                      value: _isLoggingEnabled,
                      onChanged: _handleLoggingSwitchChanged,
                    ),
                  ),
                  GlassListTile(
                    leading: Icon(
                      CupertinoIcons.doc_text_search,
                      color: _isLoggingEnabled ? systemBlue : tertiaryLabel,
                    ),
                    title: const Text('查看日志'),
                    titleStyle: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w400,
                      color: _isLoggingEnabled ? labelColor : secondaryLabel,
                    ),
                    trailing: GlassListTile.chevron,
                    onTap: _isLoggingEnabled
                        ? () => unawaited(_openLogViewer())
                        : null,
                  ),
                  _LogRetentionRow(
                    hours: _retentionHours,
                    enabled: _isLoggingEnabled,
                    onDecrease: () => _stepRetentionHours(-1),
                    onIncrease: () => _stepRetentionHours(1),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: bottomInset)),
          ],
        ),
      ),
    );
  }
}

class _LogRetentionRow extends StatelessWidget {
  final int hours;
  final bool enabled;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;

  const _LogRetentionRow({
    required this.hours,
    required this.enabled,
    required this.onDecrease,
    required this.onIncrease,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final systemBlue = CupertinoColors.systemBlue.resolveFrom(context);
    final canDecrease = enabled && hours > LogRetentionPolicy.minAgeHours;

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: <Widget>[
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 28),
              child: Icon(
                CupertinoIcons.clock,
                size: 22,
                color: enabled ? systemBlue : tertiaryLabel,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '日志保留',
                style: TextStyle(
                  fontSize: 16,
                  color: enabled ? labelColor : secondaryLabel,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _RetentionStepButton(
              icon: CupertinoIcons.minus,
              semanticLabel: '减少日志保留',
              valueLabel: '$hours 小时',
              enabled: canDecrease,
              onTap: canDecrease ? onDecrease : null,
            ),
            const SizedBox(width: 10),
            Semantics(
              label: '$hours 小时',
              excludeSemantics: true,
              child: Text(
                '$hours 小时',
                style: TextStyle(
                  fontSize: 16,
                  color: enabled ? labelColor : tertiaryLabel,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            _RetentionStepButton(
              icon: CupertinoIcons.plus,
              semanticLabel: '增加日志保留',
              valueLabel: '$hours 小时',
              enabled: enabled,
              onTap: enabled ? onIncrease : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _RetentionStepButton extends StatefulWidget {
  final IconData icon;
  final String semanticLabel;
  final String valueLabel;
  final bool enabled;
  final VoidCallback? onTap;

  const _RetentionStepButton({
    required this.icon,
    required this.semanticLabel,
    required this.valueLabel,
    required this.enabled,
    this.onTap,
  });

  @override
  State<_RetentionStepButton> createState() => _RetentionStepButtonState();
}

class _RetentionStepButtonState extends State<_RetentionStepButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    final normalFill = CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final pressedFill = Color.fromRGBO(118, 118, 128, isDark ? 0.42 : 0.28);
    final iconColor = widget.enabled
        ? CupertinoColors.systemBlue.resolveFrom(context)
        : CupertinoColors.tertiaryLabel.resolveFrom(context);

    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      value: widget.valueLabel,
      hint: '每次调整 1 小时，超时日志自动删除',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.enabled
            ? (_) => setState(() => _isPressed = true)
            : null,
        onTapUp: widget.enabled
            ? (_) => setState(() => _isPressed = false)
            : null,
        onTapCancel: widget.enabled
            ? () => setState(() => _isPressed = false)
            : null,
        onTap: widget.onTap,
        child: SizedBox(
          width: 28,
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: (_isPressed && widget.enabled)
                    ? pressedFill
                    : normalFill,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Center(
                child: Icon(widget.icon, size: 14, color: iconColor),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
