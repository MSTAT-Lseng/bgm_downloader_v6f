// BgmLogger
// Log viewer opened from Settings: level/module filters, keyword search,
// single-entry inspection, log file export, and log clearing.

import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'LogEntry.dart';
import 'LogEntryDetailPage.dart';
import 'LogEntryTile.dart';
import 'LogFileStore.dart';
import 'LogLevel.dart';

/// Interactive viewer for locally persisted application logs.
class LogViewerPage extends StatefulWidget {
  static const String shareChannelName = 'm20.bgm.downloader.v5/share';
  static const int pageSize = 100;

  final LogFileStore? store;
  final Future<bool> Function(File file)? onShareExportedFile;
  final Future<bool> Function(String text)? onShareEntryText;

  const LogViewerPage({
    super.key,
    this.store,
    this.onShareExportedFile,
    this.onShareEntryText,
  });

  @override
  State<LogViewerPage> createState() => _LogViewerPageState();
}

class _LogViewerPageState extends State<LogViewerPage> {
  static const double _appBarToolbarHeight = 60.0;
  static const MethodChannel _shareChannel = MethodChannel(
    LogViewerPage.shareChannelName,
  );

  late LogFileStore _store;
  StreamSubscription<void>? _pruneSubscription;
  StreamSubscription<void>? _clearSubscription;

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  LogReadSnapshot? _snapshot;
  List<LogEntry> _filteredEntries = <LogEntry>[];
  List<String> _availableModules = <String>[];
  int _totalDiskBytes = 0;
  int? _nextOffset = 0;
  bool _isLoading = false;
  bool _isExporting = false;
  int _loadGeneration = 0;

