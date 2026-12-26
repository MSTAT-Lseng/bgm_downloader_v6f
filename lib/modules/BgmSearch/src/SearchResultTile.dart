// BgmSearch
// List row displaying a search result: cover image, titles, air date, and rating.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'SearchImageLoader.dart';
import 'SearchModels.dart';

class SearchResultTile extends StatefulWidget {
  static const _coverSize = Size(72, 101);
  static const _padding = EdgeInsets.fromLTRB(16, 10, 12, 10);
  static const double separatorInset = 100;
  static double get rowHeight => _coverSize.height + _padding.vertical;

  final SearchSubject subject;
  final SearchImageLoader imageLoader;
  final VoidCallback? onTap;

  const SearchResultTile({
    super.key,
    required this.subject,
    required this.imageLoader,
    this.onTap,
  });

  @override
  State<SearchResultTile> createState() => _SearchResultTileState();
}

class _SearchResultTileState extends State<SearchResultTile> {
  (Uri?, SearchImageLoader, double)? _coverKey;
  CancelToken? _coverRequest;
  ui.Image? _cover;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncCover();
  }

  @override
  void didUpdateWidget(SearchResultTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCover();
  }

  @override
  void dispose() {
    _clearCover();
    super.dispose();
  }

  void _clearCover() {
    _coverRequest?.cancel();
    _coverRequest = null;
    _cover?.dispose();
    _cover = null;
  }

  void _syncCover() {
    final url = widget.subject.preferredCoverURL;
    final loader = widget.imageLoader;
    final scale = MediaQuery.devicePixelRatioOf(context);
    final key = (url, loader, scale);
    if (_coverKey == key) return;

    _clearCover();
    _coverKey = key;
    if (url == null) return;

    _cover = loader.cachedImage(
      url,
      targetSize: SearchResultTile._coverSize,
      devicePixelRatio: scale,
    );
    if (_cover == null) {
      final token = CancelToken();
      _coverRequest = token;
      unawaited(_loadCover(url, scale, token));
    }
  }

  Future<void> _loadCover(Uri url, double scale, CancelToken token) async {
    final image = await widget.imageLoader.loadImage(
      url,
      targetSize: SearchResultTile._coverSize,
      devicePixelRatio: scale,
      cancelToken: token,
    );
    if (!mounted || token.isCancelled) {
      image?.dispose();
      return;
    }
    _coverRequest = null;
    if (image != null) {
      setState(() => _cover = image);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subject = widget.subject;
    final title = subject.displayTitle.trim();
    final original = subject.name.trim();
    final showOriginal = original.isNotEmpty && original != title;
    final date = subject.date?.trim() ?? '';
    final score = subject.rating?.score ?? 0;
    final votes = subject.rating?.total ?? 0;
    final rating = score > 0
        ? '★ ${score.toStringAsFixed(1)}${votes > 0 ? '（$votes人）' : ''}'
        : '暂无评分';
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiary = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final caption = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w400,
      color: secondary,
    );

    return GlassListTile(
      onTap: widget.onTap,
      contentPadding: SearchResultTile._padding,
      leading: SizedBox.fromSize(
        size: SearchResultTile._coverSize,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ColoredBox(
            color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
            child: _cover == null
                ? Center(
                    child: Icon(
                      CupertinoIcons.photo,
                      size: 22,
                      color: tertiary,
                    ),
                  )
                : RawImage(image: _cover, fit: BoxFit.cover),
          ),
        ),
      ),
      titleStyle: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w500,
        color: CupertinoColors.label.resolveFrom(context),
      ),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (showOriginal) ...[
            const SizedBox(height: 4),
            Text(
              original,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: caption,
            ),
          ],
          SizedBox(height: showOriginal ? 8 : 4),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              Text(
                date.isEmpty ? '放送日期未知' : date,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: caption.copyWith(
                  color: date.isEmpty ? tertiary : secondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                rating,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: caption.copyWith(
                  fontWeight: FontWeight.w500,
                  color: score > 0
                      ? CupertinoColors.systemOrange.resolveFrom(context)
                      : tertiary,
                ),
              ),
            ],
          ),
        ],
      ),
      trailing: Icon(CupertinoIcons.chevron_forward, size: 15, color: tertiary),
    );
  }
}
