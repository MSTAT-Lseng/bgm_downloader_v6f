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

class MainTabShell extends StatefulWidget {
  const MainTabShell({super.key});

  @override
  State<MainTabShell> createState() => _MainTabShellState();
}

class _MainTabShellState extends State<MainTabShell> {
  static const List<Widget> _pages = <Widget>[
    CalendarPage(),
    FavoritesPage(),
    SourceManagementPage(),
    SettingsPage(),
  ];

  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      // Explicit so the scroll edge fade never falls back to the near-black
      // CupertinoTheme.scaffoldBackgroundColor. The dynamic color resolves
      // against the system brightness.
      backgroundColor: CupertinoColors.systemBackground.resolveFrom(context),
      body: _pages[_selectedIndex],
      // Material supplies the ambient text style for the tab labels. The bar's
      // own label style is `inherit: true`, so without a Material ancestor it
      // merges into the fallback error style and keeps its yellow underline.
      bottomBar: Material(
        type: MaterialType.transparency,
        child: GlassTabBar.bottom(
          selectedIndex: _selectedIndex,
          onTabSelected: (index) => setState(() => _selectedIndex = index),
          tabs: const <GlassTab>[
            GlassTab(
              icon: Icon(CupertinoIcons.calendar),
              label: '日历',
              semanticsIdentifier: 'tab_calendar',
            ),
            GlassTab(
              icon: Icon(CupertinoIcons.star),
              label: '收藏',
              semanticsIdentifier: 'tab_favorite',
            ),
            GlassTab(
              icon: Icon(CupertinoIcons.globe),
              label: '源',
              semanticsIdentifier: 'tab_source',
            ),
            GlassTab(
              icon: Icon(CupertinoIcons.gear_alt_fill),
              label: '设置',
              semanticsIdentifier: 'tab_settings',
            ),
          ],
        ),
      ),
    );
  }
}
