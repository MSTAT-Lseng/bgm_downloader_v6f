// BgmFavorite
// Single-column list row displaying a favorited subject's cover, title,
// collection status badge, personal rating, comment preview, and update time.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';

import 'FavoriteCoverImageLoader.dart';
import 'FavoriteModels.dart';

/// List row representing a single favorited subject.
class FavoriteSubjectTile extends StatefulWidget {
  static const double coverWidth = 72.0;
  static const double coverAspectRatio = 1.4;
  static const double coverCornerRadius = 8.0;
  static const Duration revealAnimationDuration = Duration(milliseconds: 220);

  static Size get coverTargetSize =>
      Size(coverWidth, (coverWidth * coverAspectRatio).ceilToDouble());

  final FavoriteEntry entry;
  final FavoriteSubjectMetadata? metadata;
  final bool isLoadingMetadata;
  final FavoriteCoverImageLoader imageLoader;
  final VoidCallback? onTap;
  final bool showSeparator;

  const FavoriteSubjectTile({
    super.key,
    required this.entry,
    this.metadata,
    this.isLoadingMetadata = false,
    required this.imageLoader,
    this.onTap,
    this.showSeparator = true,
  });

  @override
  State<FavoriteSubjectTile> createState() => _FavoriteSubjectTileState();
}

class _FavoriteSubjectTileState extends State<FavoriteSubjectTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _revealController;
  late final CurvedAnimation _revealAnimation;

  ui.Image? _coverImage;
  Uri? _currentImageURL;
  FavoriteCoverImageLoader? _lastImageLoader;
  double? _lastDevicePixelRatio;
  CancelToken? _loadCancelToken;
  bool _isPressed = false;

  @override
  void initState() {
    super.initState();
    _revealController = AnimationController(
      vsync: this,
      duration: FavoriteSubjectTile.revealAnimationDuration,
    );
    _revealAnimation = CurvedAnimation(
      parent: _revealController,
      curve: Curves.easeOut,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncCoverImage();
  }

  @override
  void didUpdateWidget(FavoriteSubjectTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCoverImage();
  }

  @override
  void dispose() {
    _cancelLoad();
    _clearCoverImage();
    _revealAnimation.dispose();
    _revealController.dispose();
    super.dispose();
  }

  void _cancelLoad() {
    final token = _loadCancelToken;
    _loadCancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel('FavoriteSubjectTile disposed or URL changed');
    }
  }

  void _clearCoverImage() {
    final image = _coverImage;
    _coverImage = null;
    image?.dispose();
  }

  void _syncCoverImage() {
    final url = widget.metadata?.coverURL;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final loader = widget.imageLoader;
    final targetSize = FavoriteSubjectTile.coverTargetSize;

    final unchanged =
        url == _currentImageURL &&
        identical(loader, _lastImageLoader) &&
        dpr == _lastDevicePixelRatio;
    if (unchanged) {
      return;
    }

    _cancelLoad();
    _currentImageURL = url;
    _lastImageLoader = loader;
    _lastDevicePixelRatio = dpr;

    if (url == null) {
      _clearCoverImage();
      _revealController.value = 0.0;
      return;
    }

    final cached = loader.cachedImage(
      url,
      targetSize: targetSize,
      devicePixelRatio: dpr,
    );
    if (cached != null) {
      _clearCoverImage();
      _coverImage = cached;
      _revealController.value = 1.0;
      return;
    }

    _clearCoverImage();
    _revealController.value = 0.0;
    final token = CancelToken();
    _loadCancelToken = token;

    unawaited(_fetchCover(loader, url, targetSize, dpr, token));
  }

  Future<void> _fetchCover(
    FavoriteCoverImageLoader loader,
    Uri url,
    Size targetSize,
    double dpr,
    CancelToken token,
  ) async {
    final image = await loader.loadImage(
      url,
      targetSize: targetSize,
      devicePixelRatio: dpr,
      cancelToken: token,
    );
    if (!mounted ||
        token.isCancelled ||
        _currentImageURL != url ||
        !identical(_loadCancelToken, token)) {
      image?.dispose();
      return;
    }

    _loadCancelToken = null;
    if (image == null) {
      return;
    }

    setState(() {
      _clearCoverImage();
      _coverImage = image;
    });
    _revealController.forward(from: 0.0);
  }

  static String _formatDate(DateTime dateTime) {
    final local = dateTime.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final trimmedTitle = widget.metadata?.title.trim() ?? '';
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final separatorColor = CupertinoColors.separator.resolveFrom(context);
    final accent = entry.status.accentColor.resolveFrom(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final separatorHeight = dpr > 0.0 ? 1.0 / dpr : 0.5;
    final backgroundColor = _isPressed
        ? CupertinoColors.systemFill.resolveFrom(context)
        : const Color(0x00000000);

    final String titleText;
    final Color titleColor;
    if (trimmedTitle.isNotEmpty) {
      titleText = trimmedTitle;
      titleColor = labelColor;
    } else if (widget.isLoadingMetadata) {
      titleText = '加载中 (#${entry.subjectID})';
      titleColor = secondaryLabel;
    } else {
      titleText = '条目 #${entry.subjectID}';
      titleColor = labelColor;
    }

    final trimmedComment = entry.comment?.trim() ?? '';
    final coverSize = FavoriteSubjectTile.coverTargetSize;
    final coverImage = _coverImage;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null
          ? null
          : (_) => setState(() => _isPressed = true),
      onTapUp: widget.onTap == null
          ? null
          : (_) => setState(() => _isPressed = false),
      onTapCancel: widget.onTap == null
          ? null
          : () => setState(() => _isPressed = false),
      onTap: widget.onTap,
      child: ColoredBox(
        color: backgroundColor,
        child: Stack(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: coverSize.width,
                    height: coverSize.height,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        FavoriteSubjectTile.coverCornerRadius,
                      ),
                      child: ColoredBox(
                        color: CupertinoColors.tertiarySystemFill.resolveFrom(
                          context,
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            AnimatedBuilder(
                              animation: _revealAnimation,
                              builder: (context, child) {
                                if (coverImage != null &&
                                    _revealAnimation.value >= 1.0) {
                                  return const SizedBox.shrink();
                                }
                                return Opacity(
                                  opacity: coverImage == null
                                      ? 1.0
                                      : 1.0 - _revealAnimation.value,
                                  child: child,
                                );
                              },
                              child: Center(
                                child: Icon(
                                  CupertinoIcons.photo,
                                  size: 22,
                                  color: tertiaryLabel,
                                ),
                              ),
                            ),
                            if (coverImage != null)
                              FadeTransition(
                                opacity: _revealAnimation,
                                child: RawImage(
                                  image: coverImage,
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
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          titleText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Text(
                                  entry.status.displayName,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: accent,
                                  ),
                                ),
                              ),
                            ),
                            if (entry.rating != null) ...<Widget>[
                              const SizedBox(width: 8),
                              Text(
                                '★ ${entry.rating}/10',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: CupertinoColors.systemOrange
                                      .resolveFrom(context),
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (trimmedComment.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 6),
                          Text(
                            trimmedComment,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: secondaryLabel,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          '更新于 ${_formatDate(entry.updatedAt)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: tertiaryLabel,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    CupertinoIcons.chevron_forward,
                    size: 15,
                    color: tertiaryLabel,
                  ),
                ],
              ),
            ),
            if (widget.showSeparator)
              Positioned(
                left: 16,
                right: 0,
                bottom: 0,
                height: separatorHeight,
                child: ColoredBox(color: separatorColor),
              ),
          ],
        ),
      ),
    );
  }
}
