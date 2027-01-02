// BgmSubjectDetail
// Sheet displaying portrait, metadata, voice actors, and summary for a
// character.

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'SubjectCharacterModels.dart';
import 'SubjectCharacterSection.dart';
import 'SubjectCoverImageLoader.dart';
import 'SubjectDetailInfoViews.dart';

/// Presents [SubjectCharacterDetailSheet] as a half/large liquid glass modal
/// sheet that transitions to a solid `systemBackground` fill when expanded.
Future<void> showSubjectCharacterDetailSheet(
  BuildContext context, {
  required SubjectCharacter character,
  SubjectCoverImageLoader? imageLoader,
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
          child: SubjectCharacterDetailSheet(
            character: character,
            imageLoader: imageLoader,
          ),
        ),
      );
    },
  );
}

/// Detail sheet body for a single [SubjectCharacter].
class SubjectCharacterDetailSheet extends StatelessWidget {
  static const double _portraitSize = 84.0;
  static const double _actorAvatarSize = 36.0;

  final SubjectCharacter character;
  final SubjectCoverImageLoader? imageLoader;

  const SubjectCharacterDetailSheet({
    super.key,
    required this.character,
    this.imageLoader,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final cardColor = CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final relation = character.trimmedRelation;
    final actorNames = character.actorDisplayNames;
    final summary = character.normalizedSummary;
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
                    '角色详情',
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    TopAlignedAvatarImage(
                      imageURL: character.images?.preferredDetailImageURL,
                      imageLoader: imageLoader,
                      targetDecodeSize: const Size(260, 260),
                      size: _portraitSize,
                      isCircular: false,
                      borderRadius: 16,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            character.displayName,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: labelColor,
                            ),
                          ),
                          if (relation.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 6),
                            Text(
                              relation,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: secondaryLabel,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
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
                          caption: '定位',
                          value: relation.isEmpty ? '未知' : relation,
                          captionWidth: 52,
                        ),
                        const SizedBox(height: 10),
                        SubjectKeyValueRow(
                          caption: '类型',
                          value: character.characterTypeDisplayName,
                          captionWidth: 52,
                        ),
                        const SizedBox(height: 10),
                        SubjectKeyValueRow(
                          caption: '声优',
                          value: actorNames.isEmpty
                              ? '暂无'
                              : actorNames.join('、'),
                          captionWidth: 52,
                        ),
                      ],
                    ),
                  ),
                ),
                if (character.actors.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 18),
                  Text(
                    '声优信息',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: labelColor,
                    ),
                  ),
                  const SizedBox(height: 10),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: <Widget>[
                          for (
                            var i = 0;
                            i < character.actors.length;
                            i++
                          ) ...<Widget>[
                            if (i > 0) const SizedBox(height: 12),
                            _buildActorRow(
                              actor: character.actors[i],
                              labelColor: labelColor,
                              secondaryLabel: secondaryLabel,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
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
                  summary.isEmpty ? '暂无简介' : summary,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    fontWeight: FontWeight.w400,
                    color: summary.isEmpty ? secondaryLabel : labelColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActorRow({
    required SubjectCharacterActor actor,
    required Color labelColor,
    required Color secondaryLabel,
  }) {
    final trimmedName = actor.name.trim();
    final actorName = trimmedName.isEmpty ? '未知声优' : trimmedName;
    final trimmedSummary = actor.shortSummary
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trim();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        TopAlignedAvatarImage(
          imageURL: actor.images?.preferredAvatarURL,
          imageLoader: imageLoader,
          targetDecodeSize: const Size(
            _actorAvatarSize * 1.5,
            _actorAvatarSize * 1.5,
          ),
          size: _actorAvatarSize,
          isCircular: true,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                actorName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: labelColor,
                ),
              ),
              if (trimmedSummary.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  trimmedSummary,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: secondaryLabel),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
