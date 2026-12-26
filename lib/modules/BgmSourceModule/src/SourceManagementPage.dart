// BgmSourceModule
// Entry page for the 源 tab: import menu, reorder mode, swipe actions, empty state.

import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, MaterialType, ReorderableDelayedDragStartListener;

import 'BgmSourceModule.dart';
import 'SourceDetailPage.dart';
import 'SourceIconLoader.dart';
import 'SourceModuleModels.dart';
import 'SourceModuleStore.dart';
import 'SourceModuleTile.dart';
import 'SourceUpdateClient.dart';

/// Controller allowing the host app shell (`MainTabShell`) to bind app-bar
/// sort/import controls and scroll tracking to [SourceManagementPage].
class SourceManagementPageController extends ChangeNotifier {
  final ScrollController scrollController = ScrollController();

  bool _canReorder = false;
  bool _isReordering = false;
  bool _isBusy = false;

  VoidCallback? _onReload;
  VoidCallback? _onImportLocal;
  VoidCallback? _onImportRemote;
  void Function(File file)? _onImportFile;

  bool get canReorder => _canReorder;
  bool get isReordering => _isReordering;
  bool get isBusy => _isBusy;

  void toggleReordering() {
    if (!_canReorder && !_isReordering) return;
    _isReordering = !_isReordering;
    notifyListeners();
  }

  void reloadSources() => _onReload?.call();

  void importFromLocalPicker() => _onImportLocal?.call();

  void promptRemoteURLImport() => _onImportRemote?.call();

  void importSourceFromFile(File file) => _onImportFile?.call(file);

  void _updateState({bool? canReorder, bool? isReordering, bool? isBusy}) {
    var changed = false;
    if (canReorder != null && canReorder != _canReorder) {
      _canReorder = canReorder;
      if (!_canReorder && _isReordering) {
        _isReordering = false;
      }
      changed = true;
    }
    if (isReordering != null && isReordering != _isReordering) {
      _isReordering = isReordering;
      changed = true;
    }
    if (isBusy != null && isBusy != _isBusy) {
      _isBusy = isBusy;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }
}

/// Entry page for the "源" tab managing installed search source `.zip` modules.
class SourceManagementPage extends StatefulWidget {
  static const String filePickerChannelName =
      'm20.bgm.downloader.v5/file_picker';
  static const double defaultToolbarHeight = 60.0;
  static const double defaultBottomBarInset = 86.0;

  final SourceModuleStore? store;
  final SourceUpdateClient? updateClient;
  final SourceIconLoader? iconLoader;
  final SourceManagementPageController? controller;
  final VoidCallback? onInstallRecommendedSources;
  final double? topInset;
  final double? bottomInset;

  const SourceManagementPage({
    super.key,
    this.store,
    this.updateClient,
    this.iconLoader,
    this.controller,
    this.onInstallRecommendedSources,
    this.topInset,
    this.bottomInset,
  });

  @override
  State<SourceManagementPage> createState() => _SourceManagementPageState();
}

class _SourceManagementPageState extends State<SourceManagementPage> {
  static const MethodChannel _filePickerChannel = MethodChannel(
    SourceManagementPage.filePickerChannelName,
  );

  late SourceModuleStore _store;
  late SourceUpdateClient _updateClient;
  late SourceIconLoader _iconLoader;
  late SourceManagementPageController _controller;
  late bool _ownsController;

  List<InstalledSourceRecord> _sources = const <InstalledSourceRecord>[];
  bool _hasLoadedOnce = false;
  bool _isLoading = false;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? SourceModuleStore();
    _updateClient = widget.updateClient ?? SourceUpdateClient();
    _iconLoader = widget.iconLoader ?? SourceIconLoader.shared;
    _attachController(widget.controller);
    unawaited(_loadSources(showSpinner: true));
  }

