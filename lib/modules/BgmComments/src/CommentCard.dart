// BgmComments
// Flat card rendering a single 吐槽: user, rating, status, time, text and likes.

import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../BgmCore/BgmCore.dart';
import 'CommentModels.dart';

/// Displays one [BangumiComment] as a self-sizing card.
class CommentCard extends StatelessWidget {
  final BangumiComment comment;
  final ValueChanged<Uri>? onOpenUserProfile;

  const CommentCard({super.key, required this.comment, this.onOpenUserProfile});

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final userURL = comment.userURL.trim().isEmpty
        ? null
        : Uri.tryParse(comment.userURL.trim());
    final canOpenProfile = userURL != null && onOpenUserProfile != null;
    final username = comment.username.trim().isEmpty
        ? '匿名用户'
        : comment.username.trim();
    final time = comment.postedAtRaw.trim().isEmpty
        ? (comment.postedAt ?? '')
        : comment.postedAtRaw.trim();

    return GlassContainer.card(
      surfaceStyle: GlassSurfaceStyle.solid,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      margin: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 8,
            children: <Widget>[
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    button: canOpenProfile,
                    label: canOpenProfile ? '打开用户主页：$username' : username,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: canOpenProfile
                          ? () => onOpenUserProfile!(userURL)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: canOpenProfile
                                ? CupertinoTheme.of(context).primaryColor
                                : labelColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (comment.rating != null && comment.rating! > 0)
                Text(
                  '★ ${comment.rating}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: CupertinoColors.systemOrange,
                  ),
                ),
              if (comment.interestStatus?.trim().isNotEmpty == true)
                _CommentStatusBadge(text: comment.interestStatus!.trim()),
            ],
          ),
          if (time.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(time, style: TextStyle(fontSize: 12, color: tertiaryLabel)),
          ],
          if (comment.text.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              comment.text,
              style: TextStyle(fontSize: 14, color: labelColor, height: 1.35),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 10,
            children: <Widget>[
              Text(
                '赞 ${comment.likes}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: secondaryLabel,
                ),
              ),
              if (comment.likeEmojis.isNotEmpty)
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 4,
                    runSpacing: 4,
                    children: <Widget>[
                      for (final emojiID in comment.likeEmojis)
                        _CommentEmojiImage(
                          key: ValueKey(emojiID),
                          emojiID: emojiID,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CommentStatusBadge extends StatelessWidget {
  final String text;

  const _CommentStatusBadge({required this.text});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: CupertinoColors.secondarySystemFill.resolveFrom(context),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
      ),
    );
  }
}

class _CommentEmojiImage extends StatelessWidget {
  final String emojiID;

  const _CommentEmojiImage({super.key, required this.emojiID});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _CommentEmojiLoader.load(emojiID),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return const SizedBox(width: 18, height: 18);
        }
        return Image.memory(
          bytes,
          width: 18,
          height: 18,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) =>
              const SizedBox(width: 18, height: 18),
        );
      },
    );
  }
}

/// Loads and caches the small smile GIFs used for comment likes.
abstract final class _CommentEmojiLoader {
  static final Dio _dio = Dio();
  static final Map<String, Future<Uint8List?>> _cache =
      <String, Future<Uint8List?>>{};

  static Future<Uint8List?> load(String emojiID) {
    final cached = _cache[emojiID];
    if (cached != null) return cached;
    final future = _load(emojiID);
    _cache[emojiID] = future;
    return future;
  }

  static Future<Uint8List?> _load(String emojiID) async {
    final url = Uri.parse('https://bgm.tv/img/smiles/tv/$emojiID.gif');
    try {
      final response = await _dio.getUri<dynamic>(
        URLRewriteCenter.rewrite(url),
        options: Options(
          headers: const <String, String>{
            'User-Agent': 'BgmDownloader/1.0 (m20.bgm.downloader.v5; Android)',
            'Accept': 'image/*',
          },
          responseType: ResponseType.bytes,
          validateStatus: (_) => true,
        ),
      );
      if (response.statusCode == null ||
          response.statusCode! < 200 ||
          response.statusCode! > 299) {
        return null;
      }
      final data = response.data;
      if (data is Uint8List) return data;
      if (data is List<int>) return Uint8List.fromList(data);
    } catch (_) {
      return null;
    }
    return null;
  }
}
