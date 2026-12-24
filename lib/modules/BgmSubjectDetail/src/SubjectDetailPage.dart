// BgmSubjectDetail
// Detail page presenting a subject's cover, title, metadata, inline action
// buttons, tab bar, expandable summary, episodes, wiki, statistics, and
// comments host.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmSubjectDetail.dart';
import 'SubjectCoverImageLoader.dart';
import 'SubjectDetailClient.dart';
import 'SubjectDetailInfoViews.dart';
import 'SubjectEpisodeDetailSheet.dart';
import 'SubjectEpisodeModels.dart';
import 'SubjectEpisodeSection.dart';
import 'SubjectModels.dart';
import 'SubjectRatingStars.dart';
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

/// Allows a parent widget to update the favorite button state immediately.
class SubjectDetailPageController extends ChangeNotifier {
  SubjectFavoriteButtonState? _pendingFavoriteState;

  SubjectFavoriteButtonState? get favoriteState => _pendingFavoriteState;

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
  static const double _coverAspectRatio = 1.4;
  static const double _coverWidthRatio = 0.31;
  static const double _coverMinWidth = 96.0;
  static const double _coverMaxWidth = 160.0;
  static const double _coverCornerRadius = 12.0;
  static const int _collapsedSummaryLineLimit = 6;
  static const double _summaryFontSize = 15.0;
  static const double _summaryLineHeight = 1.35;
  static const double _actionButtonHeight = 44.0;
  static const double _appBarToolbarHeight = 60.0;
  static const int _episodesPageSize = 200;
  static const MethodChannel _externalUrlChannel = MethodChannel(
    SubjectDetailPage.externalUrlChannelName,
  );

  late SubjectDetailClient _client;
  late SubjectCoverImageLoader _imageLoader;
  late SubjectFavoriteButtonState _favoriteState;

  final ScrollController _scrollController = ScrollController();
  final GlobalKey _titleKey = GlobalKey();
  late final AnimationController _coverRevealController;
  late final CurvedAnimation _coverRevealAnimation;

