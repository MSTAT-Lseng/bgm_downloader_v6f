// BgmSubjectDetail
// Sheet displaying full metadata and description for a single episode.

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'SubjectDetailInfoViews.dart';
import 'SubjectEpisodeModels.dart';

/// Presents [SubjectEpisodeDetailSheet] as a half/large liquid glass modal
/// sheet.
Future<void> showSubjectEpisodeDetailSheet(
  BuildContext context, {
  required SubjectEpisode episode,
}) {
  return GlassModalSheet.show<void>(
    context: context,
    initialState: GlassSheetState.half,
    surfaceStyle: GlassSurfaceStyle.glass,
    detents: const <GlassSheetDetent>{
      GlassSheetDetent.medium,
      GlassSheetDetent.large,
    },
    expandedColor: CupertinoColors.systemBackground.color,
    expandedDarkColor: CupertinoColors.systemBackground.darkColor,
    builder: (sheetContext) {
      final brightness = GlassTheme.brightnessOf(sheetContext);
      return CupertinoTheme(
        data: CupertinoTheme.of(sheetContext).copyWith(brightness: brightness),
        child: InheritedGlassSurfaceStyle(
          surfaceStyle: GlassSurfaceStyle.solid,
          child: SubjectEpisodeDetailSheet(episode: episode),
        ),
      );
    },
  );
}

/// Detail sheet body for a single [SubjectEpisode].
class SubjectEpisodeDetailSheet extends StatelessWidget {
  final SubjectEpisode episode;

  const SubjectEpisodeDetailSheet({super.key, required this.episode});

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final cardColor = CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final displayTitle = episode.displayTitle;
    final originalTitle = episode.distinctOriginalTitle;
    final typeText = episode.episodeType?.fullTitle ?? '其他';
    final trimmedAirdate = episode.airdate.trim();
    final airdateText = trimmedAirdate.isEmpty ? '未知' : trimmedAirdate;
    final durationText = episode.formattedDuration ?? '未知';
    final description = episode.normalizedDescription;

    final scrollProvider = ScrollControllerProvider.of(context);

    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 6),
            child: Row(
              children: <Widget>[
                const SizedBox(width: 40),
                Expanded(
                  child: Text(
                    episode.episodeLabel,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: labelColor,
                    ),
                  ),
                ),
                GlassIconButton(
                  icon: const Icon(CupertinoIcons.xmark),
                  size: 36,
                  iconSize: 16,
                  semanticLabel: '关闭',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: scrollProvider?.controller,
              physics: scrollProvider?.physics,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: <Widget>[
                Text(
                  displayTitle.isEmpty ? '未命名剧集' : displayTitle,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: displayTitle.isEmpty ? secondaryLabel : labelColor,
                  ),
                ),
                if (originalTitle != null) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    originalTitle,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                      color: secondaryLabel,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: <Widget>[
                        SubjectKeyValueRow(
                          caption: '类型',
                          value: typeText,
                          captionWidth: 68,
                        ),
                        const SizedBox(height: 10),
                        SubjectKeyValueRow(
                          caption: '放送日期',
                          value: airdateText,
                          captionWidth: 68,
                        ),
                        const SizedBox(height: 10),
                        SubjectKeyValueRow(
                          caption: '时长',
                          value: durationText,
                          captionWidth: 68,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '简介',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: labelColor,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  description.isEmpty ? '暂无简介' : description,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    fontWeight: FontWeight.w400,
                    color: description.isEmpty ? secondaryLabel : labelColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
