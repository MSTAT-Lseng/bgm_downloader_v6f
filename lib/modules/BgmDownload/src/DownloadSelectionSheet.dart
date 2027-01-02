// BgmDownload
// Bottom-sheet line picker and multi-select episode list for batch caching.

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmDownload.dart';
import 'DownloadManager.dart';
import 'DownloadModels.dart';

/// Presents [DownloadSelectionSheet] inside an opaque grouped-background modal sheet.
Future<void> showDownloadSelectionSheet(
  BuildContext context, {
  required String seriesTitle,
  required List<DownloadCatalogLine> lines,
  required int initialLineIndex,
  ({int lineIndex, int episodeIndex})? initialSelectedEpisode,
  DownloadManager? manager,
  DownloadExistingEpisodeStatus? Function(Uri playPageURL)?
  existingStatusProvider,
  required void Function(
    BuildContext sheetContext,
    DownloadCatalogLine selectedLine,
    List<DownloadCatalogEpisode> selectedEpisodes,
  )
  onConfirmDownload,
}) {
  return GlassModalSheet.show<void>(
    context: context,
    initialState: GlassSheetState.half,
    detents: const <GlassSheetDetent>{
      GlassSheetDetent.medium,
      GlassSheetDetent.large,
    },
    surfaceStyle: GlassSurfaceStyle.solid,
    expandedColor: CupertinoColors.systemGroupedBackground.color,
    expandedDarkColor: CupertinoColors.systemGroupedBackground.darkColor,
    builder: (sheetContext) {
      final brightness = GlassTheme.brightnessOf(sheetContext);
      return CupertinoTheme(
        data: CupertinoThemeData(brightness: brightness),
        child: DownloadSelectionSheet(
          seriesTitle: seriesTitle,
          lines: lines,
          initialLineIndex: initialLineIndex,
          initialSelectedEpisode: initialSelectedEpisode,
          manager: manager,
          existingStatusProvider: existingStatusProvider,
          onConfirmDownload: (line, episodes) =>
              onConfirmDownload(sheetContext, line, episodes),
        ),
      );
    },
  );
}

/// Sheet allowing the user to pick a play line and multi-select episodes to download.
class DownloadSelectionSheet extends StatefulWidget {
  final String seriesTitle;
  final List<DownloadCatalogLine> lines;
  final int initialLineIndex;
  final ({int lineIndex, int episodeIndex})? initialSelectedEpisode;
  final DownloadManager? manager;
  final DownloadExistingEpisodeStatus? Function(Uri playPageURL)?
  existingStatusProvider;
  final void Function(
    DownloadCatalogLine selectedLine,
    List<DownloadCatalogEpisode> selectedEpisodes,
  )
  onConfirmDownload;

  const DownloadSelectionSheet({
    super.key,
    required this.seriesTitle,
    required this.lines,
    required this.initialLineIndex,
    this.initialSelectedEpisode,
    this.manager,
    this.existingStatusProvider,
    required this.onConfirmDownload,
  });

  @override
  State<DownloadSelectionSheet> createState() => _DownloadSelectionSheetState();
}

class _DownloadSelectionSheetState extends State<DownloadSelectionSheet> {
  late int _selectedLineIndex;
  final Set<int> _selectedEpisodeIndices = <int>{};
  List<DownloadExistingEpisodeStatus?> _episodeStatuses =
      <DownloadExistingEpisodeStatus?>[];
  Set<int> _selectableEpisodeIndices = <int>{};

  @override
  void initState() {
    super.initState();
    _selectedLineIndex =
        (widget.initialLineIndex >= 0 &&
            widget.initialLineIndex < widget.lines.length)
        ? widget.initialLineIndex
        : 0;

    final initial = widget.initialSelectedEpisode;
    if (initial != null &&
        initial.lineIndex == _selectedLineIndex &&
        _selectedLineIndex >= 0 &&
        _selectedLineIndex < widget.lines.length &&
        initial.episodeIndex >= 0 &&
        initial.episodeIndex <
            widget.lines[_selectedLineIndex].episodes.length) {
      _selectedEpisodeIndices.add(initial.episodeIndex);
    }

    _refreshEpisodeStatuses();
    widget.manager?.addListener(_handleManagerUpdated);
  }

