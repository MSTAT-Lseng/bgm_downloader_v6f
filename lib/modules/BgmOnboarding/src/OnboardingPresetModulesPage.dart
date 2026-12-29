// BgmOnboarding
// Shared selection, refresh and installation flow for both entry points.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'BgmOnboarding.dart';
import 'OnboardingInfoPage.dart';
import 'OnboardingInstallProgressSheet.dart';
import 'OnboardingPreferences.dart';
import 'PresetModuleClient.dart';
import 'PresetModuleModels.dart';
import 'PresetModuleTile.dart';

class OnboardingPresetModulesPage extends StatefulWidget {
  final OnboardingPreferences preferences;
  final PresetModuleClient? catalogClient;
  final InstalledPresetModulesProvider installedModulesProvider;
  final PresetModuleInstaller installModule;
  final VoidCallback? onDidInstallModules;
  final VoidCallback? onFinishOnboarding;

  const OnboardingPresetModulesPage({
    super.key,
    this.preferences = OnboardingPreferences.shared,
    this.catalogClient,
    required this.installedModulesProvider,
    required this.installModule,
    this.onDidInstallModules,
    this.onFinishOnboarding,
  });

  @override
  State<OnboardingPresetModulesPage> createState() => _PresetModulesState();
}

class _PresetModulesState extends State<OnboardingPresetModulesPage> {
  late final _client = widget.catalogClient ?? PresetModuleClient();
  final _cancelToken = CancelToken();
  final _selected = <String>{};
  var _catalog = const PresetModuleCatalog();
  Map<String, InstalledPresetModuleInfo> _installed = {};
  List<PresetModuleItem> _selectable = [];
  bool _loading = false;
  bool _installing = false;
  String? _error;

