// BgmSettings
// App information, updates, tools, logging, and open-source notices.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../BgmLogger/BgmLogger.dart';
import 'AppUpdateAlert.dart';
import 'AppUpdateClient.dart';
import 'AppUpdateManifest.dart';
import 'AppUpdatePreferences.dart';
import 'OpenSourceLicensesPage.dart';

/// Host-provided entry points for miscellaneous tools in Settings.
///
/// `BgmSettings` deliberately does not depend on feature modules; the app layer
/// wires these closures and leaves them `null` when unavailable.
class SettingsMiscActions {
  final VoidCallback? onOpenURLRewrite;
  final Future<void> Function()? onClearWebViewCache;

  const SettingsMiscActions({this.onOpenURLRewrite, this.onClearWebViewCache});
}

/// Host-provided entry points for the import/export feature.
///
/// `BgmSettings` deliberately does not depend on `BgmImportExport`; the app
/// layer wires the callbacks to the feature coordinator.
class SettingsImportExportActions {
  final Future<void> Function()? onExport;
  final Future<void> Function()? onImport;

  const SettingsImportExportActions({this.onExport, this.onImport});
}

/// Settings tab entry page.
class SettingsPage extends StatefulWidget {
  final LogFileStore? logStore;
  final AppUpdateClient? updateClient;
  final AppUpdatePreferences updatePreferences;
  final Future<bool> Function(Uri)? onOpenExternalURL;
  final SettingsImportExportActions? importExportActions;
  final SettingsMiscActions? miscActions;
  final ScrollController? scrollController;
  final double? topInset;
  final double? bottomInset;

