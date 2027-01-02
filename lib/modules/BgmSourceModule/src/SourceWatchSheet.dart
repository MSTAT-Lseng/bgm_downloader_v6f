// BgmSourceModule
// Bottom-sheet source selector with inline results and bottom search field.

import 'dart:async';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';
import 'SourceBrowserPage.dart';
import 'SourceIconLoader.dart';
import 'SourceModuleError.dart';
import 'SourceModuleModels.dart';
import 'SourceModuleStore.dart';
import 'SourcePlaybackPage.dart';

const double _watchSheetFillThreshold = 0.60;

/// Presents [SourceWatchSheet] inside a medium/large liquid glass modal sheet.
Future<void> showSourceWatchSheet(
  BuildContext context, {
  required String keyword,
  SourceModuleStore? store,
  void Function(SourceParserSession session, SourceSearchItem item)?
  onSelectResult,
  void Function(Widget webViewPage)? onOpenWebView,
}) {
  final inheritedPrimaryColor = CupertinoTheme.of(context).primaryColor;
  return GlassModalSheet.show<void>(
    context: context,
    initialState: GlassSheetState.half,
    fillThreshold: _watchSheetFillThreshold,
    detents: const <GlassSheetDetent>{
      GlassSheetDetent.medium,
      GlassSheetDetent.large,
    },
    surfaceStyle: GlassSurfaceStyle.glass,
    expandedColor: CupertinoColors.systemGroupedBackground.color,
    expandedDarkColor: CupertinoColors.systemGroupedBackground.darkColor,
    builder: (sheetContext) {
      final brightness = GlassTheme.brightnessOf(sheetContext);
      return CupertinoTheme(
        data: CupertinoTheme.of(
          sheetContext,
        ).copyWith(brightness: brightness, primaryColor: inheritedPrimaryColor),
        child: InheritedGlassSurfaceStyle(
          surfaceStyle: GlassSurfaceStyle.solid,
          child: SourceWatchSheet(
            keyword: keyword,
            store: store,
            onSelectResult: onSelectResult,
            onOpenWebView: onOpenWebView,
          ),
        ),
      );
    },
  );
}

enum _WatchOpKind { sources, search }

class _WatchOp {
  final _WatchOpKind kind;
  final String? packageName;

  const _WatchOp.sources() : kind = _WatchOpKind.sources, packageName = null;
  const _WatchOp.search(String this.packageName) : kind = _WatchOpKind.search;
}

/// Source search sheet with cached icons, per-source sessions, inline results,
/// cookie verification/retry-once flow, and a keyboard-aware bottom search field.
class SourceWatchSheet extends StatefulWidget {
  final String keyword;
  final SourceModuleStore? store;
  final void Function(SourceParserSession session, SourceSearchItem item)?
  onSelectResult;
  final void Function(Widget webViewPage)? onOpenWebView;

  const SourceWatchSheet({
    super.key,
    required this.keyword,
    this.store,
    this.onSelectResult,
    this.onOpenWebView,
  });

  @override
  State<SourceWatchSheet> createState() => _SourceWatchSheetState();
}

class _SourceWatchSheetState extends State<SourceWatchSheet> {
  late final SourceModuleStore _store;
  late final TextEditingController _searchController;
  final FocusNode _searchFocusNode = FocusNode();

  String _keyword = '';
  List<InstalledSourceRecord> _sources = const <InstalledSourceRecord>[];
  final Map<String, SourceParserSession> _sessions = {};
  final Map<String, List<SourceSearchItem>> _results = {};
  final Map<String, String> _resultKeywords = {};
  final Map<String, String> _sourceMessages = {};
  final Set<String> _expandedSources = <String>{};
  final Map<String, Uint8List> _icons = {};
  final Set<String> _loadingIconPackages = <String>{};