  bool get _standalone => widget.onFinishOnboarding == null;
  bool get _ready => !_loading && !_installing && _error == null;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelToken.cancel();
    super.dispose();
  }

  Future<Map<String, InstalledPresetModuleInfo>> _readInstalled() async {
    try {
      return await widget.installedModulesProvider();
    } catch (error) {
      BgmOnboarding.logger.w('Could not read installed sources', error: error);
      return {};
    }
  }

  Future<void> _load({bool installedOnly = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final installedFuture = _readInstalled();
      final catalog = installedOnly
          ? _catalog
          : await _client.fetchCatalog(cancelToken: _cancelToken);
      final installed = await installedFuture;
      if (!mounted) return;
      if (!installedOnly) {
        try {
          if (_standalone) {
            await widget.preferences.establishBaselineIfNeeded(catalog);
          } else {
            await widget.preferences.rememberRecommendations(
              catalog.allModules,
            );
          }
        } catch (error) {
          BgmOnboarding.logger.w(
            'Could not save recommended module baseline',
            error: error,
          );
        }
        if (!mounted) return;
      }
      setState(() {
        _catalog = catalog;
        _installed = installed;
        _selectable = catalog.allModules
            .where(
              (item) => item.installState(installed[item.package]).isSelectable,
            )
            .toList();
        _selected.retainAll(_selectable.map((item) => item.package));
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      BgmOnboarding.logger.e('Failed to load preset modules', error: error);
      setState(() {
        _error = error is PresetModuleError ? error.message : '获取推荐模块列表失败。';
        _loading = false;
      });
    }
  }

  void _toggle(String package) {
    setState(() {
      if (!_selected.add(package)) _selected.remove(package);
    });
  }

  void _toggleAll() {
    setState(() {
      if (_selected.length == _selectable.length) {
        _selected.clear();
      } else {
        _selected.addAll(_selectable.map((item) => item.package));
      }
    });
  }

  Future<void> _install() async {
    if (!_ready || _selected.isEmpty) return;
    final items = _selectable
        .where((item) => _selected.contains(item.package))
        .toList();
    setState(() => _installing = true);
    final finish = await OnboardingInstallProgressSheet(
      modules: items,
      installer: widget.installModule,
      onAnyInstalled: widget.onDidInstallModules,
      standalone: _standalone,
    ).show(context);
    if (!mounted) return;
    if (finish == true) {
      if (_standalone) {
        Navigator.of(context).pop();
      } else {
        widget.onFinishOnboarding!();
      }
    }
    if (finish != true) await _load(installedOnly: true);
    if (mounted) setState(() => _installing = false);
  }

  @override
  Widget build(BuildContext context) {
    final count = _ready ? _selected.length : 0;
    return Column(
      children: [
        Expanded(child: LayoutBuilder(builder: _buildContent)),
        OnboardingActionBar(
          primary: count > 0 ? '安装已选 ($count)' : '安装已选',
          onPrimary: count > 0 ? _install : null,
          secondary: _standalone ? null : '跳过',
          onSecondary: _installing ? null : widget.onFinishOnboarding,
        ),
      ],
    );
  }

  Widget _buildContent(BuildContext context, BoxConstraints constraints) {
    // On short screens or at large text scales let the header scroll out
    // of the way. Keep the action bar accessible in either layout.
    final scrollHeader =
        constraints.maxHeight < 420 ||
        MediaQuery.textScalerOf(context).scale(15) > 20 ||
        constraints.maxWidth < 340;
    final provider = _standalone ? ScrollControllerProvider.of(context) : null;
    final header = _header(context);
    return Column(
      children: [
        if (!scrollHeader) header,
        Expanded(
          child: ColoredBox(
            color: CupertinoColors.systemGroupedBackground.resolveFrom(context),
            child: CustomScrollView(
              primary: false,
              controller: provider?.controller,
              scrollBehavior: const CupertinoScrollBehavior(),
              // Keep the standalone sheet's pull-down dismissal at the top.
              physics: AlwaysScrollableScrollPhysics(parent: provider?.physics),
              slivers: [
                if (scrollHeader) SliverToBoxAdapter(child: header),
                if (_loading || _error != null || _catalog.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _status(context),
                  )
                else ...[
                  if (_catalog.stable.isNotEmpty)
                    _group(PresetModuleChannel.stable, _catalog.stable),
                  if (_catalog.beta.isNotEmpty)
                    _group(PresetModuleChannel.beta, _catalog.beta),
                  const SliverToBoxAdapter(child: SizedBox(height: 20)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _group(PresetModuleChannel channel, List<PresetModuleItem> items) {
    return SliverGlassGroupedSection.builder(
      surfaceStyle: GlassSurfaceStyle.solid,
      header: Text(channel.displayTitle),
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      dividerIndent: 100,
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return PresetModuleTile(
          item: item,
          channel: channel,
          installed: _installed[item.package],
          selected: _selected.contains(item.package),
          onToggle: () => _toggle(item.package),
        );
      },
    );
  }

  Widget _header(BuildContext context) {
    final blue = CupertinoColors.systemBlue.resolveFrom(context);
    final count = _selectable.length;
    final hasInstalled = count < _catalog.stable.length + _catalog.beta.length;
    final selectAll = _ready && count > 0;
    final allSelected = selectAll && _selected.length == count;
    final canRefresh = !_loading && !_installing;
    final disabledBlue = blue.withValues(alpha: 0.5);
    final summary = _loading || _error != null || _catalog.isEmpty
        ? '已选 0 / 0 个模块'
        : count == 0
        ? '全部推荐模块均为最新'
        : '已选 ${_selected.length} / $count 个${hasInstalled ? '可安装' : ''}模块';

    return Container(
      decoration: BoxDecoration(
        color: CupertinoColors.systemBackground.resolveFrom(context),
        border: Border(
          bottom: BorderSide(
            color: CupertinoColors.separator.resolveFrom(context),
            width: 0,
          ),
        ),
      ),
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 6, 24, 10),
            child: OnboardingHeader(
              image: 'welcome_modules',
              title: '安装推荐模块',
              subtitle: '安装这些搜索源模块，快速一站式看番。',
              compact: true,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 14),
            child: Row(
              spacing: 6,
              children: [
                Expanded(
                  child: Text(
                    summary,
                    style: TextStyle(
                      fontSize: 13,
                      color: CupertinoColors.secondaryLabel.resolveFrom(
                        context,
                      ),
                    ),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  foregroundColor: selectAll ? blue : disabledBlue,
                  onPressed: selectAll ? _toggleAll : null,
                  child: Text(
                    allSelected ? '取消全选' : '全选',
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  foregroundColor: canRefresh ? blue : disabledBlue,
                  onPressed: canRefresh ? _load : null,
                  child: const Icon(
                    CupertinoIcons.arrow_clockwise,
                    size: 22,
                    semanticLabel: '刷新推荐模块列表',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _status(BuildContext context) {
    final failed = _error != null;
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 10,
        children: [
          if (_loading)
            const CupertinoActivityIndicator()
          else
            Icon(
              failed
                  ? CupertinoIcons.exclamationmark_triangle
                  : CupertinoIcons.tray,
              size: 32,
              color: failed
                  ? CupertinoColors.systemOrange.resolveFrom(context)
                  : secondary,
            ),
          Text(
            _loading ? '正在获取推荐模块列表…' : _error ?? '暂无推荐模块',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              color: CupertinoColors.label.resolveFrom(context),
            ),
          ),
          if (failed)
            Text(
              _standalone
                  ? '提示：若网络受限，可先开启代理后重试，或稍后在“源”页面手动添加。'
                  : '提示：若网络受限，可先开启代理后重试，或点击下方“跳过”稍后在“源”页面手动添加。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: secondary),
            ),
          if (!_loading)
            CupertinoButton(
              onPressed: _load,
              color: resolveGlassSolidWellColor(context),
              foregroundColor: CupertinoColors.label.resolveFrom(context),
              sizeStyle: CupertinoButtonSize.medium,
              padding: GlassButtonSize.medium.resolvePadding(context),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(CupertinoIcons.arrow_clockwise, size: 21),
                  Text('重试'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