  const SettingsPage({
    super.key,
    this.logStore,
    this.updateClient,
    this.updatePreferences = AppUpdatePreferences.shared,
    this.onOpenExternalURL,
    this.importExportActions,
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
  static final _websiteURL = Uri.parse('https://mstat.top/bgm_downloader/');
  static final _githubURL = Uri.parse(
    'https://github.com/MSTAT-Lseng/bgm_downloader_v6f',
  );

  late LogFileStore _logStore;
  late ScrollController _scrollController;
  late bool _ownsScrollController;

  StreamSubscription<void>? _clearSubscription;
  StreamSubscription<void>? _pruneSubscription;

  InstalledAppVersion? _installedVersion;
  bool _isCheckingUpdate = false;
  bool? _autoCheckEnabled;
  bool _isSavingAutoCheck = false;
  bool? _moduleCheckEnabled;
  bool _isSavingModuleCheck = false;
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
    unawaited(_loadInstalledVersion());
    unawaited(_loadAutoCheckPreference());
    unawaited(_loadModuleCheckPreference());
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
    if (oldWidget.updatePreferences != widget.updatePreferences) {
      _autoCheckEnabled = null;
      _isSavingAutoCheck = false;
      _moduleCheckEnabled = null;
      _isSavingModuleCheck = false;
      unawaited(_loadAutoCheckPreference());
      unawaited(_loadModuleCheckPreference());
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

  Future<void> _loadInstalledVersion() async {
    final installed = await InstalledAppVersion.read();
    if (mounted) setState(() => _installedVersion = installed);
  }

  Future<void> _checkForUpdate() async {
    final installed = _installedVersion;
    if (_isCheckingUpdate || installed == null) return;
    final version = installed.version;
    if (version == null) {
      await AppUpdateAlert.simple(
        context,
        title: '无法检查更新',
        message: '无法识别当前应用版本。',
      );
      return;
    }

    setState(() => _isCheckingUpdate = true);
    final AppUpdateCheckResult result;
    try {
      result = await (widget.updateClient ?? AppUpdateClient()).checkForUpdate(
        currentVersion: version,
        currentBuild: installed.build,
      );
    } catch (error) {
      _logger.e('App update check failed', error: error);
      if (mounted) {
        unawaited(
          AppUpdateAlert.simple(
            context,
            title: '检查更新失败',
            message: error is AppUpdateError
                ? error.message
                : '无法连接更新服务器，请稍后重试。',
          ),
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _isCheckingUpdate = false);
    }
    if (!mounted) return;
    if (result.updateAvailable) {
      await AppUpdateAlert.updateAvailable(
        context,
        result.manifest,
        onOpenExternalURL: widget.onOpenExternalURL,
      );
    } else {
      await AppUpdateAlert.simple(
        context,
        title: '已是最新版本',
        message:
            '当前版本 ${installed.description}，服务器最新版本 ${result.manifest.version}。',
      );
    }
  }

  Future<void> _loadAutoCheckPreference() async {
    final preferences = widget.updatePreferences;
    var enabled = true;
    try {
      enabled = await preferences.isAutoCheckEnabled;
    } catch (error) {
      _logger.w('Cannot read auto-check preference', error: error);
    }
    if (mounted && preferences == widget.updatePreferences) {
      setState(() => _autoCheckEnabled = enabled);
    }
  }

  Future<void> _setAutoCheckEnabled(bool enabled) async {
    if (_isSavingAutoCheck || _autoCheckEnabled == enabled) return;
    final preferences = widget.updatePreferences;
    final previous = _autoCheckEnabled;
    setState(() {
      _autoCheckEnabled = enabled;
      _isSavingAutoCheck = true;
    });
    try {
      await preferences.setAutoCheckEnabled(enabled);
      _logger.i(
        'Automatic update check ${enabled ? 'enabled' : 'disabled'} from Settings',
      );
    } catch (error) {
      _logger.w('Cannot save auto-check preference', error: error);
      if (!mounted || preferences != widget.updatePreferences) return;
      setState(() => _autoCheckEnabled = previous);
      await AppUpdateAlert.simple(
        context,
        title: '操作失败',
        message: '无法保存自动检查更新设置，请稍后重试。',
      );
    } finally {
      if (mounted && preferences == widget.updatePreferences) {
        setState(() => _isSavingAutoCheck = false);
      }
    }
  }

  Future<void> _loadModuleCheckPreference() async {
    final preferences = widget.updatePreferences;
    var enabled = true;
    try {
      enabled = await preferences.isModuleCheckEnabled;
    } catch (error) {
      _logger.w('Cannot read module-check preference', error: error);
    }
    if (mounted && preferences == widget.updatePreferences) {
      setState(() => _moduleCheckEnabled = enabled);
    }
  }

  Future<void> _setModuleCheckEnabled(bool enabled) async {
    if (_isSavingModuleCheck || _moduleCheckEnabled == enabled) return;
    final preferences = widget.updatePreferences;
    final previous = _moduleCheckEnabled;
    setState(() {
      _moduleCheckEnabled = enabled;
      _isSavingModuleCheck = true;
    });
    try {
      await preferences.setModuleCheckEnabled(enabled);
      _logger.i(
        'Module update check ${enabled ? 'enabled' : 'disabled'} from Settings',
      );
    } catch (error) {
      _logger.w('Cannot save module-check preference', error: error);
      if (!mounted || preferences != widget.updatePreferences) return;
      setState(() => _moduleCheckEnabled = previous);
      await AppUpdateAlert.simple(
        context,
        title: '操作失败',
        message: '无法保存检查模块更新设置，请稍后重试。',
      );
    } finally {
      if (mounted && preferences == widget.updatePreferences) {
        setState(() => _isSavingModuleCheck = false);
      }
    }
  }

  Widget _updateSwitch({
    required bool? value,
    required bool saving,
    required String hint,
    required ValueChanged<bool> onChanged,
  }) {
    // Mount the switch at its saved position without animating a default value.
    if (value == null) return const SizedBox(width: 63, height: 28);

    // Disabling GlassSwitch during a write cancels the release animation.
    return IgnorePointer(
      ignoring: saving,
      child: Semantics(
        hint: hint,
        child: GlassSwitch(value: value, onChanged: onChanged),
      ),
    );
  }

  Future<void> _openLink(Uri url, String failureTitle) async {
    _logger.i('Opening external link from Settings: $url');
    try {
      if (await widget.onOpenExternalURL?.call(url) ?? false) return;
    } on Exception catch (error) {
      _logger.w('Failed to open $url', error: error);
    }
    if (!mounted) return;
    await AppUpdateAlert.simple(
      context,
      title: failureTitle,
      message: '请稍后重试。',
    );
  }

  void _openLicenses() {
    _logger.i('Opening open source licenses from Settings');
    Navigator.of(context).push(
      GlassPageRoute<void>(builder: (_) => const OpenSourceLicensesPage()),
    );
  }

  void _openURLRewrite() {
    final onOpen = widget.miscActions?.onOpenURLRewrite;
    if (onOpen == null) {
      return;
    }
    _logger.i('Opening URL rewrite manager from Settings');
    onOpen();
  }

  void _exportData() {
    final onExport = widget.importExportActions?.onExport;
    if (onExport == null) return;
    _logger.i('Starting data export from Settings');
    unawaited(onExport());
  }

  void _importData() {
    final onImport = widget.importExportActions?.onImport;
    if (onImport == null) return;
    _logger.i('Starting data import from Settings');
    unawaited(onImport());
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
    final showImportExport =
        widget.importExportActions?.onExport != null &&
        widget.importExportActions?.onImport != null;
    final canCheck = _installedVersion != null && !_isCheckingUpdate;
    final rowTitle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      color: labelColor,
    );
    final rowDetail = TextStyle(fontSize: 13.5, color: secondaryLabel);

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
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('关于应用'),
                children: <Widget>[
                  GlassListTile(
                    leading: Icon(
                      CupertinoIcons.info_circle,
                      color: systemBlue,
                    ),
                    title: const Text('应用版本'),
                    titleStyle: rowTitle,
                    subtitle: Text(
                      _installedVersion?.description ?? '…',
                      style: rowDetail,
                    ),
                  ),
                  Semantics(
                    link: true,
                    hint: '在浏览器中打开官方网站',
                    child: GlassListTile(
                      leading: Icon(CupertinoIcons.globe, color: systemBlue),
                      title: const Text('官方网站'),
                      titleStyle: rowTitle,
                      trailing: GlassListTile.chevron,
                      onTap: () => unawaited(_openLink(_websiteURL, '无法打开网站')),
                    ),
                  ),
                ],
              ),
            ),
            if (showImportExport) ...<Widget>[
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              SliverToBoxAdapter(
                child: GlassGroupedSection(
                  surfaceStyle: GlassSurfaceStyle.solid,
                  header: const Text('导入导出'),
                  children: <Widget>[
                    GlassListTile(
                      leading: Icon(
                        CupertinoIcons.arrow_up_circle,
                        color: systemBlue,
                      ),
                      title: const Text('导出数据'),
                      titleStyle: rowTitle,
                      subtitle: Text('个人配置和搜索源模块', style: rowDetail),
                      onTap: _exportData,
                    ),
                    GlassListTile(
                      leading: Icon(
                        CupertinoIcons.arrow_down_circle,
                        color: systemBlue,
                      ),
                      title: const Text('导入数据'),
                      titleStyle: rowTitle,
                      subtitle: Text('恢复导出的压缩包', style: rowDetail),
                      onTap: _importData,
                    ),
                  ],
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('更新'),
                children: <Widget>[
                  Semantics(
                    button: true,
                    enabled: canCheck,
                    hint: '连接服务器查询是否有新版本',
                    child: GlassListTile(
                      leading: Icon(
                        CupertinoIcons.arrow_2_circlepath,
                        color: canCheck ? systemBlue : tertiaryLabel,
                      ),
                      title: const Text('检查更新'),
                      titleStyle: canCheck
                          ? rowTitle
                          : rowTitle.copyWith(color: secondaryLabel),
                      subtitle: _isCheckingUpdate
                          ? Text('正在检查…', style: rowDetail)
                          : null,
                      trailing: _isCheckingUpdate
                          ? const CupertinoActivityIndicator()
                          : null,
                      onTap: canCheck
                          ? () => unawaited(_checkForUpdate())
                          : null,
                    ),
                  ),
                  GlassListTile(
                    leading: Icon(
                      CupertinoIcons.arrow_down_circle,
                      color: systemBlue,
                    ),
                    title: const Text('自动检查更新'),
                    titleStyle: rowTitle,
                    trailing: _updateSwitch(
                      value: _autoCheckEnabled,
                      saving: _isSavingAutoCheck,
                      hint: '开启后每次启动检查一次应用更新',
                      onChanged: _setAutoCheckEnabled,
                    ),
                  ),
                  GlassListTile(
                    leading: Icon(CupertinoIcons.cube_box, color: systemBlue),
                    title: const Text('检查模块更新'),
                    titleStyle: rowTitle,
                    trailing: _updateSwitch(
                      value: _moduleCheckEnabled,
                      saving: _isSavingModuleCheck,
                      hint: '开启后每次启动检查最多五个搜索源的更新和新增推荐模块',
                      onChanged: _setModuleCheckEnabled,
                    ),
                  ),
                ],
              ),
            ),
            if (showURLRewrite || showClearWebViewCache) ...<Widget>[
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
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
                        titleStyle: rowTitle,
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
                        titleStyle: _isClearingWebViewCache
                            ? rowTitle.copyWith(color: secondaryLabel)
                            : rowTitle,
                        subtitle: _isClearingWebViewCache
                            ? Text('正在清理…', style: rowDetail)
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
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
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
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('开源'),
                children: <Widget>[
                  Semantics(
                    link: true,
                    hint: '在浏览器中打开 GitHub 主页',
                    child: GlassListTile(
                      leading: Icon(
                        CupertinoIcons.link_circle,
                        color: systemBlue,
                      ),
                      title: const Text('前往 GitHub 主页'),
                      titleStyle: rowTitle,
                      onTap: () => unawaited(_openLink(_githubURL, '无法打开网页')),
                    ),
                  ),
                  GlassListTile(
                    leading: Icon(
                      CupertinoIcons.chevron_left_slash_chevron_right,
                      color: systemBlue,
                    ),
                    title: const Text('开源许可证'),
                    titleStyle: rowTitle,
                    trailing: GlassListTile.chevron,
                    onTap: _openLicenses,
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