  @override
  void didUpdateWidget(SourceManagementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.store != oldWidget.store) {
      _store = widget.store ?? SourceModuleStore();
      unawaited(_loadSources(showSpinner: false));
    }
    if (widget.updateClient != oldWidget.updateClient) {
      _updateClient = widget.updateClient ?? SourceUpdateClient();
    }
    if (widget.iconLoader != oldWidget.iconLoader) {
      _iconLoader = widget.iconLoader ?? SourceIconLoader.shared;
    }
    if (!identical(widget.controller, oldWidget.controller)) {
      _detachController();
      _attachController(widget.controller);
    }
  }

  @override
  void dispose() {
    _detachController();
    super.dispose();
  }

  void _attachController(SourceManagementPageController? external) {
    _ownsController = external == null;
    _controller = external ?? SourceManagementPageController();
    _controller._onReload = () => unawaited(_loadSources(showSpinner: false));
    _controller._onImportLocal = () => unawaited(_pickAndImportLocalZip());
    _controller._onImportRemote = () => unawaited(_presentRemoteURLPrompt());
    _controller._onImportFile = (file) => unawaited(_importFromFile(file));
    _controller.addListener(_handleControllerChanged);
  }

  void _detachController() {
    _controller.removeListener(_handleControllerChanged);
    _controller._onReload = null;
    _controller._onImportLocal = null;
    _controller._onImportRemote = null;
    _controller._onImportFile = null;
    if (_ownsController) {
      _controller.dispose();
    }
  }

  void _handleControllerChanged() {
    if (mounted) setState(() {});
  }

  void _setBusy(bool busy) {
    _isBusy = busy;
    _controller._updateState(isBusy: busy);
    if (mounted) setState(() {});
  }

  Future<void> _loadSources({required bool showSpinner}) async {
    if (showSpinner && _sources.isEmpty && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final list = await _store.listSources();
      if (!mounted) return;
      setState(() {
        _sources = list;
        _hasLoadedOnce = true;
        _isLoading = false;
      });
      _controller._updateState(canReorder: list.length >= 2);
    } catch (error) {
      BgmSourceModule.logger.e(
        'Failed to load installed sources',
        error: error,
      );
      if (!mounted) return;
      setState(() => _isLoading = false);
      await _presentAlert(title: '加载搜索源失败', message: error.toString());
    }
  }

  Future<void> _pickAndImportLocalZip() async {
    if (_isBusy) return;
    String? pickedPath;
    try {
      pickedPath = await _filePickerChannel.invokeMethod<String>('pickZipFile');
    } on MissingPluginException {
      if (mounted) {
        await _presentAlert(title: '无法打开文件选择器', message: '当前平台不支持本地文件选择。');
      }
      return;
    } on PlatformException catch (error) {
      if (mounted) {
        await _presentAlert(
          title: '选择文件失败',
          message: error.message ?? error.code,
        );
      }
      return;
    }
    if (pickedPath == null || pickedPath.isEmpty || !mounted) return;
    await _importFromFile(File(pickedPath), deleteAfter: true);
  }

  Future<void> _importFromFile(File file, {bool deleteAfter = false}) async {
    if (_isBusy) return;
    _setBusy(true);
    try {
      final outcome = await _store.installOrUpdateFromFile(file);
      _iconLoader.invalidate(outcome.record.packageName);
      await _loadSources(showSpinner: false);
      if (mounted) {
        await _presentInstallOutcomeNotice(outcome);
      }
    } catch (error) {
      BgmSourceModule.logger.e(
        'Local source import failed (${file.path})',
        error: error,
      );
      if (mounted) {
        await _presentAlert(title: '导入搜索源失败', message: error.toString());
      }
    } finally {
      if (deleteAfter) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      _setBusy(false);
    }
  }

  Future<void> _presentRemoteURLPrompt() async {
    if (_isBusy || !mounted) return;
    final textController = TextEditingController();
    final submitted = await GlassDialog.show<String>(
      context: context,
      title: '从网络链接导入',
      message: '请输入搜索源 .zip 压缩包的完整 http(s) 下载链接：',
      content: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: textController,
          builder: (context, value, _) => GlassTextField(
            controller: textController,
            placeholder: 'https://example.com/source.zip',
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            surfaceStyle: GlassSurfaceStyle.solid,
            shape: const LiquidRoundedSuperellipse(borderRadius: 22),
            color: CupertinoTheme.brightnessOf(context) == Brightness.light
                ? const Color(0xFFD8D8D8)
                : CupertinoColors.systemGrey5.resolveFrom(context),
            textStyle: const TextStyle(fontSize: 15),
            placeholderStyle: TextStyle(
              fontSize: 15,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
            suffixIcon: value.text.isEmpty
                ? null
                : TextFieldTapRegion(
                    child: Icon(
                      CupertinoIcons.clear_circled_solid,
                      size: 18,
                      color: CupertinoColors.secondaryLabel.resolveFrom(
                        context,
                      ),
                    ),
                  ),
            suffixSemanticLabel: '清除链接',
            onSuffixTap: textController.clear,
          ),
        ),
      ),
      actions: <GlassDialogAction>[
        GlassDialogAction(
          label: '取消',
          onPressed: () => Navigator.of(context).pop(),
        ),
        GlassDialogAction(
          label: '下载并导入',
          isPrimary: true,
          onPressed: () =>
              Navigator.of(context).pop(textController.text.trim()),
        ),
      ],
    );
    textController.dispose();
    if (submitted == null || submitted.isEmpty || !mounted) return;
    await _importFromRemoteURL(submitted);
  }

  Future<void> _importFromRemoteURL(String rawURL) async {
    if (_isBusy) return;
    _setBusy(true);
    try {
      final zipData = await _updateClient.downloadZipFromString(rawURL);
      final outcome = await _store.installOrUpdate(zipData);
      _iconLoader.invalidate(outcome.record.packageName);
      await _loadSources(showSpinner: false);
      if (mounted) {
        await _presentInstallOutcomeNotice(outcome);
      }
    } catch (error) {
      BgmSourceModule.logger.e(
        'Remote source import failed ($rawURL)',
        error: error,
      );
      if (mounted) {
        await _presentAlert(title: '网络导入失败', message: error.toString());
      }
    } finally {
      _setBusy(false);
    }
  }

  void _runAddAction(VoidCallback close, VoidCallback action) {
    close();
    if (!_isBusy) action();
  }

  Widget _buildAddPopoverAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Row(
            children: <Widget>[
              Icon(icon, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleToggleEnabled(bool isEnabled, String packageName) async {
    try {
      final updated = await _store.setEnabled(
        isEnabled: isEnabled,
        packageName: packageName,
      );
      if (!mounted) return;
      final index = _sources.indexWhere((r) => r.packageName == packageName);
      if (index >= 0) {
        final copy = List<InstalledSourceRecord>.from(_sources);
        copy[index] = updated;
        setState(() => _sources = copy);
      }
    } catch (error) {
      await _loadSources(showSpinner: false);
      if (mounted) {
        await _presentAlert(title: '更新启用状态失败', message: error.toString());
      }
    }
  }

  Future<void> _handleReorder(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    try {
      final updated = await _store.moveSource(from: oldIndex, to: newIndex);
      if (mounted) {
        setState(() => _sources = updated);
      }
    } catch (error) {
      await _loadSources(showSpinner: false);
      if (mounted) {
        await _presentAlert(title: '保存排序失败', message: error.toString());
      }
    }
  }

  Future<void> _checkUpdate(InstalledSourceRecord record) async {
    if (_isBusy) return;
    _setBusy(true);
    try {
      final result = await _updateClient.checkForUpdate(record);
      if (!mounted) return;
      switch (result) {
        case SourceUpdateUpToDate(:final remoteVersionName):
          await _presentAlert(
            title: '已是最新版本',
            message:
                '“${record.name}”当前版本 v${record.versionName}（远程 v$remoteVersionName）无需更新。',
          );
        case SourceUpdateIncompatibleParserVersion(
          :final remoteManifest,
          :final currentParserVersion,
        ):
          await _presentAlert(
            title: '解析器版本不兼容',
            message:
                '新版本 v${remoteManifest.versionName} 要求解析器范围 ${remoteManifest.compatibleParserVersion ?? ''}，当前引擎版本为 v$currentParserVersion。',
          );
        case SourceUpdateAvailable(:final remoteManifest):
          var message = '“${record.name}”发现新版本 v${remoteManifest.versionName}。';
          final changelog = remoteManifest.changelog;
          if (changelog != null && changelog.isNotEmpty) {
            message += '\n\n更新说明：\n$changelog';
          }
          await GlassDialog.show<void>(
            context: context,
            title: '发现可用更新',
            message: message,
            actions: <GlassDialogAction>[
              GlassDialogAction(
                label: '稍后',
                onPressed: () => Navigator.of(context).pop(),
              ),
              GlassDialogAction(
                label: '立即更新',
                isPrimary: true,
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(_applyUpdate(record.packageName, remoteManifest));
                },
              ),
            ],
          );
      }
    } catch (error) {
      BgmSourceModule.logger.e(
        "Update check failed for '${record.packageName}'",
        error: error,
      );
      if (mounted) {
        await _presentAlert(title: '检查更新失败', message: error.toString());
      }
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _applyUpdate(
    String packageName,
    SourceRemoteUpdateManifest remoteManifest,
  ) async {
    _setBusy(true);
    try {
      final outcome = await _updateClient.performUpdate(
        packageName: packageName,
        remoteManifest: remoteManifest,
        store: _store,
      );
      _iconLoader.invalidate(packageName);
      await _loadSources(showSpinner: false);
      if (mounted) {
        await _presentInstallOutcomeNotice(outcome);
      }
    } catch (error) {
      BgmSourceModule.logger.e(
        "Update failed for '$packageName'",
        error: error,
      );
      if (mounted) {
        await _presentAlert(title: '更新失败', message: error.toString());
      }
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _confirmUninstall(InstalledSourceRecord record) async {
    await showGlassConfirmationDialog<void>(
      context: context,
      title: '卸载“${record.name}”',
      message: '卸载后将删除该搜索源压缩包及其保存的所有持久化数据与 Cookie。',
      cancelLabel: '取消',
      actions: <GlassConfirmationDialogAction>[
        GlassConfirmationDialogAction(
          label: '卸载',
          isDestructive: true,
          onPressed: () => unawaited(_performUninstall(record.packageName)),
        ),
      ],
    );
  }

  Future<void> _performUninstall(String packageName) async {
    try {
      await _store.uninstall(packageName);
      _iconLoader.invalidate(packageName);
      await _loadSources(showSpinner: false);
    } catch (error) {
      BgmSourceModule.logger.e(
        "Uninstall failed for '$packageName'",
        error: error,
      );
      if (mounted) {
        await _presentAlert(title: '卸载失败', message: error.toString());
      }
    }
  }

  void _openDetail(InstalledSourceRecord record) {
    Navigator.of(context).push(
      GlassPageRoute<void>(
        builder: (_) => SourceDetailPage(
          record: record,
          store: _store,
          updateClient: _updateClient,
          iconLoader: _iconLoader,
          onDidUpdateRecord: (updated) {
            if (!mounted) return;
            final idx = _sources.indexWhere(
              (r) => r.packageName == updated.packageName,
            );
            if (idx >= 0) {
              final copy = List<InstalledSourceRecord>.from(_sources);
              copy[idx] = updated;
              setState(() => _sources = copy);
            } else {
              unawaited(_loadSources(showSpinner: false));
            }
          },
          onDidUninstall: (_) => unawaited(_loadSources(showSpinner: false)),
        ),
      ),
    );
  }

  Future<void> _presentInstallOutcomeNotice(SourceInstallOutcome outcome) {
    return switch (outcome) {
      SourceInstalledOutcome(:final record) => _presentAlert(
        title: '导入成功',
        message: '已安装搜索源“${record.name}”（v${record.versionName}）。',
      ),
      SourceUpdatedOutcome(:final previousVersionName, :final record) =>
        _presentAlert(
          title: '更新成功',
          message:
              '搜索源“${record.name}”已从 v$previousVersionName 更新至 v${record.versionName}。',
        ),
    };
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
    final backgroundColor = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final topInset =
        widget.topInset ??
        (mediaPadding.top + SourceManagementPage.defaultToolbarHeight + 12.0);
    final bottomInset =
        widget.bottomInset ??
        (mediaPadding.bottom + SourceManagementPage.defaultBottomBarInset);
    final isReordering = _controller.isReordering;

    return Material(
      type: MaterialType.transparency,
      child: ColoredBox(
        color: backgroundColor,
        child: Stack(
          children: <Widget>[
            GlassSwipeActionScope(
              child: CustomScrollView(
                controller: _controller.scrollController,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: <Widget>[
                  SliverToBoxAdapter(child: SizedBox(height: topInset)),
                  CupertinoSliverRefreshControl(
                    onRefresh: () => _loadSources(showSpinner: false),
                  ),
                  if (_isLoading && _sources.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: CupertinoActivityIndicator()),
                    )
                  else if (_hasLoadedOnce && _sources.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                CupertinoIcons.globe,
                                size: 40,
                                color: tertiaryLabel,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                '暂未安装搜索源',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  color: secondaryLabel,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '点击右上角“+”从本地 .zip 文件或网络链接导入搜索源模块',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: tertiaryLabel,
                                ),
                              ),
                              const SizedBox(height: 18),
                              GlassPopover(
                                popoverWidth: 260,
                                screenPadding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 12,
                                ),
                                semanticLabel: '添加搜索源选项',
                                triggerBuilder: (context, togglePopover) =>
                                    GlassButton.custom(
                                      style: GlassButtonStyle.prominent,
                                      height: 42,
                                      shape: const LiquidRoundedSuperellipse(
                                        borderRadius: 21,
                                      ),
                                      enabled: !_isBusy,
                                      onTap: togglePopover,
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 20,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(CupertinoIcons.add, size: 18),
                                            SizedBox(width: 6),
                                            Text(
                                              '添加搜索源',
                                              style: TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                contentBuilder: (context, close) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 2,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      _buildAddPopoverAction(
                                        icon: CupertinoIcons.folder,
                                        label: '从本地文件导入 (.zip)',
                                        onTap: () => _runAddAction(
                                          close,
                                          () => unawaited(
                                            _pickAndImportLocalZip(),
                                          ),
                                        ),
                                      ),
                                      _buildAddPopoverAction(
                                        icon: CupertinoIcons.link,
                                        label: '从网络链接导入 (URL)',
                                        onTap: () => _runAddAction(
                                          close,
                                          () => unawaited(
                                            _presentRemoteURLPrompt(),
                                          ),
                                        ),
                                      ),
                                      if (widget.onInstallRecommendedSources !=
                                          null)
                                        _buildAddPopoverAction(
                                          icon:
                                              CupertinoIcons.arrow_down_to_line,
                                          label: '安装推荐模块',
                                          onTap: () => _runAddAction(
                                            close,
                                            widget.onInstallRecommendedSources!,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    SliverToBoxAdapter(
                      child: isReordering
                          ? GlassReorderableList.grouped(
                              surfaceStyle: GlassSurfaceStyle.solid,
                              dividerIndent: 72.0,
                              itemCount: _sources.length,
                              onReorderItem: (oldIndex, newIndex) =>
                                  unawaited(_handleReorder(oldIndex, newIndex)),
                              itemBuilder: (context, index) {
                                final record = _sources[index];
                                return ReorderableDelayedDragStartListener(
                                  key: ValueKey<String>(record.packageName),
                                  index: index,
                                  child: SourceModuleTile(
                                    record: record,
                                    store: _store,
                                    iconLoader: _iconLoader,
                                    isReordering: true,
                                  ),
                                );
                              },
                            )
                          : GlassGroupedSection(
                              surfaceStyle: GlassSurfaceStyle.solid,
                              margin: EdgeInsets.zero,
                              shape: const LiquidRoundedSuperellipse(
                                borderRadius: 0,
                              ),
                              children: <Widget>[
                                for (final record in _sources)
                                  GlassSwipeActions(
                                    key: ValueKey<String>(record.packageName),
                                    trailingActions: <GlassSwipeAction>[
                                      GlassSwipeAction(
                                        icon: const Icon(CupertinoIcons.trash),
                                        label: const Text('卸载'),
                                        isDestructive: true,
                                        onTap: () => unawaited(
                                          _confirmUninstall(record),
                                        ),
                                      ),
                                      if (record.updateURL != null)
                                        GlassSwipeAction(
                                          icon: const Icon(
                                            CupertinoIcons.arrow_2_circlepath,
                                          ),
                                          label: const Text('更新'),
                                          backgroundColor: CupertinoColors
                                              .systemBlue
                                              .resolveFrom(context),
                                          onTap: () =>
                                              unawaited(_checkUpdate(record)),
                                        ),
                                    ],
                                    child: SourceModuleTile(
                                      record: record,
                                      store: _store,
                                      iconLoader: _iconLoader,
                                      onToggleEnabled: (isOn) => unawaited(
                                        _handleToggleEnabled(
                                          isOn,
                                          record.packageName,
                                        ),
                                      ),
                                      onTap: () => _openDetail(record),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  SliverToBoxAdapter(child: SizedBox(height: bottomInset)),
                ],
              ),
            ),
            if (_isBusy)
              const Positioned.fill(
                child: IgnorePointer(
                  ignoring: false,
                  child: Center(child: CupertinoActivityIndicator(radius: 14)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
