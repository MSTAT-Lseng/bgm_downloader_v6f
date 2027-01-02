// BgmSubjectDetail
// Horizontal tab bar for switching between subject detail sections.

import 'package:cupertino_ui/cupertino_ui.dart';

/// Sections displayed in the subject detail tab bar.
enum SubjectDetailTab {
  overview('概览', CupertinoIcons.doc_text),
  wiki('Wiki', CupertinoIcons.book),
  statistics('统计', CupertinoIcons.chart_bar),
  comments('吐槽', CupertinoIcons.chat_bubble_2);

  const SubjectDetailTab(this.title, this.placeholderIcon);

  final String title;
  final IconData placeholderIcon;

  String get placeholderMessage => '$title功能待实现。';
}

/// Four-tab bar with an animated capsule underline indicator below the active
/// tab.
class SubjectTabBar extends StatelessWidget {
  static const double barHeight = 44.0;
  static const double indicatorWidth = 28.0;
  static const double indicatorHeight = 3.0;
  static const double horizontalInset = 32.0;

  final SubjectDetailTab selectedTab;
  final ValueChanged<SubjectDetailTab> onSelectTab;
  final Color? activeColor;
  final Color? inactiveColor;

  const SubjectTabBar({
    super.key,
    required this.selectedTab,
    required this.onSelectTab,
    this.activeColor,
    this.inactiveColor,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedActiveColor =
        activeColor ?? CupertinoTheme.of(context).primaryColor;
    final resolvedInactiveColor =
        inactiveColor ?? CupertinoColors.secondaryLabel.resolveFrom(context);
    final tabs = SubjectDetailTab.values;

    return SizedBox(
      height: barHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: horizontalInset),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slotWidth = constraints.maxWidth / tabs.length;
            final indicatorLeft =
                slotWidth * selectedTab.index +
                (slotWidth - indicatorWidth) / 2;

            return Stack(
              children: <Widget>[
                Positioned.fill(
                  bottom: indicatorHeight,
                  child: Row(
                    children: <Widget>[
                      for (final tab in tabs)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: tab == selectedTab,
                            label: tab.title,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: tab == selectedTab
                                  ? null
                                  : () => onSelectTab(tab),
                              child: Center(
                                child: Text(
                                  tab.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: tab == selectedTab
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: tab == selectedTab
                                        ? resolvedActiveColor
                                        : resolvedInactiveColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeInOut,
                  left: indicatorLeft,
                  bottom: 0,
                  width: indicatorWidth,
                  height: indicatorHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: resolvedActiveColor,
                      borderRadius: BorderRadius.circular(indicatorHeight / 2),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
