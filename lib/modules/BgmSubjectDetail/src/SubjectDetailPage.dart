// BgmSubjectDetail
// Detail page presenting a full-bleed cover with dominant-color gradient
// transition, centered title and metadata pills, liquid glass action buttons,
// tabs, character carousel, expandable summary, episodes, wiki, statistics, and
// comments host.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart'
    show ColorScheme, Material, MaterialType, Theme, ThemeData;

import 'BgmSubjectDetail.dart';
import 'SubjectCharacterDetailSheet.dart';
import 'SubjectCharacterModels.dart';
import 'SubjectCharacterSection.dart';
import 'SubjectColorTheme.dart';
import 'SubjectCoverImageLoader.dart';
import 'SubjectDetailClient.dart';
import 'SubjectDetailInfoViews.dart';
import 'SubjectEpisodeDetailSheet.dart';
import 'SubjectEpisodeModels.dart';
import 'SubjectEpisodeSection.dart';
import 'SubjectModels.dart';
import 'SubjectTabBar.dart';
import 'SubjectTagFlow.dart';

/// Optional initial preview data rendered while full details are fetched from
/// the API.
class SubjectDetailPreview {
  final String? title;
  final Uri? coverURL;
  final String? airDate;
  final double? ratingScore;
  final int? ratingTotal;

  const SubjectDetailPreview({
    this.title,
    this.coverURL,
    this.airDate,
    this.ratingScore,
    this.ratingTotal,
  });

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectDetailPreview &&
            other.title == title &&
            other.coverURL == coverURL &&
            other.airDate == airDate &&
            other.ratingScore == ratingScore &&
            other.ratingTotal == ratingTotal;
  }

  @override
  int get hashCode =>
      Object.hash(title, coverURL, airDate, ratingScore, ratingTotal);
}

/// Visual accent style for the favorite button when a subject is favorited.
enum SubjectFavoriteAccent {
  tint,
  pink,
  blue,
  green,
  orange,
  gray;

  Color resolveColor(BuildContext context) {
    return switch (this) {
      SubjectFavoriteAccent.tint => CupertinoTheme.of(context).primaryColor,
      SubjectFavoriteAccent.pink => CupertinoColors.systemPink.resolveFrom(
        context,
      ),
      SubjectFavoriteAccent.blue => CupertinoColors.systemBlue.resolveFrom(
        context,
      ),
      SubjectFavoriteAccent.green => CupertinoColors.systemGreen.resolveFrom(
        context,
      ),
      SubjectFavoriteAccent.orange => CupertinoColors.systemOrange.resolveFrom(
        context,
      ),
      SubjectFavoriteAccent.gray => CupertinoColors.systemGrey.resolveFrom(
        context,
      ),
    };
  }
}

/// Display state for the favorite action button on the subject detail screen.
class SubjectFavoriteButtonState {
  final String title;
  final bool isFavorited;
  final IconData? icon;
  final String? symbolName;
  final SubjectFavoriteAccent accent;

  const SubjectFavoriteButtonState({
    required this.title,
    required this.isFavorited,
    this.icon,
    this.symbolName,
    this.accent = SubjectFavoriteAccent.tint,
  });

  static const SubjectFavoriteButtonState notFavorited =
      SubjectFavoriteButtonState(
        title: '收藏番剧',
        isFavorited: false,
        icon: CupertinoIcons.heart,
        symbolName: 'heart',
        accent: SubjectFavoriteAccent.tint,
      );

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectFavoriteButtonState &&
            other.title == title &&
            other.isFavorited == isFavorited &&
            other.icon == icon &&
            other.symbolName == symbolName &&
            other.accent == accent;
  }

  @override
  int get hashCode => Object.hash(title, isFavorited, icon, symbolName, accent);
}

/// Allows a parent widget to update the favorite button state immediately and
/// obtain the themed context for presenting modal sheets that inherit the
/// detail page's dark-mode lock.
class SubjectDetailPageController extends ChangeNotifier {
  SubjectFavoriteButtonState? _pendingFavoriteState;
  BuildContext? _presentationContext;

  SubjectFavoriteButtonState? get favoriteState => _pendingFavoriteState;

  /// Themed inner [BuildContext] mounted inside [SubjectDetailPage] so modal
  /// sheets presented from host callbacks inherit the page's cover theme.
  BuildContext? get presentationContext =>
      (_presentationContext?.mounted ?? false) ? _presentationContext : null;

  void _attachPresentationContext(BuildContext? context) {
    _presentationContext = context;
  }

  void _detachPresentationContext(BuildContext? context) {
    if (identical(_presentationContext, context)) {
      _presentationContext = null;
    }
  }

  void updateFavoriteState(SubjectFavoriteButtonState state) {
    _pendingFavoriteState = state;
    notifyListeners();
  }
}

/// Entry page displaying full Bangumi subject details.
class SubjectDetailPage extends StatefulWidget {
  static const String externalUrlChannelName =
      'm20.bgm.downloader.v5/external_url';

  final int subjectID;
  final SubjectDetailPreview? preview;
  final SubjectDetailClient? client;
  final SubjectCoverImageLoader? imageLoader;
  final DateTime Function()? dateProvider;
  final SubjectFavoriteButtonState initialFavoriteState;
  final Future<SubjectFavoriteButtonState> Function()? favoriteStateProvider;
  final SubjectDetailPageController? controller;
  final Widget? commentsView;
  final ValueChanged<ScrollController>? onCommentsViewportChanged;
  final ValueChanged<SubjectDetail?>? onFavoriteTapped;
  final ValueChanged<SubjectDetail?>? onWatchTapped;
  final ValueChanged<SubjectDetail?>? onMoreTapped;
  final Future<bool> Function(Uri url)? onOpenExternalURL;

  const SubjectDetailPage({
    super.key,
    required this.subjectID,
    this.preview,
    this.client,
    this.imageLoader,
    this.dateProvider,
    this.initialFavoriteState = SubjectFavoriteButtonState.notFavorited,
    this.favoriteStateProvider,
    this.controller,
    this.commentsView,
    this.onCommentsViewportChanged,
    this.onFavoriteTapped,
    this.onWatchTapped,
    this.onMoreTapped,
    this.onOpenExternalURL,
  });