  LogLevel? _selectedLevel;
  String? _selectedModule;
  String _searchKeyword = '';

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    _attachStore(widget.store ?? LogFileStore.shared);
    _reloadLogs();
  }

  @override
  void didUpdateWidget(LogViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextStore = widget.store ?? LogFileStore.shared;
    if (!identical(nextStore, _store)) {
      _detachStore();
      _attachStore(nextStore);
      _reloadLogs();
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _detachStore();
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _attachStore(LogFileStore store) {
    _store = store;
    _pruneSubscription = _store.onDidPrune.listen((_) {
      if (!mounted) {
        return;
      }
      _applyRetentionPrune();
    });
    _clearSubscription = _store.onDidClear.listen((_) {
      if (!mounted) {
        return;
      }
      setState(() => _selectedModule = null);
      _reloadLogs();
    });
  }

  void _detachStore() {
    unawaited(_pruneSubscription?.cancel());
    _pruneSubscription = null;
    unawaited(_clearSubscription?.cancel());
    _clearSubscription = null;
  }

  DateTime get _retentionCutoff => DateTime.now().subtract(
    Duration(hours: _store.retentionPolicy.maxAgeHours),
  );

  LogEntryQuery get _currentQuery => LogEntryQuery(
    level: _selectedLevel,
    module: _selectedModule,
    keyword: _searchKeyword.trim(),
  );

  void _applyRetentionPrune() {
    final cutoff = _retentionCutoff;
    final retained = _filteredEntries
        .where((entry) => !entry.timestamp.isBefore(cutoff))
        .toList(growable: false);
    if (retained.length != _filteredEntries.length) {
      setState(() => _filteredEntries = retained);
    } else {
      setState(() {});
    }
  }

  void _handleScroll() {
    _loadMoreIfNearBottom();
  }

  void _loadMoreIfNearBottom() {
    if (_isLoading || _nextOffset == null || _filteredEntries.isEmpty) {
      return;
    }
    if (!_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    if (position.pixels + 200 >= position.maxScrollExtent) {
      unawaited(_loadNextPage());
    }
  }

  void _reloadLogs() {
    _snapshot = null;
    _reloadPages();
  }

  void _reloadPages() {
    _loadGeneration++;
    _isExporting = false;
    _isLoading = false;
    _nextOffset = 0;
    _filteredEntries = <LogEntry>[];
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0.0);
    }
    setState(() {});
    unawaited(_loadNextPage());
  }

  Future<void> _loadNextPage() async {
    final offset = _nextOffset;
    if (_isLoading || offset == null) {
      return;
    }
    final generation = _loadGeneration;
    final existingSnapshot = _snapshot;
    final query = _currentQuery;

    setState(() => _isLoading = true);

    try {
      final loadedSnapshot =
          existingSnapshot ?? await _store.makeReadSnapshot();
      if (!mounted || generation != _loadGeneration) {
        return;
      }

      final effectiveModule =
          (query.module != null &&
              loadedSnapshot.availableModules.contains(query.module))
          ? query.module
          : null;
      final effectiveQuery = LogEntryQuery(
        level: query.level,
        module: effectiveModule,
        keyword: query.keyword,
      );
      final page = loadedSnapshot.loadPage(
        after: offset,
        limit: LogViewerPage.pageSize,
        query: effectiveQuery,
      );
      final cutoff = _retentionCutoff;
      final freshEntries = page.entries
          .where((entry) => !entry.timestamp.isBefore(cutoff))
          .toList(growable: false);

      setState(() {
        _snapshot = loadedSnapshot;
        _totalDiskBytes = loadedSnapshot.totalDiskBytes;
        _availableModules = loadedSnapshot.availableModules;
        _selectedModule = effectiveModule;
        _nextOffset = page.nextOffset;
        _filteredEntries = <LogEntry>[..._filteredEntries, ...freshEntries];
        _isLoading = false;
      });

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _loadGeneration) {
          _loadMoreIfNearBottom();
        }
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      setState(() => _isLoading = false);
    }
  }

  void _handleLevelSelected(LogLevel? level) {
    if (_selectedLevel == level) {
      return;
    }
    _selectedLevel = level;
    _reloadPages();
  }

  void _handleModuleSelected(String? module) {
    if (_selectedModule == module) {
      return;
    }
    _selectedModule = module;
    _reloadPages();
  }

  void _handleSearchChanged(String keyword) {
    if (keyword == _searchKeyword) {
      return;
    }
    _searchKeyword = keyword;
    _reloadPages();
  }

  Future<void> _handleExport() async {
    final snapshot = _snapshot;
    if (snapshot == null || _filteredEntries.isEmpty || _isExporting) {
      return;
    }
    final generation = _loadGeneration;
    final query = _currentQuery;

    setState(() => _isExporting = true);
    try {
      final entries = snapshot.matchingEntries(query);
      final exportFile = await _store.exportPlainTextFile(entries: entries);
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      setState(() => _isExporting = false);

      bool shared = false;
      final customHandler = widget.onShareExportedFile;
      if (customHandler != null) {
        shared = await customHandler(exportFile);
      } else {
        try {
          shared =
              await _shareChannel.invokeMethod<bool>(
                'shareFile',
                <String, String>{
                  'path': exportFile.path,
                  'mimeType': 'text/plain',
                  'title': '导出日志',
                },
              ) ??
              false;
        } on MissingPluginException {
          shared = false;
        } on PlatformException {
          shared = false;
        }
      }

      if (!shared && mounted) {
        await _presentErrorDialog(title: '导出日志失败', message: '无法调起系统分享面板');
      }
    } catch (error) {
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      setState(() => _isExporting = false);
      await _presentErrorDialog(title: '导出日志失败', message: error.toString());
    }
  }

  Future<void> _handleClearTapped(GlassMorphAnchor anchor) async {
    await showGlassConfirmationDialog<void>(
      context: context,
      morphFrom: anchor,
      title: '清空所有日志',
      message: '确定要删除本地保存的全部运行日志吗？此操作不可撤销。',
      cancelLabel: '取消',
      actions: <GlassConfirmationDialogAction>[
        GlassConfirmationDialogAction(
          label: '清空日志',
          isDestructive: true,
          onPressed: () => unawaited(_performClearAll()),
        ),
      ],
    );
  }

  Future<void> _performClearAll() async {
    try {
      await _store.clearAll();
      if (!mounted) {
        return;
      }
      setState(() => _selectedModule = null);
      _reloadLogs();
    } catch (error) {
      if (!mounted) {
        return;
      }
      await _presentErrorDialog(title: '清空日志失败', message: error.toString());
    }
  }

  Future<void> _presentErrorDialog({
    required String title,
    required String message,
  }) {
    return GlassDialog.show<void>(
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

  void _openEntryDetail(LogEntry entry) {
    Navigator.of(context).push(
      GlassPageRoute<void>(
        builder: (_) => LogEntryDetailPage(
          entry: entry,
          onShareText: widget.onShareEntryText,
        ),
      ),
    );
  }

  String _summaryText() {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return '正在加载日志…';
    }
    final sizeText = _formatBytes(_totalDiskBytes);
    final totalCount = snapshot.retainedCount(since: _retentionCutoff);
    final hasFilters =
        _selectedLevel != null ||
        _selectedModule != null ||
        _currentQuery.keyword.isNotEmpty;
    if (hasFilters) {
      final prefix = _nextOffset == null ? '筛选结果' : '已加载筛选结果';
      return '$prefix ${_filteredEntries.length} / $totalCount 条 · 占用 $sizeText';
    }
    return '已加载 ${_filteredEntries.length} / $totalCount 条日志 · 占用 $sizeText';
  }

  String? _emptyMessage() {
    if (_filteredEntries.isNotEmpty) {
      return null;
    }
    if (_isLoading) {
      return '正在加载日志…';
    }
    final snapshot = _snapshot;
    if (snapshot == null ||
        snapshot.retainedCount(since: _retentionCutoff) == 0) {
      return '暂无运行日志';
    }
    return '没有符合筛选条件的日志';
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    final kb = bytes / 1024.0;
    if (kb < 1024) {
      return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    }
    final mb = kb / 1024.0;
    if (mb < 1024) {
      return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
    }
    final gb = mb / 1024.0;
    return '${gb.toStringAsFixed(gb < 10 ? 1 : 0)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final secondaryBackground = CupertinoColors.secondarySystemBackground
        .resolveFrom(context);
    final listBackground = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final separatorColor = CupertinoColors.separator.resolveFrom(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final hairlineHeight = dpr > 0.0 ? 1.0 / dpr : 0.5;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final retainedCount =
        _snapshot?.retainedCount(since: _retentionCutoff) ?? 0;
    final canClear = retainedCount > 0;
    final canExport = _filteredEntries.isNotEmpty && !_isExporting;
    final emptyMessage = _emptyMessage();

    return GlassScaffold(
      extendBody: false,
      backgroundColor: secondaryBackground,
      appBar: GlassAppBar(
        toolbarHeight: _appBarToolbarHeight,
        backgroundColor: secondaryBackground,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('运行日志'),
        actions: <Widget>[
          GlassMorphTrigger(
            builder: (context, anchor) => GlassIconButton(
              icon: const Icon(CupertinoIcons.trash),
              semanticLabel: '清空日志',
              onPressed: canClear
                  ? () => unawaited(_handleClearTapped(anchor))
                  : null,
            ),
          ),
          GlassIconButton(
            icon: const Icon(CupertinoIcons.share),
            semanticLabel: '导出日志',
            onPressed: canExport ? () => unawaited(_handleExport()) : null,
          ),
        ],
      ),
      body: Material(
        type: MaterialType.transparency,
        child: Column(
          children: <Widget>[
            ColoredBox(
              color: secondaryBackground,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                    child: GlassSearchBar(
                      controller: _searchController,
                      placeholder: '搜索日志内容、模块或文件名',
                      height: 40,
                      surfaceStyle: GlassSurfaceStyle.solid,
                      useOwnLayer: true,
                      onChanged: _handleSearchChanged,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const ClampingScrollPhysics(),
                            child: Row(
                              children: <Widget>[
                                _LevelFilterChip(
                                  title: '全部',
                                  semanticLabel: '全部级别',
                                  selected: _selectedLevel == null,
                                  accentColor: CupertinoColors.systemBlue
                                      .resolveFrom(context),
                                  textColorWhenUnselected: CupertinoColors.label
                                      .resolveFrom(context),
                                  onTap: () => _handleLevelSelected(null),
                                ),
                                for (final level
                                    in LogLevel.values) ...<Widget>[
                                  const SizedBox(width: 6),
                                  _LevelFilterChip(
                                    title: level.shortCode,
                                    semanticLabel: level.displayName,
                                    selected: _selectedLevel == level,
                                    accentColor: level.resolveBadgeColor(
                                      context,
                                    ),
                                    textColorWhenUnselected: level
                                        .resolveBadgeColor(context),
                                    onTap: () => _handleLevelSelected(level),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _ModuleFilterButton(
                          selectedModule: _selectedModule,
                          availableModules: _availableModules,
                          onSelectModule: _handleModuleSelected,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      _summaryText(),
                      style: TextStyle(fontSize: 12, color: secondaryLabel),
                    ),
                  ),
                  SizedBox(
                    height: hairlineHeight,
                    child: ColoredBox(color: separatorColor),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ColoredBox(
                color: listBackground,
                child: Stack(
                  children: <Widget>[
                    CustomScrollView(
                      controller: _scrollController,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      slivers: <Widget>[
                        SliverList.builder(
                          itemCount: _filteredEntries.length,
                          itemBuilder: (context, index) {
                            final entry = _filteredEntries[index];
                            return LogEntryTile(
                              key: ValueKey<String>(entry.id),
                              entry: entry,
                              onTap: () => _openEntryDetail(entry),
                            );
                          },
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: 44.0 + bottomInset,
                            child: _isLoading && _filteredEntries.isNotEmpty
                                ? const Align(
                                    alignment: Alignment.topCenter,
                                    child: Padding(
                                      padding: EdgeInsets.only(top: 12),
                                      child: CupertinoActivityIndicator(
                                        radius: 10,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                    if (emptyMessage != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Center(
                              child: Text(
                                emptyMessage,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 16,
                                  color: secondaryLabel,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LevelFilterChip extends StatelessWidget {
  static const double _width = 50.0;

  final String title;
  final String semanticLabel;
  final bool selected;
  final Color accentColor;
  final Color textColorWhenUnselected;
  final VoidCallback onTap;

  const _LevelFilterChip({
    required this.title,
    required this.semanticLabel,
    required this.selected,
    required this.accentColor,
    required this.textColorWhenUnselected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final background = selected
        ? accentColor
        : CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final foreground = selected
        ? CupertinoColors.white
        : textColorWhenUnselected;

    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SizedBox(
            width: _width,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    title,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: foreground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModuleFilterButton extends StatelessWidget {
  final String? selectedModule;
  final List<String> availableModules;
  final ValueChanged<String?> onSelectModule;

  const _ModuleFilterButton({
    required this.selectedModule,
    required this.availableModules,
    required this.onSelectModule,
  });

  @override
  Widget build(BuildContext context) {
    final primaryColor = CupertinoTheme.of(context).primaryColor;
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final itemStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      color: labelColor,
      decoration: TextDecoration.none,
    );

    final menuItems = <Widget>[
      GlassMenuItem(
        title: '全部模块',
        titleStyle: itemStyle,
        semanticsSelected: selectedModule == null,
        trailing: selectedModule == null
            ? Icon(CupertinoIcons.checkmark, size: 16, color: primaryColor)
            : null,
        onTap: () => onSelectModule(null),
      ),
      for (final moduleName in availableModules)
        GlassMenuItem(
          title: moduleName,
          titleStyle: itemStyle,
          semanticsSelected: selectedModule == moduleName,
          trailing: selectedModule == moduleName
              ? Icon(CupertinoIcons.checkmark, size: 16, color: primaryColor)
              : null,
          onTap: () => onSelectModule(moduleName),
        ),
    ];

    return GlassMenu(
      menuSemanticLabel: '按模块筛选',
      items: menuItems,
      triggerBuilder: (context, toggleMenu) => Semantics(
        button: true,
        label: '筛选模块：${selectedModule ?? '全部模块'}',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: toggleMenu,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: primaryColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 112),
                    child: Text(
                      selectedModule ?? '全部模块',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: primaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    CupertinoIcons.chevron_down,
                    size: 11,
                    color: primaryColor,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