  SubjectDetail? _subject;
  _DetailLoadState _loadState = _DetailLoadState.idle;
  String? _loadErrorMessage;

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
  CancelToken? _loadCancelToken;
  CancelToken? _episodesCancelToken;
  CancelToken? _coverCancelToken;
  double? _lastDevicePixelRatio;
  Size _lastCoverTargetSize = const Size(120, 168);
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
      duration: const Duration(milliseconds: 220),
    );
    _coverRevealAnimation = CurvedAnimation(
      parent: _coverRevealController,
      curve: Curves.easeOut,
    );

    _applyInitialPreview();
    unawaited(_loadSubjectDetail());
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
      oldWidget.controller?.removeListener(_handleControllerChanged);
      widget.controller?.addListener(_handleControllerChanged);
      final pending = widget.controller?.favoriteState;
      if (pending != null) {
        _favoriteState = pending;
      }
    }
    if (widget.subjectID != oldWidget.subjectID) {
      _subject = null;
      _episodes = <SubjectEpisode>[];
      _selectedTab = SubjectDetailTab.overview;
      _showBarTitle = false;
      _applyInitialPreview();
      unawaited(_loadSubjectDetail());
      unawaited(_loadEpisodes(reset: true));
      unawaited(_refreshFavoriteState());
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_handleControllerChanged);
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _cancelToken(_loadCancelToken);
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
      _clearCoverImage();
      return;
    }
    final trimmedTitle = preview.title?.trim();
    _currentTitle = (trimmedTitle != null && trimmedTitle.isNotEmpty)
        ? trimmedTitle
        : null;
    if (preview.coverURL != null) {
      _loadCover(preview.coverURL!, forceReload: false);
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
    _currentCoverURL = url;

    final dpr = _lastDevicePixelRatio ?? 2.0;
    final targetSize = _lastCoverTargetSize;
    final cached = _imageLoader.cachedImage(
      url,
      targetSize: targetSize,
      devicePixelRatio: dpr,
    );
    if (cached != null) {
      _clearCoverImage();
      _coverImage = cached;
      _coverRevealController.value = 1.0;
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
      _clearCoverImage();
      _coverImage = image;
    });
    if (animate) {
      _coverRevealController.forward(from: 0.0);
    } else {
      _coverRevealController.value = 1.0;
    }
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

    if (!opened && mounted) {
      BgmSubjectDetail.logger.e('Failed to open Bangumi subject page: $url');
      await GlassDialog.show<void>(
        context: context,
        title: '无法打开链接',
        message: url.toString(),
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '好',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    }
  }

  void _handleRetry() {
    unawaited(_loadSubjectDetail());
    if (_episodes.isEmpty && _episodesCancelToken == null) {
      unawaited(_loadEpisodes(reset: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final showsPreviewShell = widget.preview != null || _subject != null;

    Widget body;
    if (!showsPreviewShell && _loadState == _DetailLoadState.loading) {
      body = const Center(child: CupertinoActivityIndicator(radius: 12));
    } else if (!showsPreviewShell && _loadState == _DetailLoadState.failed) {
      body = _buildErrorState(
        message: _loadErrorMessage ?? '加载失败，请稍后重试',
        padding: EdgeInsets.fromLTRB(
          24,
          topInset + _appBarToolbarHeight + 12,
          24,
          bottomInset + 24,
        ),
      );
    } else {
      body = _buildScrollContent(
        backgroundColor: backgroundColor,
        secondaryLabel: secondaryLabel,
        topInset: topInset,
        bottomInset: bottomInset,
      );
    }

    return GlassScaffold(
      backgroundColor: backgroundColor,
      appBar: GlassAppBar(
        toolbarHeight: _appBarToolbarHeight,
        scrollController: _scrollController,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: (_showBarTitle && _currentTitle != null)
            ? Text(_currentTitle!, maxLines: 1, overflow: TextOverflow.ellipsis)
            : null,
        actions: <Widget>[
          GlassPullDownButton(
            icon: const Icon(CupertinoIcons.ellipsis),
            semanticLabel: '更多',
            menuSemanticLabel: '更多操作',
            items: <Widget>[
              GlassMenuItem(
                title: '在 Bangumi 查看',
                icon: const Icon(CupertinoIcons.compass),
                titleStyle: TextStyle(
                  color: CupertinoColors.label
                      .resolveFrom(context)
                      .withValues(alpha: 0.9),
                  fontSize: 17,
                  fontWeight: FontWeight.w400,
                  decoration: TextDecoration.none,
                ),
                onTap: () => unawaited(_openSubjectPageInBrowser()),
              ),
            ],
          ),
        ],
      ),
      body: Material(type: MaterialType.transparency, child: body),
    );
  }

  Widget _buildScrollContent({
    required Color backgroundColor,
    required Color secondaryLabel,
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
        final contentWidth = constraints.maxWidth - _horizontalInset * 2;
        final coverWidth = (contentWidth * _coverWidthRatio).clamp(
          _coverMinWidth,
          _coverMaxWidth,
        );
        final coverHeight = (coverWidth * _coverAspectRatio).ceilToDouble();
        _lastCoverTargetSize = Size(coverWidth, coverHeight);

        final headerStack = Stack(
          children: <Widget>[
            Positioned.fill(
              child: _HeaderBackdrop(
                image: _coverImage,
                animation: _coverRevealAnimation,
                backgroundColor: backgroundColor,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                _horizontalInset,
                topInset + _appBarToolbarHeight + 8,
                _horizontalInset,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildHeroRow(
                    coverWidth: coverWidth,
                    coverHeight: coverHeight,
                    title: _currentTitle ?? '',
                    airDate: airDate,
                    ratingScore: ratingScore,
                    ratingTotal: ratingTotal,
                    isLoadingPlaceholder: isLoadingPlaceholder,
                  ),
                  const SizedBox(height: 16),
                  _buildActionRow(),
                  const SizedBox(height: 16),
                  SubjectTabBar(
                    selectedTab: _selectedTab,
                    onSelectTab: (tab) {
                      setState(() => _selectedTab = tab);
                      _notifyCommentsViewportChanged();
                    },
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
            SliverToBoxAdapter(child: headerStack),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  _horizontalInset,
                  tabTopPadding,
                  _horizontalInset,
                  bottomInset + 24,
                ),
                child: _buildActiveTabBody(secondaryLabel: secondaryLabel),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeroRow({
    required double coverWidth,
    required double coverHeight,
    required String title,
    required String? airDate,
    required double? ratingScore,
    required int? ratingTotal,
    required bool isLoadingPlaceholder,
  }) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final primaryColor = CupertinoTheme.of(context).primaryColor;

    final trimmedDate = airDate?.trim() ?? '';
    final hasDate = trimmedDate.isNotEmpty;
    final hasScore = ratingScore != null && ratingScore > 0;
    final ratingCaption = (ratingTotal != null && ratingTotal > 0)
        ? '$ratingTotal 人评分:'
        : '评分:';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(
          width: coverWidth,
          height: coverHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_coverCornerRadius),
            child: ColoredBox(
              color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  AnimatedBuilder(
                    animation: _coverRevealAnimation,
                    builder: (context, child) {
                      if (_coverImage != null &&
                          _coverRevealAnimation.value >= 1.0) {
                        return const SizedBox.shrink();
                      }
                      return Opacity(
                        opacity: _coverImage == null
                            ? 1.0
                            : 1.0 - _coverRevealAnimation.value,
                        child: child,
                      );
                    },
                    child: Center(
                      child: Icon(
                        CupertinoIcons.photo,
                        size: 32,
                        color: tertiaryLabel,
                      ),
                    ),
                  ),
                  if (_coverImage != null)
                    FadeTransition(
                      opacity: _coverRevealAnimation,
                      child: RawImage(
                        image: _coverImage,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                key: _titleKey,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: labelColor,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '放送开始:',
                style: TextStyle(fontSize: 13.5, color: secondaryLabel),
              ),
              const SizedBox(height: 2),
              Text(
                hasDate ? trimmedDate : (isLoadingPlaceholder ? '--' : '未知'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: hasDate ? primaryColor : tertiaryLabel,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                ratingCaption,
                style: TextStyle(fontSize: 13.5, color: secondaryLabel),
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    hasScore
                        ? ratingScore.toStringAsFixed(1)
                        : (isLoadingPlaceholder ? '--' : '暂无'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: hasScore ? primaryColor : tertiaryLabel,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SubjectRatingStars(score: ratingScore),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActionRow() {
    final primaryColor = CupertinoTheme.of(context).primaryColor;
    final favAccent = _favoriteState.accent.resolveColor(context);
    final favIcon =
        _favoriteState.icon ??
        (_favoriteState.isFavorited
            ? CupertinoIcons.heart_fill
            : CupertinoIcons.heart);

    return Row(
      children: <Widget>[
        Expanded(
          flex: 135,
          child: Semantics(
            button: true,
            label: '开始观看',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onWatchTapped?.call(_subject),
              child: Container(
                height: _actionButtonHeight,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: primaryColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      CupertinoIcons.play_fill,
                      size: 14,
                      color: CupertinoColors.white,
                    ),
                    SizedBox(width: 8),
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
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 100,
          child: Semantics(
            button: true,
            label: _favoriteState.title,
            value: _favoriteState.isFavorited ? _favoriteState.title : '未收藏',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onFavoriteTapped?.call(_subject),
              child: Container(
                height: _actionButtonHeight,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: _favoriteState.isFavorited
                      ? favAccent.withValues(alpha: 0.14)
                      : primaryColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: _favoriteState.isFavorited
                      ? Border.all(
                          color: favAccent.withValues(alpha: 0.35),
                          width: 1,
                        )
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      favIcon,
                      size: 15,
                      color: _favoriteState.isFavorited
                          ? favAccent
                          : primaryColor,
                    ),
                    const SizedBox(width: 6),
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
                          color: _favoriteState.isFavorited
                              ? favAccent
                              : primaryColor,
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

  Widget _buildActiveTabBody({required Color secondaryLabel}) {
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
                color: CupertinoColors.tertiaryLabel.resolveFrom(context),
              ),
              const SizedBox(height: 10),
              Text(
                _selectedTab.placeholderMessage,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: secondaryLabel),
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
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
        );
      }
      return const SizedBox(
        height: 180,
        child: Center(child: CupertinoActivityIndicator(radius: 12)),
      );
    }

    return switch (_selectedTab) {
      SubjectDetailTab.overview => _buildOverviewTab(),
      SubjectDetailTab.wiki => SubjectWikiInfo(
        infobox: detail.infobox ?? const <SubjectInfoboxEntry>[],
      ),
      SubjectDetailTab.statistics => _buildStatisticsTab(detail),
      SubjectDetailTab.comments => const SizedBox.shrink(),
    };
  }

  Widget _buildOverviewTab() {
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
        _buildSummarySection(),
        const SizedBox(height: 24),
        SubjectEpisodeSection(
          state: episodeState,
          dateProvider: widget.dateProvider,
          onSelectEpisode: (episode) {
            unawaited(showSubjectEpisodeDetailSheet(context, episode: episode));
          },
          onRetryTapped: () => unawaited(_loadEpisodes(reset: true)),
          onLoadMoreTapped: () => unawaited(_loadEpisodes(reset: false)),
        ),
      ],
    );
  }

  Widget _buildSummarySection() {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final primaryColor = CupertinoTheme.of(context).primaryColor;

    if (_normalizedSummary.isEmpty) {
      return SubjectDetailSection(
        title: '简介',
        children: <Widget>[
          Text(
            '暂无简介',
            style: TextStyle(
              fontSize: _summaryFontSize,
              height: _summaryLineHeight,
              color: secondaryLabel,
            ),
          ),
        ],
      );
    }

    final textStyle = TextStyle(
      fontSize: _summaryFontSize,
      height: _summaryLineHeight,
      color: labelColor,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '简介',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w500,
            color: labelColor,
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
                            color: primaryColor,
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

  Widget _buildStatisticsTab(SubjectDetail detail) {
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
                style: TextStyle(
                  fontSize: 14.5,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildErrorState({
    required String message,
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
              style: TextStyle(
                fontSize: 15,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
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

class _HeaderBackdrop extends StatelessWidget {
  final ui.Image? image;
  final Animation<double> animation;
  final Color backgroundColor;

  const _HeaderBackdrop({
    required this.image,
    required this.animation,
    required this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (image != null)
            FadeTransition(
              opacity: animation,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: RawImage(
                  image: image,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const <double>[0.0, 0.52, 0.85, 1.0],
                colors: <Color>[
                  backgroundColor.withValues(alpha: 0.08),
                  backgroundColor.withValues(alpha: 0.35),
                  backgroundColor.withValues(alpha: 0.9),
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
