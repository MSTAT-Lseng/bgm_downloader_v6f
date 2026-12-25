// App
// Root shell with four tabs: calendar / favorites / sources / settings.
// TODO: Wire navigation between tabs and remaining feature modules.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoColors, CupertinoIcons;
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../modules/BgmCalendar/BgmCalendar.dart';
import '../modules/BgmFavorite/BgmFavorite.dart';
import '../modules/BgmLogger/BgmLogger.dart';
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
  static final BgmLogger _logger = BgmLogger.module('App');

  final FavoriteStore _favoriteStore = FavoriteStore();
  final SubjectDetailClient _subjectDetailClient = SubjectDetailClient();
  final CalendarPageController _calendarController = CalendarPageController();
  final FavoritesPageController _favoritesController =
      FavoritesPageController();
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
      FavoritesPage(
        store: _favoriteStore,
        controller: _favoritesController,
        metadataLoader: _loadFavoriteMetadata,
        onSelectFavorite: _openSubjectDetailFromFavorite,
      ),
      const SourceManagementPage(),
      SettingsPage(
        scrollController: _settingsScrollController,
        miscActions: SettingsMiscActions(onOpenURLRewrite: _openURLRewriteList),
      ),
    ];
  }

  Future<FavoriteSubjectMetadata> _loadFavoriteMetadata(int subjectID) async {
    final detail = await _subjectDetailClient.fetchSubject(subjectID);
    return FavoriteSubjectMetadata(
      title: detail.displayTitle,
      coverURL: detail.preferredCoverURL,
      airDate: detail.date,
      ratingScore: detail.rating.score,
      ratingTotal: detail.rating.total,
    );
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
    _pushSubjectDetail(
      subjectID: subject.id,
      preview: preview,
      initialFavoriteEntry: null,
    );
  }

  void _openSubjectDetailFromFavorite(
    FavoriteEntry entry,
    FavoriteSubjectMetadata? metadata,
  ) {
    final preview = metadata == null
        ? null
        : SubjectDetailPreview(
            title: metadata.title,
            coverURL: metadata.coverURL,
            airDate: metadata.airDate,
            ratingScore: metadata.ratingScore,
            ratingTotal: metadata.ratingTotal,
          );
    _logger.v('Navigating from Favorites to subject ${entry.subjectID}');
    _pushSubjectDetail(
      subjectID: entry.subjectID,
      preview: preview,
      initialFavoriteEntry: entry,
    );
  }

  void _pushSubjectDetail({
    required int subjectID,
    SubjectDetailPreview? preview,
    FavoriteEntry? initialFavoriteEntry,
  }) {
    final detailController = SubjectDetailPageController();
    var isPresentingFavoriteEditor = false;

    final route = GlassPageRoute<void>(
      builder: (routeContext) => SubjectDetailPage(
        subjectID: subjectID,
        preview: preview,
        client: _subjectDetailClient,
        controller: detailController,
        initialFavoriteState: _makeFavoriteButtonState(initialFavoriteEntry),
        favoriteStateProvider: () async {
          try {
            final entry = await _favoriteStore.favorite(subjectID);
            return _makeFavoriteButtonState(entry);
          } catch (error, stackTrace) {
            _logger.e(
              'Failed to refresh favorite state for subject $subjectID',
              error: error,
              stackTrace: stackTrace,
            );
            return SubjectFavoriteButtonState.notFavorited;
          }
        },
        onFavoriteTapped: (detail) {
          if (isPresentingFavoriteEditor) {
            return;
          }
          isPresentingFavoriteEditor = true;
          unawaited(
            _presentFavoriteEditor(
              routeContext: routeContext,
              detailController: detailController,
              subjectID: subjectID,
              detail: detail,
              preview: preview,
            ).whenComplete(() => isPresentingFavoriteEditor = false),
          );
        },
      ),
    );

    unawaited(
      Navigator.of(context).push(route).whenComplete(detailController.dispose),
    );
  }

  Future<void> _presentFavoriteEditor({
    required BuildContext routeContext,
    required SubjectDetailPageController detailController,
    required int subjectID,
    required SubjectDetail? detail,
    required SubjectDetailPreview? preview,
  }) async {
    final FavoriteEntry? existingEntry;
    try {
      existingEntry = await _favoriteStore.favorite(subjectID);
    } catch (error, stackTrace) {
      _logger.e(
        'Failed to read favorite entry for subject $subjectID',
        error: error,
        stackTrace: stackTrace,
      );
      if (!routeContext.mounted) {
        return;
      }
      await GlassDialog.show<void>(
        context: routeContext,
        title: '读取收藏失败',
        message: error.toString(),
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '好',
            isPrimary: true,
            onPressed: () => Navigator.of(routeContext).pop(),
          ),
        ],
      );
      return;
    }

    if (!routeContext.mounted) {
      return;
    }

    final subjectTitle = detail?.displayTitle ?? preview?.title;
    await showFavoriteEditorSheet(
      routeContext,
      subjectID: subjectID,
      subjectTitle: subjectTitle,
      existingEntry: existingEntry,
      store: _favoriteStore,
      onDidSave: (savedEntry) {
        detailController.updateFavoriteState(
          _makeFavoriteButtonState(savedEntry),
        );
        final metadata = _makeFavoriteMetadata(
          detail: detail,
          preview: preview,
        );
        if (metadata != null) {
          _favoritesController.updateCachedMetadata(metadata, subjectID);
        }
        _favoritesController.reloadFavorites();
      },
      onDidRemove: () {
        detailController.updateFavoriteState(
          SubjectFavoriteButtonState.notFavorited,
        );
        _favoritesController.reloadFavorites();
      },
    );
  }

  static SubjectFavoriteButtonState _makeFavoriteButtonState(
    FavoriteEntry? entry,
  ) {
    if (entry == null) {
      return SubjectFavoriteButtonState.notFavorited;
    }
    final title = entry.rating != null
        ? '${entry.status.displayName} · ${entry.rating}分'
        : entry.status.displayName;
    final accent = switch (entry.status) {
      FavoriteStatus.wish => SubjectFavoriteAccent.pink,
      FavoriteStatus.doing => SubjectFavoriteAccent.blue,
      FavoriteStatus.collect => SubjectFavoriteAccent.green,
      FavoriteStatus.onHold => SubjectFavoriteAccent.orange,
      FavoriteStatus.dropped => SubjectFavoriteAccent.gray,
    };

    return SubjectFavoriteButtonState(
      title: title,
      isFavorited: true,
      icon: entry.status.icon,
      symbolName: entry.status.symbolName,
      accent: accent,
    );
  }

  static FavoriteSubjectMetadata? _makeFavoriteMetadata({
    required SubjectDetail? detail,
    required SubjectDetailPreview? preview,
  }) {
    if (detail != null) {
      return FavoriteSubjectMetadata(
        title: detail.displayTitle,
        coverURL: detail.preferredCoverURL,
        airDate: detail.date,
        ratingScore: detail.rating.score,
        ratingTotal: detail.rating.total,
      );
    }
    final trimmedTitle = preview?.title?.trim() ?? '';
    if (trimmedTitle.isNotEmpty) {
      return FavoriteSubjectMetadata(
        title: trimmedTitle,
        coverURL: preview?.coverURL,
        airDate: preview?.airDate,
        ratingScore: preview?.ratingScore,
        ratingTotal: preview?.ratingTotal,
      );
    }
    return null;
  }

  @override
  void dispose() {
    _calendarController.dispose();
    _favoritesController.dispose();
    _settingsScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCalendarTab = _selectedIndex == 0;
    final isFavoritesTab = _selectedIndex == 1;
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
            : isFavoritesTab
            ? _favoritesController.scrollController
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
