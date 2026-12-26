// BgmFavorite
// Horizontal scrollable filter bar for filtering favorites by collection status.

import 'package:cupertino_ui/cupertino_ui.dart';

import 'FavoriteModels.dart';

/// Scrollable row of pill buttons for selecting a [FavoriteFilter].
class FavoriteStatusFilterBar extends StatefulWidget {
  static const double barHeight = 48.0;
  static const double horizontalInset = 16.0;
  static const double chipSpacing = 8.0;

  final FavoriteFilter selectedFilter;
  final Map<FavoriteFilter, int> counts;
  final ValueChanged<FavoriteFilter>? onSelectFilter;

  const FavoriteStatusFilterBar({
    super.key,
    required this.selectedFilter,
    this.counts = const <FavoriteFilter, int>{},
    this.onSelectFilter,
  });

  @override
  State<FavoriteStatusFilterBar> createState() =>
      _FavoriteStatusFilterBarState();
}

class _FavoriteStatusFilterBarState extends State<FavoriteStatusFilterBar> {
  final Map<FavoriteFilter, GlobalKey> _chipKeys = <FavoriteFilter, GlobalKey>{
    for (final filter in FavoriteFilter.allFilters) filter: GlobalKey(),
  };

  @override
  void didUpdateWidget(FavoriteStatusFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedFilter != oldWidget.selectedFilter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ensureChipVisible(widget.selectedFilter);
      });
    }
  }

  void _ensureChipVisible(FavoriteFilter filter) {
    if (!mounted) {
      return;
    }
    final chipContext = _chipKeys[filter]?.currentContext;
    if (chipContext == null) {
      return;
    }
    Scrollable.ensureVisible(
      chipContext,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: 0.5,
    );
  }

  void _handleFilterTapped(FavoriteFilter filter) {
    if (filter == widget.selectedFilter) {
      return;
    }
    widget.onSelectFilter?.call(filter);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureChipVisible(filter);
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
    final filters = FavoriteFilter.allFilters;

    return ColoredBox(
      color: backgroundColor,
      child: SizedBox(
        height: FavoriteStatusFilterBar.barHeight,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: FavoriteStatusFilterBar.horizontalInset,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    for (var i = 0; i < filters.length; i++) ...<Widget>[
                      if (i > 0)
                        const SizedBox(
                          width: FavoriteStatusFilterBar.chipSpacing,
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

  Widget _buildFilterChip(BuildContext context, FavoriteFilter filter) {
    final isSelected = filter == widget.selectedFilter;
    final count = widget.counts[filter] ?? 0;
    final titleText = count > 0
        ? '${filter.displayName} $count'
        : filter.displayName;

    final Color backgroundColor;
    final Color foregroundColor;
    if (isSelected) {
      backgroundColor = switch (filter) {
        AllFavoriteFilter() => CupertinoTheme.of(context).primaryColor,
        StatusFavoriteFilter(:final status) => status.accentColor.resolveFrom(
          context,
        ),
      };
      foregroundColor = CupertinoColors.white;
    } else {
      backgroundColor = CupertinoColors.secondarySystemFill.resolveFrom(
        context,
      );
      foregroundColor = CupertinoColors.label.resolveFrom(context);
    }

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
            child: Text(
              titleText,
              maxLines: 1,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                color: foregroundColor,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