  @override
  void didUpdateWidget(DownloadSelectionSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager)) {
      oldWidget.manager?.removeListener(_handleManagerUpdated);
      widget.manager?.addListener(_handleManagerUpdated);
      _refreshEpisodeStatuses();
    }
  }

  @override
  void dispose() {
    widget.manager?.removeListener(_handleManagerUpdated);
    super.dispose();
  }

  List<DownloadCatalogEpisode> get _currentEpisodes {
    if (_selectedLineIndex < 0 || _selectedLineIndex >= widget.lines.length) {
      return const <DownloadCatalogEpisode>[];
    }
    return widget.lines[_selectedLineIndex].episodes;
  }

  bool get _allSelectableSelected =>
      _selectableEpisodeIndices.isNotEmpty &&
      _selectedEpisodeIndices.length == _selectableEpisodeIndices.length;

  String get _episodeSectionTitle {
    final total = _currentEpisodes.length;
    if (total == 0) return '选择集数';
    return '选择集数（已选 ${_selectedEpisodeIndices.length} / $total 集）';
  }

  void _refreshEpisodeStatuses() {
    final episodes = _currentEpisodes;
    _episodeStatuses = [
      for (final episode in episodes)
        widget.existingStatusProvider?.call(episode.playPageURL),
    ];
    _selectableEpisodeIndices = <int>{
      for (var i = 0; i < _episodeStatuses.length; i++)
        if (_episodeStatuses[i] != DownloadExistingEpisodeStatus.completed) i,
    };
    _selectedEpisodeIndices.retainAll(_selectableEpisodeIndices);
  }

  void _handleManagerUpdated() {
    if (!mounted) return;
    final previous = _episodeStatuses;
    final previousSelected = Set<int>.of(_selectedEpisodeIndices);
    _refreshEpisodeStatuses();
    var changed = previous.length != _episodeStatuses.length;
    if (!changed) {
      for (var i = 0; i < previous.length; i++) {
        if (previous[i] != _episodeStatuses[i]) {
          changed = true;
          break;
        }
      }
    }
    if (changed || previousSelected.length != _selectedEpisodeIndices.length) {
      setState(() {});
    }
  }

  void _handleLineSelected(int index) {
    if (index == _selectedLineIndex) return;
    setState(() {
      _selectedLineIndex = index;
      _selectedEpisodeIndices.clear();
      _refreshEpisodeStatuses();
    });
  }

  void _handleToggleSelectAll() {
    if (widget.lines.isEmpty) return;
    setState(() {
      _refreshEpisodeStatuses();
      if (_allSelectableSelected) {
        _selectedEpisodeIndices.clear();
      } else {
        _selectedEpisodeIndices
          ..clear()
          ..addAll(_selectableEpisodeIndices);
      }
    });
  }

  void _handleToggleEpisode(int index) {
    if (!_selectableEpisodeIndices.contains(index)) return;
    setState(() {
      if (_selectedEpisodeIndices.contains(index)) {
        _selectedEpisodeIndices.remove(index);
      } else {
        _selectedEpisodeIndices.add(index);
      }
    });
  }

  void _handleConfirmTapped() {
    if (_selectedLineIndex < 0 || _selectedLineIndex >= widget.lines.length) {
      return;
    }
    _refreshEpisodeStatuses();
    if (_selectedEpisodeIndices.isEmpty) {
      setState(() {});
      return;
    }
    final line = widget.lines[_selectedLineIndex];
    final sorted = _selectedEpisodeIndices.toList()..sort();
    final chosen = [
      for (final index in sorted)
        if (index >= 0 && index < line.episodes.length) line.episodes[index],
    ];
    if (chosen.isEmpty) return;
    BgmDownload.logger.i(
      "Confirmed batch download for '${widget.seriesTitle}' (${line.title}, ${chosen.length} episodes)",
    );
    widget.onConfirmDownload(line, chosen);
  }

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final separatorColor = CupertinoColors.separator.resolveFrom(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final hairline = dpr > 0.0 ? 1.0 / dpr : 0.5;
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    final scrollProvider = ScrollControllerProvider.of(context);
    final selectedCount = _selectedEpisodeIndices.length;

    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: <Widget>[
          _buildHeader(context, labelColor),
          Expanded(
            child: widget.lines.isEmpty
                ? Center(
                    child: Text(
                      '暂无可下载的剧集',
                      style: TextStyle(
                        fontSize: 15.5,
                        color: CupertinoColors.secondaryLabel.resolveFrom(
                          context,
                        ),
                      ),
                    ),
                  )
                : CustomScrollView(
                    controller: scrollProvider?.controller,
                    physics:
                        scrollProvider?.physics ??
                        const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                    slivers: <Widget>[
                      SliverToBoxAdapter(
                        child: GlassGroupedSection(
                          surfaceStyle: GlassSurfaceStyle.solid,
                          margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                          children: <Widget>[
                            _SelectionLineRow(
                              lines: widget.lines,
                              selectedIndex: _selectedLineIndex,
                              onSelected: _handleLineSelected,
                            ),
                          ],
                        ),
                      ),
                      SliverGlassGroupedSection.builder(
                        key: ValueKey<int>(_selectedLineIndex),
                        surfaceStyle: GlassSurfaceStyle.solid,
                        margin: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        header: Semantics(
                          header: true,
                          child: Text(_episodeSectionTitle),
                        ),
                        itemCount: _currentEpisodes.length,
                        itemBuilder: (context, index) {
                          final episode = _currentEpisodes[index];
                          final status = index < _episodeStatuses.length
                              ? _episodeStatuses[index]
                              : null;
                          final isCompleted =
                              status == DownloadExistingEpisodeStatus.completed;
                          final isSelected = _selectedEpisodeIndices.contains(
                            index,
                          );
                          return _EpisodeSelectionRow(
                            title: episode.title,
                            existingStatus: status,
                            isSelected: isSelected,
                            isCompleted: isCompleted,
                            onTap: isCompleted
                                ? null
                                : () => _handleToggleEpisode(index),
                          );
                        },
                      ),
                    ],
                  ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: CupertinoColors.systemGroupedBackground.resolveFrom(
                context,
              ),
              border: Border(
                top: BorderSide(color: separatorColor, width: hairline),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, bottomSafe + 12),
              child: SizedBox(
                width: double.infinity,
                child: Semantics(
                  label: selectedCount > 0 ? '下载已选的 $selectedCount 集' : '下载',
                  child: GlassButton.custom(
                    surfaceStyle: GlassSurfaceStyle.solid,
                    style: GlassButtonStyle.prominent,
                    height: 50.0,
                    shape: const LiquidRoundedSuperellipse(borderRadius: 14),
                    enabled: selectedCount > 0,
                    onTap: _handleConfirmTapped,
                    child: Text(
                      selectedCount > 0 ? '下载（$selectedCount）' : '下载',
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, Color labelColor) {
    final canToggleSelectAll = _selectableEpisodeIndices.isNotEmpty;
    final selectAllLabel = _allSelectableSelected ? '取消全选' : '全选';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: SizedBox(
        height: 44.0,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 100),
                child: Text(
                  '选择下载集数',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: labelColor,
                  ),
                ),
              ),
            ),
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
            Align(
              alignment: Alignment.centerRight,
              child: GlassButton.custom(
                surfaceStyle: GlassSurfaceStyle.glass,
                useOwnLayer: true,
                quality: GlassQuality.premium,
                style: GlassButtonStyle.filled,
                height: 40.0,
                shape: const LiquidRoundedSuperellipse(borderRadius: 20),
                stretch: 0.12,
                enabled: canToggleSelectAll,
                onTap: _handleToggleSelectAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    selectAllLabel,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      color: labelColor,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectionLineRow extends StatelessWidget {
  final List<DownloadCatalogLine> lines;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const _SelectionLineRow({
    required this.lines,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final accent = CupertinoColors.systemBlue.resolveFrom(context);
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final title = lines[selectedIndex].title;
    final scaledSize = MediaQuery.textScalerOf(context).scale(16);

    return LayoutBuilder(
      builder: (context, constraints) => GlassMenu(
        menuSemanticLabel: '选择线路',
        useRootOverlay: true,
        autoAdjustToScreen: true,
        menuWidth: constraints.maxWidth.clamp(180.0, 360.0),
        menuPadding: const EdgeInsets.all(12),
        items: [
          for (final (index, line) in lines.indexed)
            GlassMenuItem(
              key: ValueKey<int>(index),
              title: line.title,
              maxLines: 2,
              semanticsSelected: index == selectedIndex,
              trailing: index == selectedIndex
                  ? Icon(CupertinoIcons.checkmark, size: 16, color: accent)
                  : null,
              onTap: () => onSelected(index),
            ),
        ],
        triggerBuilder: (context, toggleMenu) => Semantics(
          button: true,
          label: '选择线路',
          value: title,
          hint: '切换要下载的线路',
          onTap: toggleMenu,
          excludeSemantics: true,
          child: GlassListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            title: scaledSize >= 22
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: <Widget>[
                      Text(
                        '选择线路',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                          color: labelColor,
                        ),
                      ),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, color: accent),
                      ),
                    ],
                  )
                : Row(
                    spacing: 12,
                    children: <Widget>[
                      Text(
                        '选择线路',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                          color: labelColor,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          title,
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, color: accent),
                        ),
                      ),
                    ],
                  ),
            trailing: Icon(
              CupertinoIcons.chevron_up_chevron_down,
              color: accent,
              size: 16,
            ),
            onTap: toggleMenu,
          ),
        ),
      ),
    );
  }
}

class _EpisodeSelectionRow extends StatelessWidget {
  final String title;
  final DownloadExistingEpisodeStatus? existingStatus;
  final bool isSelected;
  final bool isCompleted;
  final VoidCallback? onTap;

  const _EpisodeSelectionRow({
    required this.title,
    required this.existingStatus,
    required this.isSelected,
    required this.isCompleted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final accent = CupertinoTheme.of(context).primaryColor;
    final status = existingStatus;
    final statusColor = status == DownloadExistingEpisodeStatus.completed
        ? CupertinoColors.systemGreen.resolveFrom(context)
        : CupertinoColors.systemOrange.resolveFrom(context);

    final semanticValue = isCompleted
        ? status?.displayTitle
        : <String>[isSelected ? '已勾选' : '未勾选', ?status?.displayTitle].join('，');

    return Semantics(
      button: true,
      enabled: !isCompleted,
      selected: !isCompleted && isSelected,
      label: title,
      value: semanticValue,
      hint: isCompleted ? null : '轻点切换是否下载此集',
      excludeSemantics: true,
      child: GlassListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        leading: Icon(
          isSelected
              ? CupertinoIcons.checkmark_circle_fill
              : CupertinoIcons.circle,
          size: 22,
          color: isSelected ? accent : tertiaryLabel,
        ),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
            color: labelColor,
          ),
        ),
        subtitle: status != null
            ? Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  status.displayTitle,
                  style: TextStyle(fontSize: 12.5, color: statusColor),
                ),
              )
            : null,
        onTap: onTap,
      ),
    );
  }
}
