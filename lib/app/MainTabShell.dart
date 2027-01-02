// App
// Root shell with four tabs: calendar / favorites / sources / settings.
// TODO: Wire navigation between tabs and remaining feature modules.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoColors, CupertinoIcons;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../modules/BgmCalendar/BgmCalendar.dart';
import '../modules/BgmComments/BgmComments.dart';
import '../modules/BgmCore/BgmCore.dart';
import '../modules/BgmDownload/BgmDownload.dart';
import '../modules/BgmFavorite/BgmFavorite.dart';
import '../modules/BgmImportExport/BgmImportExport.dart';
import '../modules/BgmLogger/BgmLogger.dart';
import '../modules/BgmOnboarding/BgmOnboarding.dart';
import '../modules/BgmSearch/BgmSearch.dart';
import '../modules/BgmSettings/BgmSettings.dart';
import '../modules/BgmSourceModule/BgmSourceModule.dart';
import '../modules/BgmSourceParser/BgmSourceParser.dart';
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
  static const MethodChannel _externalUrlChannel = MethodChannel(
    'm20.bgm.downloader.v5/external_url',
  );
  static final BgmLogger _logger = BgmLogger.module('App');

  final FavoriteStore _favoriteStore = FavoriteStore();
  final SourceModuleStore _sourceModuleStore = SourceModuleStore();
  final SourceUpdateClient _sourceUpdateClient = SourceUpdateClient();
  final AppUpdateClient _updateClient = AppUpdateClient();
  late final AppLifecycleListener _lifecycle;
  bool _checkingOnboarding = false;
  bool _startedUpdateCheck = false;
  final SubjectDetailClient _subjectDetailClient = SubjectDetailClient();
  final DownloadManager _downloadManager = DownloadManager(
    playbackPreferences: PlaybackPreferences.shared,
  );
  bool _isPresentingDownloadSheet = false;
  final CalendarPageController _calendarController = CalendarPageController();
  final FavoritesPageController _favoritesController =
      FavoritesPageController();
  final SourceManagementPageController _sourcesController =
      SourceManagementPageController();
  final ScrollController _settingsScrollController = ScrollController();
  late final ImportExportCoordinator _importExportCoordinator =
      ImportExportCoordinator(
        service: ImportExportService(
          favoriteStore: _favoriteStore,
          sourceModuleStore: _sourceModuleStore,
          urlRewriteStore: URLRewriteStore.shared,
        ),
        onImportFinished: (_) {
          _favoritesController.reloadFavorites();
          _sourcesController.reloadSources();
        },
      );
  late final List<Widget> _pages;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _downloadManager.setStreamResolver(_makeDownloadStreamResolver());
    unawaited(_downloadManager.prepare());
    _sourcesController.addListener(_handleSourcesControllerChanged);
    _lifecycle = AppLifecycleListener(onResume: _ensureOnboarding);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_ensureOnboarding());
    });
    _pages = <Widget>[
      CalendarPage(
        controller: _calendarController,
        onSelectSubject: _openSubjectDetail,
        onSearchKeyword: _openSearchResults,
      ),
      FavoritesPage(
        store: _favoriteStore,
        controller: _favoritesController,
        metadataLoader: _loadFavoriteMetadata,
        onSelectFavorite: _openSubjectDetailFromFavorite,
      ),
      SourceManagementPage(
        store: _sourceModuleStore,
        controller: _sourcesController,
        updateClient: _sourceUpdateClient,
        onInstallRecommendedSources: _showPresetModules,
      ),
      SettingsPage(
        scrollController: _settingsScrollController,
        updateClient: _updateClient,
        onOpenExternalURL: _openExternalURL,
        importExportActions: SettingsImportExportActions(
          onExport: () => _importExportCoordinator.exportArchive(context),
          onImport: () => _importExportCoordinator.importArchive(context),
        ),
        miscActions: SettingsMiscActions(
          onOpenURLRewrite: _openURLRewriteList,
          onClearWebViewCache: SourceWebViewDataStore.shared.clearAllData,
        ),
      ),
    ];
  }

  Future<void> _ensureOnboarding() async {
    if (_checkingOnboarding || !mounted) return;
    _checkingOnboarding = true;
    try {
      var completed = false;
      try {
        completed = await OnboardingPreferences.shared.hasCompletedOnboarding;
      } catch (error) {
        _logger.w('Could not read onboarding state', error: error);
      }
      if (!mounted) return;
      if (!completed) {
        if (ModalRoute.of(context)?.isCurrent != true) return;
        final finished = await OnboardingPage(
          installedModulesProvider: _installedPresetModules,
          installModule: _installPresetModule,
          onDidInstallModules: _sourcesController.reloadSources,
        ).show(context);
        if (!mounted || finished != true) return;
      }
      if (_startedUpdateCheck) return;
      _startedUpdateCheck = true;
      unawaited(_startLaunchChecks());
    } finally {
      _checkingOnboarding = false;
    }
  }

  Future<void> _startLaunchChecks() async {
    final checker = AppUpdateAutoChecker(
      client: _updateClient,
      onOpenExternalURL: _openExternalURL,
    );
    await checker.checkOnLaunch(context);
    if (!mounted) return;
    var moduleCheckEnabled = true;
    try {
      moduleCheckEnabled =
          await AppUpdatePreferences.shared.isModuleCheckEnabled;
    } catch (error) {
      _logger.w('Could not read module update preference', error: error);
    }
    if (!moduleCheckEnabled) {
      _logger.v('Module update check is off; skipping launch check');
      return;
    }
    if (!mounted) return;
    await _checkModulesOnLaunch();
  }

  Future<void> _checkModulesOnLaunch() async {
    List<InstalledSourceRecord> records = const [];
    try {
      records = await _sourceModuleStore.listSources();
    } catch (error) {
      _logger.w(
        'Could not list installed sources for launch check',
        error: error,
      );
    }
    if (!mounted) return;
    final installedPackages = records.map((r) => r.packageName).toSet();
    final updatesFuture = _sourceUpdateClient.checkForLaunchUpdates(records);
    final recommendationsFuture = RecommendedModuleLaunchChecker().check(
      installedPackages: installedPackages,
    );
    final updates = await updatesFuture;
    final newRecommendations = await recommendationsFuture;
    if (!mounted) return;

    if (updates.isNotEmpty) {
      final accepted = await _waitForChoice(
        title: '发现模块更新',
        message: updates.map((u) => u.installed.name).join('\n'),
        acceptTitle: '立即更新',
        cancelTitle: '稍后',
      );
      if (accepted == true) {
        final successful = await _sourceUpdateClient.performLaunchUpdates(
          updates,
          store: _sourceModuleStore,
          isCancelled: () => !mounted,
        );
        if (!mounted) return;
        _sourcesController.reloadSources();
        if (successful.isNotEmpty) {
          await _waitForDismissal(
            title: '模块更新完成',
            message: successful.map((r) => r.name).join('\n'),
          );
        }
        if (!mounted) return;
      }
    }

    if (newRecommendations.isEmpty) return;
    final install = await _waitForChoice(
      title: '有新模块可以安装',
      message: newRecommendations.map((item) => item.name).join('\n'),
      acceptTitle: '安装',
      cancelTitle: '不安装',
    );
    if (install == null) return;
    if (!install) {
      try {
        await OnboardingPreferences.shared.declineRecommendations(
          newRecommendations,
        );
      } catch (error) {
        _logger.w('Could not persist declined recommendations', error: error);
      }
      return;
    }

    final successfulNames = <String>[];
    final successfulPackages = <String>[];
    for (final item in newRecommendations) {
      if (!mounted) break;
      final url = item.resolvedDownloadURL;
      if (url == null) {
        _logger.e(
          'Recommended module has an invalid download URL: ${item.package}',
        );
        continue;
      }
      try {
        await _sourceUpdateClient.downloadAndInstall(
          url,
          expectedPackageName: item.package,
          store: _sourceModuleStore,
        );
        successfulNames.add(item.name);
        successfulPackages.add(item.package);
      } catch (error) {
        _logger.e(
          "Recommended module install failed for '${item.package}'",
          error: error,
        );
      }
    }
    if (successfulNames.isNotEmpty) {
      if (mounted) _sourcesController.reloadSources();
      try {
        await OnboardingPreferences.shared.markRecommendationsInstalled(
          successfulPackages,
        );
      } catch (error) {
        _logger.w('Could not update installed recommendations', error: error);
      }
      if (mounted) {
        await _waitForDismissal(
          title: '推荐模块安装完成',
          message: successfulNames.join('\n'),
        );
      }
    }
  }

  Future<bool?> _waitForChoice({
    required String title,
    required String message,
    required String acceptTitle,
    required String cancelTitle,
  }) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return null;
    final navigator = Navigator.of(context, rootNavigator: true);
    return GlassDialog.show<bool>(
      context: context,
      title: title,
      message: message,
      actions: [
        GlassDialogAction(
          label: cancelTitle,
          onPressed: () => navigator.pop(false),
        ),
        GlassDialogAction(
          label: acceptTitle,
          isPrimary: true,
          onPressed: () => navigator.pop(true),
        ),
      ],
    );
  }

  Future<bool> _waitForDismissal({
    required String title,
    required String message,
  }) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    final navigator = Navigator.of(context, rootNavigator: true);
    await GlassDialog.show<void>(
      context: context,
      title: title,
      message: message,
      actions: [
        GlassDialogAction(
          label: '好',
          isPrimary: true,
          onPressed: () => navigator.pop(),
        ),
      ],
    );
    return true;
  }

  Future<Map<String, InstalledPresetModuleInfo>>
  _installedPresetModules() async {
    final records = await _sourceModuleStore.listSources();
    return {
      for (final record in records)
        record.packageName: InstalledPresetModuleInfo(
          package: record.packageName,
          versionName: record.versionName,
          versionCode: record.versionCode,
        ),
    };
  }

  Future<void> _installPresetModule(PresetModuleItem item) async {
    final url = item.resolvedDownloadURL;
    if (url == null) throw PresetModuleError.invalidDownloadURL(item.download);
    await _sourceUpdateClient.downloadAndInstall(
      url,
      expectedPackageName: item.package,
      store: _sourceModuleStore,
    );
  }

  void _showPresetModules() {
    if (_sourcesController.isBusy ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    unawaited(
      PresetModulesSheet(
        installedModulesProvider: _installedPresetModules,
        installModule: _installPresetModule,
        onDidInstallModules: _sourcesController.reloadSources,
      ).show(context),
    );
  }

  void _handleSourcesControllerChanged() {
    if (mounted) {
      setState(() {});
    }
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

  void _openDownloadList() {
    _logger.v('Navigating from Favorites to Downloads');
    Navigator.of(context)
        .push(GlassPageRoute<void>(builder: (_) => _makeDownloadListPage()));
  }

  DownloadStreamResolver _makeDownloadStreamResolver({
    SourceParserSession? preferredSession,
  }) {
    final store = _sourceModuleStore;
    final preferredPackage = preferredSession?.package.manifest.packageName;
    return (packageName, playPageURL) async {
      final session =
          (preferredSession != null && preferredPackage == packageName)
          ? preferredSession
          : await store.makeSession(packageName);
      final outcome = await session.resolveVideo(playPageURL);
      switch (outcome) {
        case SourceVideoStreamOutcome(:final stream):
          final headers = Map<String, String>.from(stream.headers);
          if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
            headers['User-Agent'] =
                session.package.manifest.features.video?.userAgent ??
                session.package.manifest.userAgent ??
                BgmSourceParser.defaultUserAgent;
          }
          final hasCookieHeader = headers.keys.any(
            (k) => k.toLowerCase() == 'cookie',
          );
          final sessionStore = session.store;
          return DownloadStreamResolved(
            DownloadResolvedStream(
              url: stream.url,
              headers: headers,
              cookieProvider: hasCookieHeader
                  ? null
                  : (url) => sessionStore.cookieHeader(url: url),
            ),
          );
        case SourceVideoOpenInBrowser():
          return const DownloadStreamRequiresWebView();
        case SourceVideoRequiresCookieVerification():
          return const DownloadStreamRequiresCookieVerification();
      }
    };
  }

  DownloadListPage _makeDownloadListPage() {
    return DownloadListPage(
      manager: _downloadManager,
      onPlayVideo: (task, file) {
        if (!mounted) return;
        if (!file.existsSync()) {
          unawaited(
            GlassDialog.show<void>(
              context: context,
              title: '无法播放',
              message: '本地视频文件不存在。',
              actions: <GlassDialogAction>[
                GlassDialogAction(
                  label: '好',
                  isPrimary: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          );
          return;
        }
        final int? fileSizeBytes = switch (task.state) {
          DownloadTaskCompleted(:final fileSize) => fileSize,
          _ => null,
        };
        Navigator.of(context).push(
          GlassPageRoute<void>(
            builder: (_) => SourceOfflinePlayerPage(
              file: file,
              seriesTitle: task.seriesTitle,
              episodeTitle: task.episodeTitle,
              sourceInfo: task.sourceSubtitle,
              fileSizeBytes: fileSizeBytes,
            ),
          ),
        );
      },
    );
  }

  void _presentDownloadSelectionSheet({
    required BuildContext playbackContext,
    required SourcePlaybackDownloadContext downloadContext,
    required VoidCallback pausePlayback,
  }) {
    if (_isPresentingDownloadSheet || !playbackContext.mounted) return;
    _isPresentingDownloadSheet = true;

    final packageName = downloadContext.session.package.manifest.packageName;
    final sourceName = downloadContext.session.package.manifest.name;
    final lines = [
      for (final line in downloadContext.lines)
        DownloadCatalogLine(
          title: line.title,
          episodes: [
            for (final ep in line.episodes)
              DownloadCatalogEpisode(
                title: ep.title,
                playPageURL: ep.playPageURL,
              ),
          ],
        ),
    ];
    final activeEpisode = downloadContext.activeEpisode;
    final initialSelectedEpisode = activeEpisode != null
        ? (lineIndex: activeEpisode.section, episodeIndex: activeEpisode.item)
        : null;

    unawaited(
      showDownloadSelectionSheet(
        playbackContext,
        seriesTitle: downloadContext.item.title,
        lines: lines,
        initialLineIndex: downloadContext.currentLineIndex,
        initialSelectedEpisode: initialSelectedEpisode,
        manager: _downloadManager,
        existingStatusProvider: (playPageURL) =>
            _downloadManager.existingStatus(
              sourcePackageName: packageName,
              playPageURL: playPageURL,
            ),
        onConfirmDownload: (sheetContext, selectedLine, selectedEpisodes) {
          final resolver = _makeDownloadStreamResolver(
            preferredSession: downloadContext.session,
          );
          _downloadManager.enqueueBatch(
            seriesTitle: downloadContext.item.title,
            sourcePackageName: packageName,
            sourceName: sourceName,
            lineTitle: selectedLine.title,
            episodes: selectedEpisodes,
            preferredResolver: resolver,
          );
          Navigator.of(sheetContext).pop();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!playbackContext.mounted) return;
            pausePlayback();
            unawaited(
              Navigator.of(playbackContext).push(
                GlassPageRoute<void>(builder: (_) => _makeDownloadListPage()),
              ),
            );
          });
        },
      ).whenComplete(() {
        _isPresentingDownloadSheet = false;
      }),
    );
  }

  Future<bool> _openExternalURL(Uri url) async {
    _logger.v('Opening external URL: $url');
    var opened = false;
    try {
      opened =
          await _externalUrlChannel.invokeMethod<bool>(
            'openExternalUrl',
            <String, Object>{'url': url.toString()},
          ) ??
          false;
    } on MissingPluginException {
      opened = false;
    } on PlatformException {
      opened = false;
    }
    if (!opened) {
      _logger.e('Failed to open external URL: $url');
    }
    return opened;
  }

  void _openSearchResults(String keyword) {
    Navigator.of(context).push(
      GlassPageRoute<void>(
        builder: (_) => SearchResultsPage(
          keyword: keyword,
          onSelectSubject: _openSubjectDetailFromSearch,
        ),
      ),
    );
  }

  void _openSubjectDetailFromSearch(SearchSubject subject) {
    _logger.v('Navigating from Search to subject ${subject.id}');
    _pushSubjectDetail(
      subjectID: subject.id,
      preview: SubjectDetailPreview(
        title: subject.displayTitle,
        coverURL: subject.preferredCoverURL,
        airDate: subject.date,
        ratingScore: subject.rating?.score,
        ratingTotal: subject.rating?.total,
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
    final commentsKey = GlobalKey<CommentsSectionState>();
    final commentsView = CommentsSection(
      key: commentsKey,
      subjectID: subjectID,
      onOpenUserProfile: (url) {
        _logger.v('Opening commenter profile URL: $url');
        unawaited(_openExternalURL(url));
      },
    );
    var isPresentingFavoriteEditor = false;

    final route = GlassPageRoute<void>(
      builder: (routeContext) => SubjectDetailPage(
        subjectID: subjectID,
        preview: preview,
        client: _subjectDetailClient,
        controller: detailController,
        commentsView: commentsView,
        onCommentsViewportChanged: (scrollController) {
          commentsKey.currentState?.loadMoreIfNeeded(scrollController);
        },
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
          final presentContext =
              detailController.presentationContext ?? routeContext;
          unawaited(
            _presentFavoriteEditor(
              routeContext: presentContext,
              detailController: detailController,
              subjectID: subjectID,
              detail: detail,
              preview: preview,
            ).whenComplete(() => isPresentingFavoriteEditor = false),
          );
        },
        onWatchTapped: (detail) {
          final keyword = detail?.displayTitle ?? preview?.title ?? '';
          _logger.i(
            'Opening watch sheet for subject $subjectID (keyword=$keyword)',
          );
          final presentContext =
              detailController.presentationContext ?? routeContext;
          final navigator = Navigator.of(routeContext);
          void dismissSheetAndPush(Widget destination) {
            navigator.pop();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!routeContext.mounted) {
                return;
              }
              unawaited(
                Navigator.of(routeContext)
                    .push(GlassPageRoute<void>(builder: (_) => destination)),
              );
            });
          }

          unawaited(
            showSourceWatchSheet(
              presentContext,
              keyword: keyword,
              store: _sourceModuleStore,
              onSelectResult: (session, item) {
                final destination = SourcePlaybackPage.makeDestination(
                  session: session,
                  item: item,
                  onRequestDownload:
                      (playbackContext, downloadContext, pausePlayback) {
                        _presentDownloadSelectionSheet(
                          playbackContext: playbackContext,
                          downloadContext: downloadContext,
                          pausePlayback: pausePlayback,
                        );
                      },
                );
                dismissSheetAndPush(destination);
              },
              onOpenWebView: dismissSheetAndPush,
            ),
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
    _lifecycle.dispose();
    _downloadManager.dispose();
    _sourcesController.removeListener(_handleSourcesControllerChanged);
    _calendarController.dispose();
    _favoritesController.dispose();
    _sourcesController.dispose();
    _settingsScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCalendarTab = _selectedIndex == 0;
    final isFavoritesTab = _selectedIndex == 1;
    final isSourcesTab = _selectedIndex == 2;
    final isSettingsTab = _selectedIndex == 3;
    final backgroundColor = isSettingsTab
        ? CupertinoColors.systemGroupedBackground.resolveFrom(context)
        : CupertinoColors.systemBackground.resolveFrom(context);
    final labelColor = CupertinoColors.label.resolveFrom(context);
    return GlassScaffold(
      // Explicit so the scroll edge fade never falls back to the near-black
      // CupertinoTheme.scaffoldBackgroundColor. The dynamic color resolves
      // against the system brightness.
      backgroundColor: backgroundColor,
      // The favorites list scrolls below its fixed filters, clear of the title.
      topEdgeFade: isFavoritesTab ? false : null,
      appBar: GlassAppBar(
        title: Text(_titles[_selectedIndex]),
        toolbarHeight: _appBarToolbarHeight,
        surfaceStyle: isFavoritesTab
            ? GlassAppBarSurfaceStyle.transparent
            : GlassAppBarSurfaceStyle.automatic,
        scrollController: isCalendarTab
            ? _calendarController.scrollController
            : isSourcesTab
            ? _sourcesController.scrollController
            : isSettingsTab
            ? _settingsScrollController
            : null,
        leading: (isSourcesTab && _sourcesController.canReorder)
            ? GlassButton.custom(
                surfaceStyle: GlassSurfaceStyle.glass,
                useOwnLayer: true,
                quality: GlassQuality.premium,
                style: _sourcesController.isReordering
                    ? GlassButtonStyle.prominent
                    : GlassButtonStyle.filled,
                height: 40.0,
                shape: const LiquidRoundedSuperellipse(borderRadius: 20),
                stretch: 0.12,
                enabled: !_sourcesController.isBusy,
                onTap: _sourcesController.toggleReordering,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    _sourcesController.isReordering ? '完成' : '排序',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: _sourcesController.isReordering
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: _sourcesController.isReordering
                          ? null
                          : labelColor,
                    ),
                  ),
                ),
              )
            : null,
        actions: isCalendarTab
            ? <Widget>[
                GlassIconButton(
                  icon: const Icon(CupertinoIcons.search),
                  semanticLabel: '搜索番剧',
                  onPressed: _calendarController.toggleSearch,
                ),
              ]
            : isFavoritesTab
            ? <Widget>[
                GlassIconButton(
                  icon: const Icon(CupertinoIcons.arrow_down_circle),
                  semanticLabel: '缓存下载',
                  onPressed: _openDownloadList,
                ),
              ]
            : isSourcesTab
            ? <Widget>[
                GlassPullDownButton(
                  icon: const Icon(CupertinoIcons.add),
                  menuSemanticLabel: '添加搜索源',
                  items: <Widget>[
                    const GlassMenuLabel(title: '添加搜索源'),
                    GlassMenuItem(
                      title: '从本地文件导入 (.zip)',
                      icon: const Icon(CupertinoIcons.folder),
                      maxLines: 2,
                      height: 56,
                      onTap: _sourcesController.importFromLocalPicker,
                    ),
                    GlassMenuItem(
                      title: '从网络链接导入 (URL)',
                      icon: const Icon(CupertinoIcons.link),
                      maxLines: 2,
                      height: 56,
                      onTap: _sourcesController.promptRemoteURLImport,
                    ),
                    GlassMenuItem(
                      title: '安装推荐模块',
                      icon: const Icon(CupertinoIcons.arrow_down_to_line),
                      onTap: _showPresetModules,
                    ),
                  ],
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
