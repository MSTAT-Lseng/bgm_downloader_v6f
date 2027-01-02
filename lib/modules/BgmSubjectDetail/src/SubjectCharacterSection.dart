// BgmSubjectDetail
// Horizontal character carousel section and reusable top-aligned avatar view.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';

import 'SubjectCharacterModels.dart';
import 'SubjectCoverImageLoader.dart';

/// Loading and presentation state for [SubjectCharacterSection].
sealed class SubjectCharacterSectionState {
  const SubjectCharacterSectionState();

  const factory SubjectCharacterSectionState.loading() =
      _CharacterSectionLoading;

  const factory SubjectCharacterSectionState.loaded(
    List<SubjectCharacter> characters,
  ) = _CharacterSectionLoaded;

  const factory SubjectCharacterSectionState.failed(String message) =
      _CharacterSectionFailed;
}

final class _CharacterSectionLoading extends SubjectCharacterSectionState {
  const _CharacterSectionLoading();
}

final class _CharacterSectionLoaded extends SubjectCharacterSectionState {
  final List<SubjectCharacter> characters;

  const _CharacterSectionLoaded(this.characters);
}

final class _CharacterSectionFailed extends SubjectCharacterSectionState {
  final String message;

  const _CharacterSectionFailed(this.message);
}

/// Avatar view that applies top-aligned aspect-fill so portrait heads stay
/// framed inside circular or rounded-rectangle crops.
class TopAlignedAvatarImage extends StatefulWidget {
  final Uri? imageURL;
  final SubjectCoverImageLoader? imageLoader;
  final Size targetDecodeSize;
  final double size;
  final bool isCircular;
  final double borderRadius;
  final Color? placeholderBackground;
  final Color? placeholderIconColor;

  const TopAlignedAvatarImage({
    super.key,
    required this.imageURL,
    this.imageLoader,
    required this.targetDecodeSize,
    required this.size,
    this.isCircular = true,
    this.borderRadius = 0,
    this.placeholderBackground,
    this.placeholderIconColor,
  });

  @override
  State<TopAlignedAvatarImage> createState() => _TopAlignedAvatarImageState();
}

class _TopAlignedAvatarImageState extends State<TopAlignedAvatarImage> {
  late SubjectCoverImageLoader _loader;
  ui.Image? _image;
  CancelToken? _cancelToken;
  double? _lastDevicePixelRatio;

  @override
  void initState() {
    super.initState();
    _loader = widget.imageLoader ?? SubjectCoverImageLoader.shared;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (_lastDevicePixelRatio != dpr) {
      _lastDevicePixelRatio = dpr;
      _loadImage(forceReload: true);
    }
  }

  @override
  void didUpdateWidget(TopAlignedAvatarImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final loaderChanged = !identical(widget.imageLoader, oldWidget.imageLoader);
    if (loaderChanged) {
      _loader = widget.imageLoader ?? SubjectCoverImageLoader.shared;
    }
    if (loaderChanged ||
        widget.imageURL != oldWidget.imageURL ||
        widget.targetDecodeSize != oldWidget.targetDecodeSize) {
      _loadImage(forceReload: loaderChanged);
    }
  }

  @override
  void dispose() {
    _cancelLoad();
    _clearImage();
    super.dispose();
  }

  void _loadImage({required bool forceReload}) {
    final url = widget.imageURL;
    if (url == null) {
      _cancelLoad();
      if (_image != null) {
        setState(_clearImage);
      }
      return;
    }

    if (!forceReload && _image != null) {
      return;
    }

    _cancelLoad();
    final dpr = _lastDevicePixelRatio ?? 2.0;
    final cached = _loader.cachedImage(
      url,
      targetSize: widget.targetDecodeSize,
      devicePixelRatio: dpr,
    );
    if (cached != null) {
      _clearImage();
      _image = cached;
      if (mounted) {
        setState(() {});
      }
      return;
    }

    if (_image != null) {
      _clearImage();
    }
    final token = CancelToken();
    _cancelToken = token;
    unawaited(_fetchImage(url, dpr, token));
  }

