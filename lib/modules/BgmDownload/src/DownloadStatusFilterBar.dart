// BgmDownload
// Horizontal scrollable pill bar filtering download tasks by status category.

import 'package:cupertino_ui/cupertino_ui.dart';

import 'DownloadModels.dart';

/// Scrollable row of pill buttons for selecting a [DownloadFilter].
class DownloadStatusFilterBar extends StatefulWidget {
  static const double barHeight = 48.0;
  static const double horizontalInset = 16.0;
  static const double chipSpacing = 8.0;

  final DownloadFilter selectedFilter;
  final Map<DownloadFilter, int> counts;
  final ValueChanged<DownloadFilter>? onSelectFilter;

  const DownloadStatusFilterBar({
    super.key,
    required this.selectedFilter,
    this.counts = const <DownloadFilter, int>{},
    this.onSelectFilter,
  });

  @override
  State<DownloadStatusFilterBar> createState() =>
      _DownloadStatusFilterBarState();
}

class _DownloadStatusFilterBarState extends State<DownloadStatusFilterBar> {
  final ScrollController _scrollController = ScrollController();
  final Map<DownloadFilter, GlobalKey> _chipKeys = <DownloadFilter, GlobalKey>{
    for (final filter in DownloadFilter.allFilters) filter: GlobalKey(),
  };

  @override
  void didUpdateWidget(DownloadStatusFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedFilter != oldWidget.selectedFilter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ensureChipVisibleIfClipped(widget.selectedFilter);
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _ensureChipVisibleIfClipped(DownloadFilter filter) {
    if (!mounted || !_scrollController.hasClients) return;
    final chipContext = _chipKeys[filter]?.currentContext;
    if (chipContext == null) return;
    final chipBox = chipContext.findRenderObject() as RenderBox?;
    final scrollBox = context.findRenderObject() as RenderBox?;
    if (chipBox == null || scrollBox == null || !chipBox.hasSize) return;

    final chipLeft = chipBox.localToGlobal(Offset.zero, ancestor: scrollBox).dx;
    final chipRight = chipLeft + chipBox.size.width;
    final viewWidth = scrollBox.size.width;
    if (chipLeft >= 0 && chipRight <= viewWidth) {
      // Already fully visible; avoid shifting the bar unnecessarily.
      return;
    }

    final position = _scrollController.position;
    double targetOffset = position.pixels;
    if (chipLeft < DownloadStatusFilterBar.horizontalInset) {
      targetOffset += chipLeft - DownloadStatusFilterBar.horizontalInset;
    } else if (chipRight >
        viewWidth - DownloadStatusFilterBar.horizontalInset) {
      targetOffset +=
          chipRight - (viewWidth - DownloadStatusFilterBar.horizontalInset);
    }
    final clamped = targetOffset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((clamped - position.pixels).abs() > 0.5) {
      _scrollController.animateTo(
        clamped,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _handleFilterTapped(DownloadFilter filter) {
    if (filter == widget.selectedFilter) return;
    widget.onSelectFilter?.call(filter);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureChipVisibleIfClipped(filter);
    });
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final separatorColor = CupertinoColors.separator.resolveFrom(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final separatorHeight = dpr > 0.0 ? 1.0 / dpr : 0.5;
    final filters = DownloadFilter.allFilters;

    return ColoredBox(
      color: backgroundColor,
      child: SizedBox(
        height: DownloadStatusFilterBar.barHeight,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: SingleChildScrollView(
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: DownloadStatusFilterBar.horizontalInset,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    for (var i = 0; i < filters.length; i++) ...<Widget>[
                      if (i > 0)
                        const SizedBox(
                          width: DownloadStatusFilterBar.chipSpacing,
                        ),
                      _buildFilterChip(context, filters[i]),
                    ],
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: separatorHeight,
              child: ColoredBox(
                color: separatorColor.withValues(alpha: separatorColor.a * 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(BuildContext context, DownloadFilter filter) {
    final isSelected = filter == widget.selectedFilter;
    final count = widget.counts[filter] ?? 0;
    final titleText = count > 0
        ? '${filter.displayName} $count'
        : filter.displayName;

    final Color backgroundColor;
    final Color foregroundColor;
    if (isSelected) {
      backgroundColor = switch (filter) {
        DownloadFilterAll() => CupertinoTheme.of(context).primaryColor,
        DownloadFilterCategory(category: DownloadStatusCategory.downloading) =>
          CupertinoColors.systemBlue.resolveFrom(context),
        DownloadFilterCategory(category: DownloadStatusCategory.queued) =>
          CupertinoColors.systemOrange.resolveFrom(context),
        DownloadFilterCategory(category: DownloadStatusCategory.finished) =>
          CupertinoColors.systemGreen.resolveFrom(context),
      };
      foregroundColor = CupertinoColors.white;
    } else {
      backgroundColor = CupertinoColors.secondarySystemFill.resolveFrom(
        context,
      );
      foregroundColor = CupertinoColors.label.resolveFrom(context);
    }

    const tabular = <FontFeature>[FontFeature.tabularFigures()];
    final selectedStyle = TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      color: foregroundColor,
      fontFeatures: tabular,
    );
    final regularStyle = TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w400,
      color: foregroundColor,
      fontFeatures: tabular,
    );

    return Semantics(
      key: _chipKeys[filter],
      button: true,
      selected: isSelected,
      label: titleText,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleFilterTapped(filter),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            // Reserve the selected semibold width so toggling weight never shifts adjacent pills.
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Visibility(
                  visible: false,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: Text(titleText, maxLines: 1, style: selectedStyle),
                ),
                Text(
                  titleText,
                  maxLines: 1,
                  style: isSelected ? selectedStyle : regularStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