  String? _selectedPackageName;
  _WatchOp? _retryOperation;
  int _operationID = 0;
  bool _isBusy = false;
  String _statusText = '正在加载…';
  String _retryButtonTitle = '重试';
  bool _showRetryButton = false;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? SourceModuleStore();
    _keyword = widget.keyword.trim();
    _searchController = TextEditingController(text: _keyword);
    unawaited(_run(const _WatchOp.sources()));
  }

  @override
  void dispose() {
    _operationID += 1;
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _loadIcons() {
    for (final record in _sources) {
      final pkg = record.packageName;
      if (_icons.containsKey(pkg) || _loadingIconPackages.contains(pkg)) {
        continue;
      }
      final cached = SourceIconLoader.shared.cachedBytes(record);
      if (cached != null) {
        _icons[pkg] = cached;
        continue;
      }
      _loadingIconPackages.add(pkg);
      unawaited(() async {
        final loaded = await SourceIconLoader.shared.loadIcon(record, _store);
        _loadingIconPackages.remove(pkg);
        if (!mounted || loaded == null) return;
        setState(() => _icons[pkg] = loaded);
      }());
    }
  }

  bool _updateKeyword() {
    _keyword = _searchController.text.trim();
    if (_keyword.isEmpty) {
      _searchFocusNode.requestFocus();
      return false;
    }
    _searchFocusNode.unfocus();
    return true;
  }

  void _handleSearchTextChanged(String _) {
    // Hide results immediately so visible entries always match the query.
    setState(() {
      _results.clear();
      _resultKeywords.clear();
      _sourceMessages.clear();
      _expandedSources.clear();
    });
  }

  void _handleSearchSubmitted(String _) {
    if (_isBusy || !_updateKeyword()) return;
    final pkg = _selectedPackageName;
    if (pkg != null) {
      unawaited(_run(_WatchOp.search(pkg)));
    }
  }

  void _handleSourceTap(InstalledSourceRecord record) {
    if (_isBusy || !_updateKeyword()) return;
    final pkg = record.packageName;
    _selectedPackageName = pkg;
    if (_expandedSources.contains(pkg) && _resultKeywords[pkg] == _keyword) {
      setState(() => _expandedSources.remove(pkg));
    } else if (_results.containsKey(pkg) && _resultKeywords[pkg] == _keyword) {
      setState(() => _expandedSources.add(pkg));
    } else {
      unawaited(_run(_WatchOp.search(pkg)));
    }
  }

  void _handleResultTap(String packageName, SourceSearchItem item) {
    final session = _sessions[packageName];
    if (session == null) return;
    if (!session.supportsNativeEpisodes) {
      final scheme = item.detailURL.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') {
        BgmSourceModule.logger.w(
          'Blocked unsupported detail URL scheme in watch result: ${item.detailURL}',
        );
        unawaited(
          _presentAlert(title: '无法打开链接', message: '该搜索源返回了不支持的链接，请返回选择其他搜索源。'),
        );
        return;
      }
    }
    _searchFocusNode.unfocus();
    final callback = widget.onSelectResult;
    if (callback != null) {
      callback(session, item);
    } else {
      final destination = SourcePlaybackPage.makeDestination(
        session: session,
        item: item,
      );
      unawaited(
        Navigator.of(context).push(
          GlassPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => destination,
          ),
        ),
      );
    }
  }

  Future<void> _run(_WatchOp op, {bool allowsVerification = true}) async {
    final id = ++_operationID;
    _retryOperation = op;
    if (op.kind == _WatchOpKind.search && op.packageName != null) {
      final pkg = op.packageName!;
      _selectedPackageName = pkg;
      _expandedSources.add(pkg);
      _results.remove(pkg);
      _resultKeywords[pkg] = _keyword;
      _sourceMessages[pkg] = '正在搜索…';
    }
    setState(() {
      _isBusy = true;
      _statusText = '正在加载…';
      _showRetryButton = false;
    });

    try {
      if (op.kind == _WatchOpKind.sources) {
        final records = await _store.listSources(onlyEnabled: true);
        if (!mounted || id != _operationID) return;
        setState(() {
          _sources = records;
          _statusText = '暂无已启用的搜索源\n请在“源”标签页导入并启用搜索源，然后重新加载。';
          _retryButtonTitle = '重新加载';
          _showRetryButton = records.isEmpty;
        });
        _loadIcons();
      } else {
        final pkg = op.packageName!;
        final record = await _store.sourceForPackageName(pkg);
        if (record == null || !record.isEnabled) {
          throw SourceModuleError.sourceNotFound(pkg);
        }
        if (!mounted || id != _operationID) return;
        if (_sessions[pkg]?.package.manifest.versionCode !=
            record.versionCode) {
          _sessions[pkg] = await _store.makeSession(pkg);
        }
        if (!mounted || id != _operationID) return;
        final session = _sessions[pkg]!;
        final outcome = await session.search(_keyword);
        if (!mounted || id != _operationID) return;

        switch (outcome) {
          case SourceSearchResults(:final items):
            _results[pkg] = items;
            if (items.isEmpty) {
              const defaultEmpty = '未找到相关番剧，点击重试或修改下方名称。';
              final customMessage = await session.resolveSearchFailureMessage(
                reason: SourceSearchFailureReason.empty,
                keyword: _keyword,
                defaultMessage: defaultEmpty,
              );
              if (!mounted || id != _operationID) return;
              _sourceMessages[pkg] = customMessage ?? defaultEmpty;
            } else {
              _sourceMessages.remove(pkg);
            }
            setState(() {});

          case SourceSearchFailure(:final message):
            _results.remove(pkg);
            setState(() {
              _statusText = message;
              _retryButtonTitle = '重试';
              _showRetryButton = true;
              _sourceMessages[pkg] = message;
            });

          case SourceSearchOpenInBrowser(:final action):
            setState(() => _sourceMessages[pkg] = '点击重新搜索');
            _showBrowser(action, session: session, title: record.name);

          case SourceSearchRequiresCookieVerification(:final challenge):
            final reason = allowsVerification
                ? SourceSearchFailureReason.cookieVerification
                : SourceSearchFailureReason.cookieVerificationRetry;
            final defaultStatus = allowsVerification
                ? '需要完成安全验证后才能继续。'
                : '搜索源仍要求安全验证，请重试验证或选择其他搜索源。';
            final defaultRowMessage = '$defaultStatus\n点击继续验证';
            final customMessage = await session.resolveSearchFailureMessage(
              reason: reason,
              keyword: _keyword,
              explicitMessage: allowsVerification ? challenge.reason : null,
              challengeReason: challenge.reason,
              defaultMessage: defaultRowMessage,
            );
            if (!mounted || id != _operationID) return;
            await _verify(
              challenge,
              session: session,
              retrying: op,
              allowed: allowsVerification,
              customMessage: customMessage,
              verificationOpID: id,
            );
        }
      }
    } catch (error) {
      if (!mounted || id != _operationID) return;
      BgmSourceModule.logger.e('Watch operation failed', error: error);
      if (op.kind == _WatchOpKind.search && op.packageName != null) {
        final pkg = op.packageName!;
        final defaultRowMessage = '$error\n点击重试';
        final session = _sessions[pkg];
        final customMessage = session != null
            ? await session.resolveSearchFailureMessage(
                reason: SourceSearchFailureReason.error,
                keyword: _keyword,
                error: error,
                defaultMessage: defaultRowMessage,
              )
            : null;
        if (!mounted || id != _operationID) return;
        setState(() {
          _statusText = customMessage ?? error.toString();
          _retryButtonTitle = '重试';
          _showRetryButton = true;
          _sourceMessages[pkg] = customMessage ?? defaultRowMessage;
        });
      } else {
        setState(() {
          _statusText = error.toString();
          _retryButtonTitle = '重试';
          _showRetryButton = true;
        });
        if (_sources.isNotEmpty) {
          await GlassDialog.show<void>(
            context: context,
            title: '加载失败',
            message: error.toString(),
            actions: <GlassDialogAction>[
              GlassDialogAction(
                label: '取消',
                onPressed: () => Navigator.of(context).pop(),
              ),
              GlassDialogAction(
                label: '重试',
                isPrimary: true,
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(_run(op));
                },
              ),
            ],
          );
        }
      }
    } finally {
      if (mounted && id == _operationID) {
        setState(() => _isBusy = false);
      }
    }
  }

  void _showBrowser(
    SourceBrowserNavigationAction action, {
    required SourceParserSession session,
    required String title,
  }) {
    final scheme = action.url.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      BgmSourceModule.logger.w(
        'Blocked unsupported URL scheme in watch browser: ${action.url}',
      );
      const message = '该搜索源返回了不支持的链接，请返回选择其他搜索源。';
      setState(() {
        _statusText = message;
        _showRetryButton = true;
      });
      if (_sources.isNotEmpty) {
        unawaited(_presentAlert(title: '无法打开链接', message: message));
      }
      return;
    }

    final browser = SourceBrowserPage(
      action: action,
      session: session,
      stage: SourceWebViewFallbackStage.search,
      title: title,
    );
    _searchFocusNode.unfocus();
    final callback = widget.onOpenWebView;
    if (callback != null) {
      callback(browser);
    } else {
      unawaited(
        Navigator.of(context).push(
          GlassPageRoute<void>(fullscreenDialog: true, builder: (_) => browser),
        ),
      );
    }
    setState(() {
      _statusText = '可重新加载，或返回选择其他搜索源。';
      _retryButtonTitle = '重新加载';
      _showRetryButton = true;
    });
  }

  Future<void> _verify(
    SourceCookieChallenge challenge, {
    required SourceParserSession session,
    required _WatchOp retrying,
    required bool allowed,
    required String? customMessage,
    required int verificationOpID,
  }) async {
    final pkg = retrying.packageName!;
    final defaultStatus = allowed
        ? '需要完成安全验证后才能继续。'
        : '搜索源仍要求安全验证，请重试验证或选择其他搜索源。';
    setState(() {
      _statusText = customMessage ?? defaultStatus;
      _retryButtonTitle = '继续验证';
      _showRetryButton = true;
      _sourceMessages[pkg] = customMessage ?? '$defaultStatus\n点击继续验证';
    });
    if (!allowed) {
      BgmSourceModule.logger.w(
        "Source '${challenge.packageName}' requested cookie verification again immediately after verification",
      );
      return;
    }

    final succeeded = await showSourceCookieVerificationPage(
      context,
      session: session,
      challenge: challenge,
    );
    if (!mounted || !succeeded || _operationID != verificationOpID) return;
    await _run(retrying, allowsVerification: false);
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
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final systemBlue = CupertinoColors.systemBlue.resolveFrom(context);
    final isDark = GlassTheme.brightnessOf(context) == Brightness.dark;
    final actionColor = isDark
        ? CupertinoColors.white
        : CupertinoTheme.of(context).primaryColor;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final scrollController = ScrollControllerProvider.of(context)?.controller;
    final scrollPhysics = ScrollControllerProvider.of(context)?.physics;

    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          children: <Widget>[
            // Header bar with close button, title, and busy indicator
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SizedBox(
                height: 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: GlassIconButton(
                        icon: const Icon(CupertinoIcons.xmark),
                        semanticLabel: '关闭',
                        surfaceStyle: GlassSurfaceStyle.glass,
                        useOwnLayer: true,
                        quality: GlassQuality.premium,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    Text(
                      '选择搜索源',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: labelColor,
                      ),
                    ),
                    if (_isBusy)
                      const Align(
                        alignment: Alignment.centerRight,
                        child: CupertinoActivityIndicator(),
                      ),
                  ],
                ),
              ),
            ),

            // Source list or empty state
            Expanded(
              child: _sources.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (_isBusy) ...<Widget>[
                              const CupertinoActivityIndicator(),
                              const SizedBox(height: 12),
                            ],
                            Text(
                              _statusText,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15.5,
                                color: secondaryLabel,
                              ),
                            ),
                            if (_showRetryButton) ...<Widget>[
                              const SizedBox(height: 12),
                              CupertinoButton(
                                foregroundColor: _retryOperation == null
                                    ? null
                                    : actionColor,
                                onPressed: _retryOperation == null
                                    ? null
                                    : () => unawaited(_run(_retryOperation!)),
                                child: Text(_retryButtonTitle),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      physics:
                          scrollPhysics ??
                          const AlwaysScrollableScrollPhysics(
                            parent: BouncingScrollPhysics(),
                          ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      itemCount: _sources.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final record = _sources[index];
                        final pkg = record.packageName;
                        final isExpanded = _expandedSources.contains(pkg);
                        final items =
                            _results[pkg] ?? const <SourceSearchItem>[];
                        final message = _sourceMessages[pkg];
                        final iconBytes = _icons[pkg];

                        return Builder(
                          builder: (cardContext) {
                            final sheetInfo = GlassModalSheetStateProvider.of(
                              cardContext,
                            );
                            final isSheetOpaque =
                                sheetInfo == null ||
                                sheetInfo.isExpanded ||
                                sheetInfo.progress >= _watchSheetFillThreshold;
                            final isDark =
                                GlassTheme.brightnessOf(cardContext) ==
                                Brightness.dark;
                            final cardColor = isSheetOpaque
                                ? null
                                : resolveGlassSolidSurfaceColor(cardContext)
                                      .withValues(alpha: isDark ? 0.55 : 0.45);

                            return GlassGroupedSection(
                              surfaceStyle: GlassSurfaceStyle.solid,
                              color: cardColor,
                              margin: EdgeInsets.zero,
                              children: <Widget>[
                                GlassListTile(
                                  leading: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: SizedBox(
                                      width: 32,
                                      height: 32,
                                      child: iconBytes != null
                                          ? Image.memory(
                                              iconBytes,
                                              fit: BoxFit.cover,
                                              gaplessPlayback: true,
                                            )
                                          : Icon(
                                              CupertinoIcons.globe,
                                              size: 22,
                                              color: systemBlue,
                                            ),
                                    ),
                                  ),
                                  title: Text(
                                    record.name,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                      color: labelColor,
                                    ),
                                  ),
                                  trailing: Icon(
                                    isExpanded
                                        ? CupertinoIcons.chevron_down
                                        : CupertinoIcons.chevron_right,
                                    size: 16,
                                    color: tertiaryLabel,
                                  ),
                                  onTap: _isBusy
                                      ? null
                                      : () => _handleSourceTap(record),
                                ),
                                if (isExpanded) ...<Widget>[
                                  for (final item in items)
                                    GlassListTile(
                                      contentPadding: const EdgeInsets.fromLTRB(
                                        60,
                                        12,
                                        16,
                                        12,
                                      ),
                                      title: Text(
                                        item.title,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          color: labelColor,
                                        ),
                                      ),
                                      trailing: GlassListTile.chevron,
                                      onTap: _isBusy
                                          ? null
                                          : () => _handleResultTap(pkg, item),
                                    ),
                                  if (message != null)
                                    GlassListTile(
                                      contentPadding: const EdgeInsets.fromLTRB(
                                        60,
                                        12,
                                        16,
                                        12,
                                      ),
                                      title: Text(
                                        message,
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          color: secondaryLabel,
                                        ),
                                      ),
                                      onTap: _isBusy
                                          ? null
                                          : () {
                                              if (_updateKeyword()) {
                                                unawaited(
                                                  _run(_WatchOp.search(pkg)),
                                                );
                                              }
                                            },
                                    ),
                                ],
                              ],
                            );
                          },
                        );
                      },
                    ),
            ),

            // Pinned bottom search field
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                bottomInset > 0 ? 18 : (safeBottom + 24),
              ),
              // Disabling the underlying CupertinoTextField adds a gray fill.
              child: IgnorePointer(
                ignoring: _isBusy,
                child: GlassTextField.search(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  readOnly: _isBusy,
                  placeholder: '输入番剧名称',
                  prefixIcon: Icon(
                    CupertinoIcons.search,
                    size: 18,
                    color: tertiaryLabel,
                  ),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : Icon(
                          CupertinoIcons.clear_circled_solid,
                          color: actionColor,
                        ),
                  suffixSemanticLabel: '清除搜索内容',
                  onSuffixTap: () {
                    _searchController.clear();
                    _handleSearchTextChanged('');
                  },
                  autocorrect: false,
                  enableSuggestions: false,
                  surfaceStyle: GlassSurfaceStyle.glass,
                  textStyle: TextStyle(
                    fontSize: 16,
                    color: _isBusy ? secondaryLabel : labelColor,
                  ),
                  placeholderStyle: TextStyle(
                    fontSize: 16,
                    color: tertiaryLabel,
                  ),
                  contextMenuBuilder: GlassEditMenu.adaptiveBuilder,
                  magnifierConfiguration:
                      GlassTextMagnifier.adaptiveConfiguration,
                  onChanged: _handleSearchTextChanged,
                  onSubmitted: _handleSearchSubmitted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