  Future<void> _fetchImage(Uri url, double dpr, CancelToken token) async {
    final loaded = await _loader.loadImage(
      url,
      targetSize: widget.targetDecodeSize,
      devicePixelRatio: dpr,
      cancelToken: token,
    );
    if (!mounted ||
        token.isCancelled ||
        widget.imageURL != url ||
        !identical(_cancelToken, token)) {
      loaded?.dispose();
      return;
    }
    _cancelToken = null;
    if (loaded == null) {
      return;
    }
    setState(() {
      _clearImage();
      _image = loaded;
    });
  }

  void _cancelLoad() {
    final token = _cancelToken;
    _cancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel('TopAlignedAvatarImage cancelled request');
    }
  }

  void _clearImage() {
    final image = _image;
    _image = null;
    image?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg =
        widget.placeholderBackground ??
        CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final iconColor =
        widget.placeholderIconColor ??
        CupertinoColors.tertiaryLabel.resolveFrom(context);

    final content = SizedBox(
      width: widget.size,
      height: widget.size,
      child: ColoredBox(
        color: bg,
        child: _image != null
            ? RawImage(
                image: _image,
                width: widget.size,
                height: widget.size,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
              )
            : Center(
                child: Icon(
                  CupertinoIcons.person_fill,
                  size: widget.size * 0.48,
                  color: iconColor,
                ),
              ),
      ),
    );

    if (widget.isCircular) {
      return ClipOval(child: content);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: content,
    );
  }
}

/// Overview section displaying subject characters in a horizontal scrollable
/// carousel.
class SubjectCharacterSection extends StatelessWidget {
  static const double _itemWidth = 80.0;
  static const double _minItemHeight = 110.0;
  static const double _itemSpacing = 12.0;

  static double _measureSingleLineHeight({
    required TextStyle style,
    required TextDirection textDirection,
    required TextScaler textScaler,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: '测', style: style),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }

  final SubjectCharacterSectionState state;
  final SubjectCoverImageLoader? imageLoader;
  final Color? primaryTextColor;
  final Color? secondaryTextColor;
  final Color? tertiaryTextColor;
  final Color? placeholderBackgroundColor;
  final Color? accentColor;
  final ValueChanged<SubjectCharacter>? onSelectCharacter;
  final VoidCallback? onRetryTapped;

  const SubjectCharacterSection({
    super.key,
    required this.state,
    this.imageLoader,
    this.primaryTextColor,
    this.secondaryTextColor,
    this.tertiaryTextColor,
    this.placeholderBackgroundColor,
    this.accentColor,
    this.onSelectCharacter,
    this.onRetryTapped,
  });