  @override
  State<SubjectDetailPage> createState() => _SubjectDetailPageState();
}

enum _DetailLoadState { idle, loading, loaded, failed }

class _SubjectDetailPageState extends State<SubjectDetailPage>
    with SingleTickerProviderStateMixin {
  static const double _horizontalInset = 16.0;
  static const int _collapsedSummaryLineLimit = 6;
  static const double _summaryFontSize = 15.0;
  static const double _summaryLineHeight = 1.35;
  static const double _actionButtonHeight = 46.0;
  static const double _appBarToolbarHeight = 60.0;
  static const int _episodesPageSize = 200;
  static final LiquidGlassSettings _lightFavoriteButtonSettings =
      LiquidGlassSettings.ios27Light.copyWith(rimShadeEnds: 0.45);
  static const Duration _coverRevealDuration = Duration(milliseconds: 240);
  static const Duration _themeTransitionDuration = Duration(milliseconds: 280);
  static const MethodChannel _externalUrlChannel = MethodChannel(
    SubjectDetailPage.externalUrlChannelName,
  );

  late SubjectDetailClient _client;
  late SubjectCoverImageLoader _imageLoader;
  late SubjectFavoriteButtonState _favoriteState;

  final ScrollController _scrollController = ScrollController();
  final GlobalKey _titleKey = GlobalKey();
  BuildContext? _themedContext;
  late final AnimationController _coverRevealController;
  late final CurvedAnimation _coverRevealAnimation;

  SubjectDetail? _subject;
  _DetailLoadState _loadState = _DetailLoadState.idle;
  String? _loadErrorMessage;

  List<SubjectCharacter> _characters = <SubjectCharacter>[];
  bool _isCharactersLoading = true;
  String? _charactersErrorMessage;

  List<SubjectEpisode> _episodes = <SubjectEpisode>[];
  int _episodesTotal = 0;
  int _episodesNextOffset = 0;
  bool _hasMoreEpisodes = false;
  bool _isLoadingMoreEpisodes = false;
  bool _isEpisodesLoading = true;
  String? _episodesErrorMessage;

  SubjectDetailTab _selectedTab = SubjectDetailTab.overview;
  String _normalizedSummary = '';
  bool _isSummaryExpanded = false;
  bool _showBarTitle = false;

  String? _currentTitle;
  Uri? _currentCoverURL;
  ui.Image? _coverImage;
  SubjectThemePalette? _themePalette;
  CancelToken? _loadCancelToken;
  CancelToken? _charactersCancelToken;
  CancelToken? _episodesCancelToken;
  CancelToken? _coverCancelToken;
  double? _lastDevicePixelRatio;
  Size _lastCoverTargetSize = const Size(390, 526.5);
  bool _isCommentsViewportCheckScheduled = false;

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? SubjectDetailClient();
    _imageLoader = widget.imageLoader ?? SubjectCoverImageLoader.shared;
    _favoriteState =
        widget.controller?.favoriteState ?? widget.initialFavoriteState;
    widget.controller?.addListener(_handleControllerChanged);
    _scrollController.addListener(_handleScroll);

    _coverRevealController = AnimationController(
      vsync: this,
      duration: _coverRevealDuration,
    );
    _coverRevealAnimation = CurvedAnimation(
      parent: _coverRevealController,
      curve: Curves.easeOut,
    );

    _applyInitialPreview();
    unawaited(_loadSubjectDetail());
    unawaited(_loadCharacters());
    unawaited(_loadEpisodes(reset: true));
    unawaited(_refreshFavoriteState());
    BgmSubjectDetail.logger.v(
      'SubjectDetailPage loaded for subject ${widget.subjectID}',
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (_lastDevicePixelRatio != dpr) {
      _lastDevicePixelRatio = dpr;
      final coverURL = _currentCoverURL;
      if (coverURL != null) {
        _loadCover(coverURL, forceReload: true);
      }
    }
  }

  @override
  void didUpdateWidget(SubjectDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.client != oldWidget.client) {
      _client = widget.client ?? SubjectDetailClient();
    }
    if (widget.imageLoader != oldWidget.imageLoader) {
      _imageLoader = widget.imageLoader ?? SubjectCoverImageLoader.shared;
    }
    if (!identical(widget.controller, oldWidget.controller)) {
      oldWidget.controller?._detachPresentationContext(_themedContext);
      oldWidget.controller?.removeListener(_handleControllerChanged);
      widget.controller?.addListener(_handleControllerChanged);
      if (_themedContext != null) {
        widget.controller?._attachPresentationContext(_themedContext);
      }
      final pending = widget.controller?.favoriteState;
      if (pending != null) {
        _favoriteState = pending;
      }
    }
    if (widget.subjectID != oldWidget.subjectID) {
      _subject = null;
      _characters = <SubjectCharacter>[];
      _episodes = <SubjectEpisode>[];
      _themePalette = null;
      _selectedTab = SubjectDetailTab.overview;
      _showBarTitle = false;
      _applyInitialPreview();
      unawaited(_loadSubjectDetail());
      unawaited(_loadCharacters());
      unawaited(_loadEpisodes(reset: true));
      unawaited(_refreshFavoriteState());
    }
  }

  @override
  void dispose() {
    widget.controller?._detachPresentationContext(_themedContext);
    widget.controller?.removeListener(_handleControllerChanged);
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _cancelToken(_loadCancelToken);
    _cancelToken(_charactersCancelToken);
    _cancelToken(_episodesCancelToken);
    _cancelToken(_coverCancelToken);
    _clearCoverImage();
    _coverRevealAnimation.dispose();
    _coverRevealController.dispose();
    super.dispose();
  }

  void _handleControllerChanged() {
    final next = widget.controller?.favoriteState;
    if (next == null || next == _favoriteState || !mounted) {
      return;
    }
    setState(() => _favoriteState = next);
  }

  void _handleScroll() {
    _updateNavigationTitleForScrollOffset();
    _notifyCommentsViewportChanged();
  }

  void _applyInitialPreview() {
    final preview = widget.preview;
    if (preview == null) {
      _currentTitle = null;
      _currentCoverURL = null;
      _themePalette = null;
      _clearCoverImage();
      return;
    }
    final trimmedTitle = preview.title?.trim();
    _currentTitle = (trimmedTitle != null && trimmedTitle.isNotEmpty)
        ? trimmedTitle
        : null;
    if (preview.coverURL != null) {
      _loadCover(preview.coverURL!, forceReload: false);
    } else {
      _currentCoverURL = null;
      _themePalette = null;
      _clearCoverImage();
    }
  }

  Future<void> _loadSubjectDetail() async {
    _cancelToken(_loadCancelToken);
    final token = CancelToken();
    _loadCancelToken = token;

    if (mounted) {
      setState(() {
        _loadState = _DetailLoadState.loading;
        _loadErrorMessage = null;
      });
    }

    try {
      final fetched = await _client.fetchSubject(
        widget.subjectID,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) {
        return;
      }
      _loadCancelToken = null;
      final normalized = fetched.summary
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .trim();

      setState(() {
        _subject = fetched;
        _loadState = _DetailLoadState.loaded;
        _loadErrorMessage = null;
        _currentTitle = fetched.displayTitle;
        _normalizedSummary = normalized;
        _isSummaryExpanded = false;
      });

      final coverURL = fetched.preferredCoverURL;
      if (coverURL != null) {
        _loadCover(coverURL, forceReload: false);
      } else if (_currentCoverURL == null) {
        _themePalette = null;
        _clearCoverImage();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _updateNavigationTitleForScrollOffset();
        }
      });
    } catch (error, stackTrace) {
      if (!mounted ||
          token.isCancelled ||
          (error is DioException && error.type == DioExceptionType.cancel)) {
        return;
      }
      _loadCancelToken = null;
      BgmSubjectDetail.logger.e(
        'Failed to load subject ${widget.subjectID} detail',
        error: error,
        stackTrace: stackTrace,
      );
      final rawMessage = error is SubjectDetailClientError
          ? error.message
          : error.toString().trim();
      setState(() {
        _loadState = _DetailLoadState.failed;
        _loadErrorMessage = rawMessage.isEmpty ? '加载失败，请稍后重试' : rawMessage;
      });
    }
  }

  Future<void> _loadCharacters() async {
    _cancelToken(_charactersCancelToken);
    final token = CancelToken();
    _charactersCancelToken = token;

    if (mounted) {
      setState(() {
        _isCharactersLoading = true;
        _charactersErrorMessage = null;
      });
    }

    try {
      final fetched = await _client.fetchCharacters(
        widget.subjectID,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) {
        return;
      }
      _charactersCancelToken = null;
      setState(() {
        _characters = fetched;
        _isCharactersLoading = false;
        _charactersErrorMessage = null;
      });
    } catch (error, stackTrace) {
      if (!mounted ||
          token.isCancelled ||
          (error is DioException && error.type == DioExceptionType.cancel)) {
        return;
      }
      _charactersCancelToken = null;
      BgmSubjectDetail.logger.e(
        'Failed to load characters for subject ${widget.subjectID}',
        error: error,
        stackTrace: stackTrace,
      );
      final rawMessage = error is SubjectDetailClientError
          ? error.message
          : error.toString().trim();
      setState(() {
        _isCharactersLoading = false;
        _charactersErrorMessage = rawMessage.isEmpty
            ? '角色信息加载失败，请稍后重试'
            : rawMessage;
      });
    }
  }

  Future<void> _loadEpisodes({required bool reset}) async {
    if (reset) {
      _cancelToken(_episodesCancelToken);
      _episodesCancelToken = null;
      if (mounted) {
        setState(() {
          _episodes = <SubjectEpisode>[];
          _episodesTotal = 0;
          _episodesNextOffset = 0;
          _hasMoreEpisodes = false;
          _isLoadingMoreEpisodes = false;
          _isEpisodesLoading = true;
          _episodesErrorMessage = null;
        });
      }
    } else {
      if (_isLoadingMoreEpisodes ||
          !_hasMoreEpisodes ||
          _episodesCancelToken != null) {
        return;
      }
      setState(() => _isLoadingMoreEpisodes = true);
    }

    final token = CancelToken();
    _episodesCancelToken = token;
    final offset = _episodesNextOffset;

    try {
      final page = await _client.fetchEpisodes(
        widget.subjectID,
        limit: _episodesPageSize,
        offset: offset,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) {
        return;
      }
      _episodesCancelToken = null;

      final merged = List<SubjectEpisode>.of(_episodes);
      final existingIDs = merged.map((episode) => episode.id).toSet();
      for (final episode in page.data) {
        if (existingIDs.add(episode.id)) {
          merged.add(episode);
        }
      }
      final nextOffset = offset + page.data.length;
      final total = page.total > merged.length ? page.total : merged.length;

      setState(() {
        _episodes = merged;
        _episodesTotal = total;
        _episodesNextOffset = nextOffset;
        _hasMoreEpisodes = page.data.isNotEmpty && nextOffset < page.total;
        _isLoadingMoreEpisodes = false;
        _isEpisodesLoading = false;
        _episodesErrorMessage = null;
      });
    } catch (error, stackTrace) {
      if (!mounted ||
          token.isCancelled ||
          (error is DioException && error.type == DioExceptionType.cancel)) {
        return;
      }
      _episodesCancelToken = null;
      BgmSubjectDetail.logger.e(
        'Failed to load episodes for subject ${widget.subjectID} (reset=$reset)',
        error: error,
        stackTrace: stackTrace,
      );
      final rawMessage = error is SubjectDetailClientError
          ? error.message
          : error.toString().trim();
      setState(() {
        _isLoadingMoreEpisodes = false;
        if (reset) {
          _isEpisodesLoading = false;
          _episodesErrorMessage = rawMessage.isEmpty
              ? '剧集信息加载失败，请稍后重试'
              : rawMessage;
        }
      });
    }
  }

  Future<void> _refreshFavoriteState() async {
    final provider = widget.favoriteStateProvider;
    if (provider == null) {
      return;
    }
    final state = await provider();
    if (!mounted) {
      return;
    }
    setState(() => _favoriteState = state);
  }

  void _loadCover(Uri url, {required bool forceReload}) {
    if (!forceReload && _currentCoverURL == url && _coverImage != null) {
      return;
    }
    _cancelToken(_coverCancelToken);
    _coverCancelToken = null;
    if (_currentCoverURL != url) {
      _themePalette = SubjectCoverColorAnalyzer.cachedPalette(url);
    }
    _currentCoverURL = url;

    final dpr = _lastDevicePixelRatio ?? 2.0;
    final targetSize = _lastCoverTargetSize;
    final cached = _imageLoader.cachedImage(
      url,
      targetSize: targetSize,
      devicePixelRatio: dpr,
    );
    if (cached != null) {
      _applyCoverImage(cached, url, animate: false);
      if (mounted) {
        setState(() {});
      }
      return;
    }

    final hadImage = _coverImage != null;
    if (!hadImage) {
      _coverRevealController.value = 0.0;
    }
    final token = CancelToken();
    _coverCancelToken = token;
    unawaited(_fetchCover(url, targetSize, dpr, token, animate: !hadImage));
  }

  Future<void> _fetchCover(
    Uri url,
    Size targetSize,
    double dpr,
    CancelToken token, {
    required bool animate,
  }) async {
    final image = await _imageLoader.loadImage(
      url,
      targetSize: targetSize,
      devicePixelRatio: dpr,
      cancelToken: token,
    );
    if (!mounted ||
        token.isCancelled ||
        _currentCoverURL != url ||
        !identical(_coverCancelToken, token)) {
      image?.dispose();
      return;
    }
    _coverCancelToken = null;
    if (image == null) {
      return;
    }

    setState(() {
      _applyCoverImage(image, url, animate: animate);
    });
  }

  void _applyCoverImage(
    ui.Image image,
    Uri sourceURL, {
    required bool animate,
  }) {
    _clearCoverImage();
    _coverImage = image;
    if (animate) {
      _coverRevealController.forward(from: 0.0);
    } else {
      _coverRevealController.value = 1.0;
    }

    final cachedPalette = SubjectCoverColorAnalyzer.cachedPalette(sourceURL);
    if (cachedPalette != null) {
      _themePalette = cachedPalette;
      return;
    }

    unawaited(_extractThemePalette(image, sourceURL));
  }

  Future<void> _extractThemePalette(ui.Image image, Uri sourceURL) async {
    final palette = await SubjectCoverColorAnalyzer.analyzeImage(
      image,
      cacheKey: sourceURL,
    );
    if (!mounted || palette == null || _currentCoverURL != sourceURL) {
      return;
    }
    setState(() => _themePalette = palette);
  }

  void _clearCoverImage() {
    final image = _coverImage;
    _coverImage = null;
    image?.dispose();
  }

  void _cancelToken(CancelToken? token) {
    if (token != null && !token.isCancelled) {
      token.cancel('SubjectDetailPage cancelled request');
    }
  }

  void _updateNavigationTitleForScrollOffset() {
    final title = _currentTitle;
    if (title == null || title.isEmpty) {
      if (_showBarTitle && mounted) {
        setState(() => _showBarTitle = false);
      }
      return;
    }
    final titleContext = _titleKey.currentContext;
    if (titleContext == null) {
      return;
    }
    final renderBox = titleContext.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) {
      return;
    }
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomY =
        renderBox.localToGlobal(Offset.zero).dy + renderBox.size.height;
    final nextShow = bottomY <= topInset + _appBarToolbarHeight + 2;
    if (nextShow != _showBarTitle && mounted) {
      setState(() => _showBarTitle = nextShow);
    }
  }

  void _notifyCommentsViewportChanged() {
    if (_isCommentsViewportCheckScheduled ||
        _selectedTab != SubjectDetailTab.comments ||
        widget.commentsView == null ||
        widget.onCommentsViewportChanged == null) {
      return;
    }
    _isCommentsViewportCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isCommentsViewportCheckScheduled = false;
      if (!mounted ||
          _selectedTab != SubjectDetailTab.comments ||
          widget.commentsView == null) {
        return;
      }
      widget.onCommentsViewportChanged?.call(_scrollController);
    });
  }

  Future<void> _openSubjectPageInBrowser() async {
    final url = Uri.parse('https://bgm.tv/subject/${widget.subjectID}');
    BgmSubjectDetail.logger.v('Opening Bangumi subject page: $url');

    bool opened = false;
    final customHandler = widget.onOpenExternalURL;
    if (customHandler != null) {
      opened = await customHandler(url);
    } else {
      try {
        opened =
            await _externalUrlChannel.invokeMethod<bool>(
              'openExternalUrl',
              <String, String>{'url': url.toString()},
            ) ??
            false;
      } on MissingPluginException {
        opened = false;
      } on PlatformException {
        opened = false;
      }
    }

    final dialogContext = _themedContext ?? context;
    if (!opened && dialogContext.mounted) {
      BgmSubjectDetail.logger.e('Failed to open Bangumi subject page: $url');
      await GlassDialog.show<void>(
        context: dialogContext,
        title: '无法打开链接',
        message: url.toString(),
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '好',
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      );
    }
  }

  void _handleRetry() {
    unawaited(_loadSubjectDetail());
    if (_characters.isEmpty && _charactersCancelToken == null) {
      unawaited(_loadCharacters());
    }
    if (_episodes.isEmpty && _episodesCancelToken == null) {
      unawaited(_loadEpisodes(reset: true));
    }
  }

  static double _heroArtworkRevealHeight(double width) {
    return (width * 0.56).clamp(170.0, 270.0);
  }

  @override
  Widget build(BuildContext context) {
    final ambientBrightness = GlassTheme.brightnessOf(context);
    final palette = _themePalette;
    final locksToDark = palette?.locksToDarkMode ?? false;
    final effectiveBrightness = locksToDark
        ? Brightness.dark
        : ambientBrightness;
    final isDark = effectiveBrightness == Brightness.dark;

    final targetBackgroundColor =
        palette?.backgroundColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.systemBackground.darkColor
            : CupertinoColors.systemBackground.color);
    final accentColor =
        palette?.accentColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.systemBlue.darkColor
            : CupertinoColors.systemBlue.color);
    final primaryTextColor =
        palette?.primaryTextColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.label.darkColor
            : CupertinoColors.label.color);
    final secondaryTextColor =
        palette?.secondaryTextColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.secondaryLabel.darkColor
            : CupertinoColors.secondaryLabel.color);
    final tertiaryTextColor =
        palette?.tertiaryTextColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.tertiaryLabel.darkColor
            : CupertinoColors.tertiaryLabel.color);
    final watchButtonBg =
        palette?.watchButtonBackgroundColor(isDark: isDark) ?? accentColor;
    final pillBackgroundColor =
        palette?.metadataPillBackgroundColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.secondarySystemFill.darkColor
            : CupertinoColors.secondarySystemFill.color);
    final pillBorderColor =
        palette?.metadataPillBorderColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.separator.darkColor
            : CupertinoColors.separator.color);
    final ratingStarColor =
        palette?.ratingStarColor(isDark: isDark) ??
        (isDark
            ? CupertinoColors.systemYellow.darkColor
            : CupertinoColors.systemYellow.color);

    final baseGlassTheme = GlassThemeData.of(context);
    final effectiveGlassTheme = baseGlassTheme.copyWith(
      brightness: locksToDark ? Brightness.dark : baseGlassTheme.brightness,
    );
    final effectiveMaterialTheme =
        (isDark ? ThemeData.dark() : ThemeData.light()).copyWith(
          colorScheme: isDark
              ? ColorScheme.dark(primary: accentColor)
              : ColorScheme.light(primary: accentColor),
        );
    final effectiveCupertinoTheme = CupertinoTheme.of(context)
        .copyWith(brightness: effectiveBrightness, primaryColor: accentColor);

    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final effectiveWidth = viewportWidth > 0 ? viewportWidth : 390.0;
    _lastCoverTargetSize = Size(effectiveWidth, effectiveWidth * 1.35);

    return GlassTheme(
      data: effectiveGlassTheme,
      child: Theme(
        data: effectiveMaterialTheme,
        child: CupertinoTheme(
          data: effectiveCupertinoTheme,
          child: Builder(
            builder: (themedContext) {
              _themedContext = themedContext;
              widget.controller?._attachPresentationContext(themedContext);

              return TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: targetBackgroundColor),
                duration: _themeTransitionDuration,
                curve: Curves.easeOut,
                builder: (context, animatedColor, _) {
                  final bgColor = animatedColor ?? targetBackgroundColor;
                  final showsPreviewShell =
                      widget.preview != null || _subject != null;

                  Widget body;
                  if (!showsPreviewShell &&
                      _loadState == _DetailLoadState.loading) {
                    body = Center(
                      child: CupertinoActivityIndicator(
                        radius: 12,
                        color: secondaryTextColor,
                      ),
                    );
                  } else if (!showsPreviewShell &&
                      _loadState == _DetailLoadState.failed) {
                    body = _buildErrorState(
                      message: _loadErrorMessage ?? '加载失败，请稍后重试',
                      secondaryTextColor: secondaryTextColor,
                      padding: EdgeInsets.fromLTRB(
                        24,
                        topInset + _appBarToolbarHeight + 12,
                        24,
                        bottomInset + 24,
                      ),
                    );
                  } else {
                    body = _buildScrollContent(
                      themedContext: themedContext,
                      backgroundColor: bgColor,
                      accentColor: accentColor,
                      primaryTextColor: primaryTextColor,
                      secondaryTextColor: secondaryTextColor,
                      tertiaryTextColor: tertiaryTextColor,
                      watchButtonBackgroundColor: watchButtonBg,
                      pillBackgroundColor: pillBackgroundColor,
                      pillBorderColor: pillBorderColor,
                      ratingStarColor: ratingStarColor,
                      isDark: isDark,
                      topInset: topInset,
                      bottomInset: bottomInset,
                    );
                  }

                  return GlassScaffold(
                    backgroundColor: bgColor,
                    topEdgeFade: false,
                    statusBarStyle: locksToDark
                        ? GlassStatusBarStyle.light
                        : GlassStatusBarStyle.auto,
                    appBar: GlassAppBar(
                      toolbarHeight: _appBarToolbarHeight,
                      surfaceStyle: GlassAppBarSurfaceStyle.fullBlur,
                      automaticSurfaceVisibility: true,
                      scrollController: _scrollController,
                      leading: GlassIconButton(
                        icon: const Icon(CupertinoIcons.back),
                        iconColor: locksToDark ? CupertinoColors.white : null,
                        semanticLabel: '返回',
                        onPressed: () => Navigator.of(themedContext).maybePop(),
                      ),
                      title: (_showBarTitle && _currentTitle != null)
                          ? Text(
                              _currentTitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: primaryTextColor),
                            )
                          : null,
                      actions: <Widget>[
                        GlassPullDownButton(
                          icon: Icon(
                            CupertinoIcons.ellipsis,
                            color: locksToDark ? CupertinoColors.white : null,
                          ),
                          semanticLabel: '更多',
                          menuSemanticLabel: '更多操作',
                          items: <Widget>[
                            GlassMenuItem(
                              title: '在 Bangumi 查看',
                              icon: const Icon(CupertinoIcons.compass),
                              titleStyle: TextStyle(
                                color: CupertinoColors.label
                                    .resolveFrom(themedContext)
                                    .withValues(alpha: 0.9),
                                fontSize: 17,
                                fontWeight: FontWeight.w400,
                                decoration: TextDecoration.none,
                              ),
                              onTap: () =>
                                  unawaited(_openSubjectPageInBrowser()),
                            ),
                          ],
                        ),
                      ],
                    ),
                    body: Material(
                      type: MaterialType.transparency,
                      child: body,
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildScrollContent({
    required BuildContext themedContext,
    required Color backgroundColor,
    required Color accentColor,
    required Color primaryTextColor,
    required Color secondaryTextColor,
    required Color tertiaryTextColor,
    required Color watchButtonBackgroundColor,
    required Color pillBackgroundColor,
    required Color pillBorderColor,
    required Color ratingStarColor,
    required bool isDark,
    required double topInset,
    required double bottomInset,
  }) {
    final detail = _subject;
    final preview = widget.preview;
    final airDate = detail?.date ?? preview?.airDate;
    final ratingScore = detail?.rating.score ?? preview?.ratingScore;
    final ratingTotal = detail?.rating.total ?? preview?.ratingTotal;
    final isLoadingPlaceholder = detail == null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth > 0 ? constraints.maxWidth : 390.0;
        final artworkRevealHeight = _heroArtworkRevealHeight(width);
        final topBarBottom = topInset + _appBarToolbarHeight;

        final headerStack = Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _scrollController,
                builder: (context, child) {
                  final offset =
                      (_scrollController.hasClients &&
                          _scrollController.positions.length == 1)
                      ? _scrollController.offset
                      : 0.0;
                  final stretchTop = offset < 0 ? offset : 0.0;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Positioned(
                        top: stretchTop,
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: child!,
                      ),
                    ],
                  );
                },
                child: _HeroBackdrop(
                  image: _coverImage,
                  animation: _coverRevealAnimation,
                  backgroundColor: backgroundColor,
                  placeholderIconColor: tertiaryTextColor,
                  placeholderTop: topBarBottom,
                  placeholderHeight: artworkRevealHeight,
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                _horizontalInset,
                topBarBottom + artworkRevealHeight,
                _horizontalInset,
                16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildHeroHeader(
                    title: _currentTitle ?? '',
                    airDate: airDate,
                    ratingScore: ratingScore,
                    ratingTotal: ratingTotal,
                    isLoadingPlaceholder: isLoadingPlaceholder,
                    primaryTextColor: primaryTextColor,
                    secondaryTextColor: secondaryTextColor,
                    pillBackgroundColor: pillBackgroundColor,
                    pillBorderColor: pillBorderColor,
                    ratingStarColor: ratingStarColor,
                    isDark: isDark,
                  ),
                  const SizedBox(height: 16),
                  _buildActionRow(
                    themedContext: themedContext,
                    accentColor: accentColor,
                    primaryTextColor: primaryTextColor,
                    watchButtonBackgroundColor: watchButtonBackgroundColor,
                    isDark: isDark,
                  ),
                ],
              ),
            ),
          ],
        );

        final tabTopPadding = _selectedTab == SubjectDetailTab.comments
            ? 6.0
            : 18.0;

        return CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: <Widget>[
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  headerStack,
                  SubjectTabBar(
                    selectedTab: _selectedTab,
                    activeColor: accentColor,
                    inactiveColor: secondaryTextColor,
                    onSelectTab: (tab) {
                      setState(() => _selectedTab = tab);
                      _notifyCommentsViewportChanged();
                    },
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  _horizontalInset,
                  tabTopPadding,
                  _horizontalInset,
                  bottomInset + 24,
                ),
                child: _buildActiveTabBody(
                  themedContext: themedContext,
                  accentColor: accentColor,
                  primaryTextColor: primaryTextColor,
                  secondaryTextColor: secondaryTextColor,
                  tertiaryTextColor: tertiaryTextColor,
                  placeholderBackgroundColor: pillBackgroundColor,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeroHeader({
    required String title,
    required String? airDate,
    required double? ratingScore,
    required int? ratingTotal,
    required bool isLoadingPlaceholder,
    required Color primaryTextColor,
    required Color secondaryTextColor,
    required Color pillBackgroundColor,
    required Color pillBorderColor,
    required Color ratingStarColor,
    required bool isDark,
  }) {
    final trimmedDate = airDate?.trim() ?? '';
    final hasScore = ratingScore != null && ratingScore > 0;
    final pills = <_MetadataPillData>[
      if (trimmedDate.isNotEmpty)
        _MetadataPillData(text: trimmedDate, isMuted: false)
      else
        _MetadataPillData(
          text: isLoadingPlaceholder ? '--' : '未知',
          isMuted: true,
        ),
      if (hasScore)
        _MetadataPillData(
          text: ratingScore.toStringAsFixed(1),
          icon: CupertinoIcons.star_fill,
          isMuted: false,
          usesStarTint: true,
        )
      else if (isLoadingPlaceholder)
        const _MetadataPillData(
          text: '--',
          icon: CupertinoIcons.star_fill,
          isMuted: true,
        )
      else
        const _MetadataPillData(text: '暂无评分', isMuted: true),
      if (ratingTotal != null && ratingTotal > 0)
        _MetadataPillData(text: '$ratingTotal 人评分', isMuted: false)
      else if (isLoadingPlaceholder)
        const _MetadataPillData(text: '-- 人评分', isMuted: true)
      else if (hasScore)
        const _MetadataPillData(text: '0 人评分', isMuted: true),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          title,
          key: _titleKey,
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: primaryTextColor,
            shadows: (isDark && _coverImage != null)
                ? const <Shadow>[
                    Shadow(
                      color: Color(0x59000000),
                      offset: Offset(0, 1),
                      blurRadius: 8,
                    ),
                  ]
                : null,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final pill in pills)
              _MetadataPill(
                data: pill,
                primaryTextColor: primaryTextColor,
                secondaryTextColor: secondaryTextColor,
                backgroundColor: pillBackgroundColor,
                borderColor: pillBorderColor,
                starColor: ratingStarColor,
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionRow({
    required BuildContext themedContext,
    required Color accentColor,
    required Color primaryTextColor,
    required Color watchButtonBackgroundColor,
    required bool isDark,
  }) {
    final favForeground = _favoriteState.isFavorited
        ? (_favoriteState.accent == SubjectFavoriteAccent.tint
              ? accentColor
              : _favoriteState.accent.resolveColor(themedContext))
        : primaryTextColor;
    final favIcon =
        _favoriteState.icon ??
        (_favoriteState.isFavorited
            ? CupertinoIcons.heart_fill
            : CupertinoIcons.heart);
    const capsuleShape = LiquidRoundedSuperellipse(borderRadius: 1000);

    return Row(
      children: <Widget>[
        Expanded(
          flex: 135,
          child: GlassButton.custom(
            surfaceStyle: GlassSurfaceStyle.glass,
            style: GlassButtonStyle.prominent,
            tintColor: watchButtonBackgroundColor,
            useOwnLayer: true,
            height: _actionButtonHeight,
            width: double.infinity,
            shape: capsuleShape,
            stretch: 0.22,
            label: '开始观看',
            onTap: () => widget.onWatchTapped?.call(_subject),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(
                    CupertinoIcons.play_fill,
                    size: 13,
                    color: CupertinoColors.white,
                  ),
                  SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      '开始观看',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 100,
          child: Semantics(
            value: _favoriteState.isFavorited ? _favoriteState.title : '未收藏',
            child: GlassButton.custom(
              surfaceStyle: GlassSurfaceStyle.glass,
              style: isDark ? GlassButtonStyle.clear : GlassButtonStyle.filled,
              settings: isDark ? null : _lightFavoriteButtonSettings,
              useOwnLayer: true,
              height: _actionButtonHeight,
              width: double.infinity,
              shape: capsuleShape,
              stretch: 0.22,
              label: _favoriteState.title,
              onTap: () => widget.onFavoriteTapped?.call(_subject),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(favIcon, size: 14, color: favForeground),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        _favoriteState.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: _favoriteState.isFavorited
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: favForeground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActiveTabBody({
    required BuildContext themedContext,
    required Color accentColor,
    required Color primaryTextColor,
    required Color secondaryTextColor,
    required Color tertiaryTextColor,
    required Color placeholderBackgroundColor,
  }) {
    if (_selectedTab == SubjectDetailTab.comments) {
      if (widget.commentsView != null) {
        return widget.commentsView!;
      }
      return SizedBox(
        height: 220,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                _selectedTab.placeholderIcon,
                size: 28,
                color: tertiaryTextColor,
              ),
              const SizedBox(height: 10),
              Text(
                _selectedTab.placeholderMessage,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: secondaryTextColor),
              ),
            ],
          ),
        ),
      );
    }

    final detail = _subject;
    if (detail == null) {
      if (_loadState == _DetailLoadState.failed) {
        return SizedBox(
          height: 180,
          child: _buildErrorState(
            message: _loadErrorMessage ?? '加载失败，请稍后重试',
            secondaryTextColor: secondaryTextColor,
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
        );
      }
      return SizedBox(
        height: 180,
        child: Center(
          child: CupertinoActivityIndicator(
            radius: 12,
            color: secondaryTextColor,
          ),
        ),
      );
    }

    return switch (_selectedTab) {
      SubjectDetailTab.overview => _buildOverviewTab(
        themedContext: themedContext,
        accentColor: accentColor,
        primaryTextColor: primaryTextColor,
        secondaryTextColor: secondaryTextColor,
        tertiaryTextColor: tertiaryTextColor,
        placeholderBackgroundColor: placeholderBackgroundColor,
      ),
      SubjectDetailTab.wiki => SubjectWikiInfo(
        infobox: detail.infobox ?? const <SubjectInfoboxEntry>[],
      ),
      SubjectDetailTab.statistics => _buildStatisticsTab(
        detail,
        secondaryTextColor: secondaryTextColor,
      ),
      SubjectDetailTab.comments => const SizedBox.shrink(),
    };
  }

  Widget _buildOverviewTab({
    required BuildContext themedContext,
    required Color accentColor,
    required Color primaryTextColor,
    required Color secondaryTextColor,
    required Color tertiaryTextColor,
    required Color placeholderBackgroundColor,
  }) {
    final characterState = _isCharactersLoading
        ? const SubjectCharacterSectionState.loading()
        : (_charactersErrorMessage != null && _characters.isEmpty)
        ? SubjectCharacterSectionState.failed(_charactersErrorMessage!)
        : SubjectCharacterSectionState.loaded(_characters);

    final episodeState = _isEpisodesLoading
        ? const SubjectEpisodeSectionState.loading()
        : (_episodesErrorMessage != null && _episodes.isEmpty)
        ? SubjectEpisodeSectionState.failed(_episodesErrorMessage!)
        : SubjectEpisodeSectionState.loaded(
            episodes: _episodes,
            total: _episodesTotal,
            hasMore: _hasMoreEpisodes,
            isLoadingMore: _isLoadingMoreEpisodes,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SubjectCharacterSection(
          state: characterState,
          imageLoader: _imageLoader,
          primaryTextColor: primaryTextColor,
          secondaryTextColor: secondaryTextColor,
          tertiaryTextColor: tertiaryTextColor,
          placeholderBackgroundColor: placeholderBackgroundColor,
          accentColor: accentColor,
          onSelectCharacter: (character) {
            unawaited(
              showSubjectCharacterDetailSheet(
                themedContext,
                character: character,
                imageLoader: _imageLoader,
              ),
            );
          },
          onRetryTapped: () => unawaited(_loadCharacters()),
        ),
        const SizedBox(height: 24),
        _buildSummarySection(
          primaryTextColor: primaryTextColor,
          secondaryTextColor: secondaryTextColor,
          accentColor: accentColor,
        ),
        const SizedBox(height: 24),
        SubjectEpisodeSection(
          state: episodeState,
          dateProvider: widget.dateProvider,
          onSelectEpisode: (episode) {
            unawaited(
              showSubjectEpisodeDetailSheet(themedContext, episode: episode),
            );
          },
          onRetryTapped: () => unawaited(_loadEpisodes(reset: true)),
          onLoadMoreTapped: () => unawaited(_loadEpisodes(reset: false)),
        ),
      ],
    );
  }

  Widget _buildSummarySection({
    required Color primaryTextColor,
    required Color secondaryTextColor,
    required Color accentColor,
  }) {
    if (_normalizedSummary.isEmpty) {
      return SubjectDetailSection(
        title: '简介',
        children: <Widget>[
          Text(
            '暂无简介',
            style: TextStyle(
              fontSize: _summaryFontSize,
              height: _summaryLineHeight,
              color: secondaryTextColor,
            ),
          ),
        ],
      );
    }

    final textStyle = TextStyle(
      fontSize: _summaryFontSize,
      height: _summaryLineHeight,
      color: primaryTextColor,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '简介',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w500,
            color: primaryTextColor,
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final painter = TextPainter(
              text: TextSpan(text: _normalizedSummary, style: textStyle),
              maxLines: _collapsedSummaryLineLimit,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: constraints.maxWidth);
            final needsToggle = painter.didExceedMaxLines;
            painter.dispose();

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeInOut,
                  alignment: Alignment.topCenter,
                  child: Text(
                    _normalizedSummary,
                    maxLines: (needsToggle && !_isSummaryExpanded)
                        ? _collapsedSummaryLineLimit
                        : null,
                    overflow: (needsToggle && !_isSummaryExpanded)
                        ? TextOverflow.ellipsis
                        : TextOverflow.visible,
                    style: textStyle,
                  ),
                ),
                if (needsToggle)
                  Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(
                        () => _isSummaryExpanded = !_isSummaryExpanded,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(
                          top: 6,
                          left: 8,
                          bottom: 4,
                        ),
                        child: Text(
                          _isSummaryExpanded ? '收起' : '加载更多',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: accentColor,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildStatisticsTab(
    SubjectDetail detail, {
    required Color secondaryTextColor,
  }) {
    final validTags = detail.tags
        .where((tag) => tag.name.trim().isNotEmpty)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SubjectRatingDistribution(rating: detail.rating),
        const SizedBox(height: 24),
        SubjectCollectionStats(collection: detail.collection),
        const SizedBox(height: 24),
        SubjectDetailSection(
          title: '标签',
          children: <Widget>[
            if (validTags.isNotEmpty)
              SubjectTagFlow(tags: validTags)
            else
              Text(
                '暂无标签',
                style: TextStyle(fontSize: 14.5, color: secondaryTextColor),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildErrorState({
    required String message,
    required Color secondaryTextColor,
    required EdgeInsets padding,
  }) {
    return Padding(
      padding: padding,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: secondaryTextColor),
            ),
            const SizedBox(height: 12),
            GlassButton.custom(
              onTap: _handleRetry,
              size: GlassButtonSize.medium,
              style: GlassButtonStyle.prominent,
              useOwnLayer: true,
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroBackdrop extends StatelessWidget {
  final ui.Image? image;
  final Animation<double> animation;
  final Color backgroundColor;
  final Color placeholderIconColor;
  final double placeholderTop;
  final double placeholderHeight;

  const _HeroBackdrop({
    required this.image,
    required this.animation,
    required this.backgroundColor,
    required this.placeholderIconColor,
    required this.placeholderTop,
    required this.placeholderHeight,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned(
            top: placeholderTop,
            left: 0,
            right: 0,
            height: placeholderHeight,
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, child) {
                if (image != null && animation.value >= 1.0) {
                  return const SizedBox.shrink();
                }
                return Opacity(
                  opacity: image == null ? 1.0 : 1.0 - animation.value,
                  child: child,
                );
              },
              child: Center(
                child: Icon(
                  CupertinoIcons.photo,
                  size: 36,
                  color: placeholderIconColor,
                ),
              ),
            ),
          ),
          if (image != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              bottom: 2,
              child: FadeTransition(
                opacity: animation,
                child: _HeroBackdropImage(image: image!),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const <double>[0.0, 0.38, 0.56, 0.72, 0.86, 0.95, 1.0],
                colors: <Color>[
                  backgroundColor.withValues(alpha: 0.0),
                  backgroundColor.withValues(alpha: 0.0),
                  backgroundColor.withValues(alpha: 0.26),
                  backgroundColor.withValues(alpha: 0.68),
                  backgroundColor.withValues(alpha: 0.92),
                  backgroundColor,
                  backgroundColor,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders the unblurred hero cover with gentle top-biased aspect-fill for
/// portrait artwork.
class _HeroBackdropImage extends StatelessWidget {
  final ui.Image image;

  const _HeroBackdropImage({required this.image});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewWidth = constraints.maxWidth;
        final viewHeight = constraints.maxHeight;
        final imageWidth = image.width.toDouble();
        final imageHeight = image.height.toDouble();
        if (viewWidth <= 0 ||
            viewHeight <= 0 ||
            imageWidth <= 0 ||
            imageHeight <= 0) {
          return RawImage(
            image: image,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
          );
        }

        final imageAspect = imageWidth / imageHeight;
        final viewAspect = viewWidth / viewHeight;
        final double scaledWidth;
        final double scaledHeight;
        final double originX;
        final double originY;

        if (imageAspect > viewAspect) {
          scaledHeight = viewHeight;
          scaledWidth = viewHeight * imageAspect;
          originX = -(scaledWidth - viewWidth) / 2.0;
          originY = 0;
        } else {
          scaledWidth = viewWidth;
          scaledHeight = viewWidth / imageAspect;
          originX = 0;
          final excessHeight = scaledHeight - viewHeight;
          originY = -math.min(excessHeight * 0.18, excessHeight);
        }

        return ClipRect(
          child: Stack(
            children: <Widget>[
              Positioned(
                left: originX,
                top: originY,
                width: scaledWidth,
                height: scaledHeight,
                child: RawImage(image: image, fit: BoxFit.fill),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MetadataPillData {
  final String text;
  final IconData? icon;
  final bool isMuted;
  final bool usesStarTint;

  const _MetadataPillData({
    required this.text,
    this.icon,
    required this.isMuted,
    this.usesStarTint = false,
  });
}

class _MetadataPill extends StatelessWidget {
  final _MetadataPillData data;
  final Color primaryTextColor;
  final Color secondaryTextColor;
  final Color backgroundColor;
  final Color borderColor;
  final Color starColor;

  const _MetadataPill({
    required this.data,
    required this.primaryTextColor,
    required this.secondaryTextColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.starColor,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = data.isMuted ? secondaryTextColor : primaryTextColor;
    final iconColor = data.usesStarTint ? starColor : secondaryTextColor;

    return Semantics(
      label: data.text,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: borderColor, width: 0.5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                data.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: textColor,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              if (data.icon != null) ...<Widget>[
                const SizedBox(width: 4),
                Icon(data.icon, size: 11, color: iconColor),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
