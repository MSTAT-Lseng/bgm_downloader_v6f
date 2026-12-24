// BgmCalendar
// Card displaying a subject's cover image, title, rating, and watching count.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';

import 'CalendarImageLoader.dart';
import 'CalendarModels.dart';

/// Grid card for a single broadcast subject.
class CalendarSubjectCard extends StatefulWidget {
  static const double coverAspectRatio = 1.4;
  static const double cardCornerRadius = 10.0;
  static const double horizontalPadding = 6.0;
  static const double titleTopSpacing = 6.0;
  static const double metadataTopSpacing = 4.0;
  static const double bottomPadding = 8.0;
  static const Duration revealAnimationDuration = Duration(milliseconds: 220);

  /// Computes the total card height for a given column [width].
  static double cardHeightForWidth(
    double width, {
    double textScaleFactor = 1.0,
  }) {
    final coverHeight = (width * coverAspectRatio).ceilToDouble();
    final titleHeight = (13.5 * 1.25 * 2 * textScaleFactor).ceilToDouble();
    final metadataHeight = (11.0 * 1.25 * textScaleFactor).ceilToDouble();
    return coverHeight +
        titleTopSpacing +
        titleHeight +
        metadataTopSpacing +
        metadataHeight +
        bottomPadding;
  }

  final CalendarSubject subject;
  final CalendarImageLoader imageLoader;
  final Size coverTargetSize;
  final VoidCallback? onTap;

  const CalendarSubjectCard({
    super.key,
    required this.subject,
    required this.imageLoader,
    required this.coverTargetSize,
    this.onTap,
  });

  @override
  State<CalendarSubjectCard> createState() => _CalendarSubjectCardState();
}

class _CalendarSubjectCardState extends State<CalendarSubjectCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _revealController;
  late final CurvedAnimation _revealAnimation;

  ui.Image? _coverImage;
  Uri? _currentImageURL;
  CalendarImageLoader? _lastImageLoader;
  Size? _lastCoverTargetSize;
  double? _lastDevicePixelRatio;
  CancelToken? _loadCancelToken;

  @override
  void initState() {
    super.initState();
    _revealController = AnimationController(
      vsync: this,
      duration: CalendarSubjectCard.revealAnimationDuration,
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
  void didUpdateWidget(CalendarSubjectCard oldWidget) {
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
      token.cancel('CalendarSubjectCard disposed or URL changed');
    }
  }

  void _clearCoverImage() {
    final image = _coverImage;
    _coverImage = null;
    image?.dispose();
  }

  void _syncCoverImage() {
    final url = widget.subject.preferredCoverURL;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final loader = widget.imageLoader;
    final targetSize = widget.coverTargetSize;

    final unchanged =
        url == _currentImageURL &&
        identical(loader, _lastImageLoader) &&
        targetSize == _lastCoverTargetSize &&
        dpr == _lastDevicePixelRatio;
    if (unchanged) {
      return;
    }

    _cancelLoad();
    _currentImageURL = url;
    _lastImageLoader = loader;
    _lastCoverTargetSize = targetSize;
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
    CalendarImageLoader loader,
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

  @override
  Widget build(BuildContext context) {
    final score = widget.subject.rating?.score;
    final hasRating = score != null && score > 0;
    final doing = widget.subject.collection?.doing;
    final coverImage = _coverImage;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AspectRatio(
            aspectRatio: 1 / CalendarSubjectCard.coverAspectRatio,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                CalendarSubjectCard.cardCornerRadius,
              ),
              child: ColoredBox(
                color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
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
                          size: 28,
                          color: CupertinoColors.tertiaryLabel.resolveFrom(
                            context,
                          ),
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
          const SizedBox(height: CalendarSubjectCard.titleTopSpacing),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: CalendarSubjectCard.horizontalPadding,
            ),
            child: Text(
              widget.subject.displayTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w400,
                height: 1.25,
                color: CupertinoColors.label.resolveFrom(context),
              ),
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  CalendarSubjectCard.horizontalPadding,
                  CalendarSubjectCard.metadataTopSpacing,
                  CalendarSubjectCard.horizontalPadding,
                  CalendarSubjectCard.bottomPadding,
                ),
                child: Row(
                  children: <Widget>[
                    Text(
                      hasRating ? '★ ${score.toStringAsFixed(1)}' : '暂无评分',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                        color: hasRating
                            ? CupertinoColors.systemOrange.resolveFrom(context)
                            : CupertinoColors.tertiaryLabel.resolveFrom(
                                context,
                              ),
                      ),
                    ),
                    if (doing != null) ...<Widget>[
                      const SizedBox(width: 4),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              '$doing人在看',
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w400,
                                height: 1.25,
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