  @override
  Widget build(BuildContext context) {
    final primary =
        primaryTextColor ?? CupertinoColors.label.resolveFrom(context);
    final secondary =
        secondaryTextColor ??
        CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiary =
        tertiaryTextColor ?? CupertinoColors.tertiaryLabel.resolveFrom(context);
    final placeholderBg =
        placeholderBackgroundColor ??
        CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final accent = accentColor ?? CupertinoTheme.of(context).primaryColor;

    String? countText;
    Widget body;

    switch (state) {
      case _CharacterSectionLoading():
        body = SizedBox(
          height: 72,
          child: Center(
            child: CupertinoActivityIndicator(radius: 10, color: secondary),
          ),
        );

      case _CharacterSectionFailed(:final message):
        body = Column(
          children: <Widget>[
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: secondary),
            ),
            const SizedBox(height: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRetryTapped,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '重试',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: accent,
                  ),
                ),
              ),
            ),
          ],
        );

      case _CharacterSectionLoaded(:final characters):
        if (characters.isEmpty) {
          body = Text(
            '暂无角色信息',
            style: TextStyle(fontSize: 14.5, color: secondary),
          );
        } else {
          final textDirection = Directionality.of(context);
          final textScaler = MediaQuery.textScalerOf(context);
          final nameStyle = TextStyle(
            fontSize: 13,
            height: 1.25,
            fontWeight: FontWeight.w500,
            color: primary,
          );
          final subtitleStyle = TextStyle(
            fontSize: 11.5,
            height: 1.25,
            fontWeight: FontWeight.w400,
            color: secondary,
          );
          final nameHeight = _measureSingleLineHeight(
            style: nameStyle,
            textDirection: textDirection,
            textScaler: textScaler,
          );
          final subtitleHeight = _measureSingleLineHeight(
            style: subtitleStyle,
            textDirection: textDirection,
            textScaler: textScaler,
          );
          final itemHeight = math
              .max(
                _minItemHeight,
                _CharacterCell._avatarSize +
                    8.0 +
                    nameHeight +
                    2.0 +
                    subtitleHeight +
                    2.0,
              )
              .ceilToDouble();

          countText = '共 ${characters.length} 位';
          body = SizedBox(
            height: itemHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              itemCount: characters.length,
              separatorBuilder: (_, _) => const SizedBox(width: _itemSpacing),
              itemBuilder: (context, index) {
                final character = characters[index];
                return SizedBox(
                  width: _itemWidth,
                  height: itemHeight,
                  child: _CharacterCell(
                    key: ValueKey<int>(character.id),
                    character: character,
                    imageLoader: imageLoader,
                    nameStyle: nameStyle,
                    subtitleStyle: subtitleStyle,
                    placeholderBackgroundColor: placeholderBg,
                    placeholderIconColor: tertiary,
                    onTap: onSelectCharacter == null
                        ? null
                        : () => onSelectCharacter!(character),
                  ),
                );
              },
            ),
          );
        }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Expanded(
              child: Text(
                '角色',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w500,
                  color: primary,
                ),
              ),
            ),
            if (countText != null)
              Text(
                countText,
                style: TextStyle(
                  fontSize: 13,
                  color: secondary,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        body,
      ],
    );
  }
}

class _CharacterCell extends StatefulWidget {
  static const double _avatarSize = 64.0;
  static const Size _targetDecodeSize = Size(192, 192);

  final SubjectCharacter character;
  final SubjectCoverImageLoader? imageLoader;
  final TextStyle nameStyle;
  final TextStyle subtitleStyle;
  final Color placeholderBackgroundColor;
  final Color placeholderIconColor;
  final VoidCallback? onTap;

  const _CharacterCell({
    super.key,
    required this.character,
    this.imageLoader,
    required this.nameStyle,
    required this.subtitleStyle,
    required this.placeholderBackgroundColor,
    required this.placeholderIconColor,
    this.onTap,
  });

  @override
  State<_CharacterCell> createState() => _CharacterCellState();
}

class _CharacterCellState extends State<_CharacterCell> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final name = widget.character.displayName;
    final subtitle = widget.character.subtitleText;
    final semanticLabel = subtitle.isEmpty ? name : '$name，$subtitle';

    return Semantics(
      button: true,
      label: semanticLabel,
      hint: '点击查看角色详情',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        onTap: widget.onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: _isPressed ? 0.72 : 1.0,
          child: Column(
            children: <Widget>[
              AnimatedScale(
                duration: const Duration(milliseconds: 140),
                scale: _isPressed ? 0.94 : 1.0,
                child: TopAlignedAvatarImage(
                  imageURL: widget.character.images?.preferredAvatarURL,
                  imageLoader: widget.imageLoader,
                  targetDecodeSize: _CharacterCell._targetDecodeSize,
                  size: _CharacterCell._avatarSize,
                  isCircular: true,
                  placeholderBackground: widget.placeholderBackgroundColor,
                  placeholderIconColor: widget.placeholderIconColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: widget.nameStyle,
              ),
              if (subtitle.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: widget.subtitleStyle,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
