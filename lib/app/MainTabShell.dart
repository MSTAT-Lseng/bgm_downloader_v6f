// App
// Root shell with four tabs: calendar / favorites / sources / settings.
// TODO: Wire navigation between tabs and the subject detail page.

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoColors, CupertinoIcons;
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../modules/BgmCalendar/BgmCalendar.dart';
import '../modules/BgmFavorite/BgmFavorite.dart';
import '../modules/BgmSettings/BgmSettings.dart';
import '../modules/BgmSourceModule/BgmSourceModule.dart';
import '../modules/BgmSubjectDetail/BgmSubjectDetail.dart';
import '../modules/BgmURLRewrite/BgmURLRewrite.dart';

class MainTabShell extends StatefulWidget {
  const MainTabShell({super.key});

  @override
  State<MainTabShell> createState() => _MainTabShellState();
}

class _MainTabShellState extends State<MainTabShell> {
  // Single source of truth for the tab labels, also used as the app bar title.
  static const List<String> _titles = <String>['日历', '收藏', '源', '设置'];
  static const double _appBarToolbarHeight = 60.0;

  final CalendarPageController _calendarController = CalendarPageController();
  final ScrollController _settingsScrollController = ScrollController();
  late final List<Widget> _pages;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _pages = <Widget>[
      CalendarPage(
        controller: _calendarController,
        onSelectSubject: _openSubjectDetail,
      ),
      const FavoritesPage(),
      const SourceManagementPage(),
      SettingsPage(
        scrollController: _settingsScrollController,
        miscActions: SettingsMiscActions(onOpenURLRewrite: _openURLRewriteList),
      ),
    ];
  }

  void _openURLRewriteList() {
    Navigator.of(context).push(
      GlassPageRoute<void>(
        builder: (_) => URLRewriteListPage(store: URLRewriteStore.shared),
      ),
    );
  }

  void _openSubjectDetail(CalendarSubject subject) {
    final preview = SubjectDetailPreview(
      title: subject.displayTitle,
      coverURL: subject.preferredCoverURL,
      airDate: subject.airDate,
      ratingScore: subject.rating?.score,
      ratingTotal: subject.rating?.total,
    );
    Navigator.of(context).push(
      GlassPageRoute<void>(
        builder: (_) =>
            SubjectDetailPage(subjectID: subject.id, preview: preview),
      ),
    );
  }

  @override
  void dispose() {
    _calendarController.dispose();
    _settingsScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCalendarTab = _selectedIndex == 0;
    final isSettingsTab = _selectedIndex == 3;
    final backgroundColor = isSettingsTab
        ? CupertinoColors.systemGroupedBackground.resolveFrom(context)
        : CupertinoColors.systemBackground.resolveFrom(context);
    return GlassScaffold(
      // Explicit so the scroll edge fade never falls back to the near-black
      // CupertinoTheme.scaffoldBackgroundColor. The dynamic color resolves
      // against the system brightness.
      backgroundColor: backgroundColor,
      appBar: GlassAppBar(
        title: Text(_titles[_selectedIndex]),
        toolbarHeight: _appBarToolbarHeight,
        scrollController: isCalendarTab
            ? _calendarController.scrollController
            : isSettingsTab
            ? _settingsScrollController
            : null,
        actions: isCalendarTab
            ? <Widget>[
                GlassIconButton(
                  icon: const Icon(CupertinoIcons.search),
                  semanticLabel: '搜索番剧',
                  onPressed: _calendarController.toggleSearch,
                ),
              ]
            : null,
      ),
      body: _pages[_selectedIndex],
      // Material supplies the ambient text style for the tab labels. The bar's
      // own label style is `inherit: true`, so without a Material ancestor it
      // merges into the fallback error style and keeps its yellow underline.
      bottomBar: Material(
        type: MaterialType.transparency,
        child: GlassTabBar.bottom(
          selectedIndex: _selectedIndex,
          onTabSelected: (index) {
            if (index != 0 && _calendarController.isSearchVisible) {
              _calendarController.closeSearch();
            }
            setState(() => _selectedIndex = index);
          },
          // Not const: the labels come from _titles so the app bar title and
          // the tab labels cannot drift apart.
          tabs: <GlassTab>[
            GlassTab(
              icon: const Icon(CupertinoIcons.calendar),
              label: _titles[0],
              semanticsIdentifier: 'tab_calendar',
            ),
            GlassTab(
              icon: const Icon(CupertinoIcons.star),
              label: _titles[1],
              semanticsIdentifier: 'tab_favorite',
            ),
            GlassTab(
              icon: const Icon(CupertinoIcons.globe),
              label: _titles[2],
              semanticsIdentifier: 'tab_source',
            ),
            GlassTab(
              icon: const Icon(CupertinoIcons.gear_alt_fill),
              label: _titles[3],
              semanticsIdentifier: 'tab_settings',
            ),
          ],
        ),
      ),
    );
  }
}
