// BgmSubjectDetail
// Episode grid section with conditional chapter-type filter chips for the
// overview tab.

import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import 'SubjectEpisodeModels.dart';

/// Loading and presentation state for [SubjectEpisodeSection].
sealed class SubjectEpisodeSectionState {
  const SubjectEpisodeSectionState();

  const factory SubjectEpisodeSectionState.loading() = _EpisodeSectionLoading;

  const factory SubjectEpisodeSectionState.loaded({
    required List<SubjectEpisode> episodes,
    required int total,
    required bool hasMore,
    required bool isLoadingMore,
  }) = _EpisodeSectionLoaded;

  const factory SubjectEpisodeSectionState.failed(String message) =
      _EpisodeSectionFailed;
}

final class _EpisodeSectionLoading extends SubjectEpisodeSectionState {
  const _EpisodeSectionLoading();
}

final class _EpisodeSectionLoaded extends SubjectEpisodeSectionState {
  final List<SubjectEpisode> episodes;
  final int total;
  final bool hasMore;
  final bool isLoadingMore;

  const _EpisodeSectionLoaded({
    required this.episodes,
    required this.total,
    required this.hasMore,
    required this.isLoadingMore,
  });
}

final class _EpisodeSectionFailed extends SubjectEpisodeSectionState {
  final String message;

  const _EpisodeSectionFailed(this.message);
}

/// Overview section displaying episodes from `GET /v0/episodes` as a
/// selectable number grid.
class SubjectEpisodeSection extends StatefulWidget {
  final SubjectEpisodeSectionState state;
  final ValueChanged<SubjectEpisode>? onSelectEpisode;
  final VoidCallback? onRetryTapped;
  final VoidCallback? onLoadMoreTapped;
  final DateTime Function()? dateProvider;

  const SubjectEpisodeSection({
    super.key,
    required this.state,
    this.onSelectEpisode,
    this.onRetryTapped,
    this.onLoadMoreTapped,
    this.dateProvider,
  });

  @override
  State<SubjectEpisodeSection> createState() => _SubjectEpisodeSectionState();
}

class _SubjectEpisodeSectionState extends State<SubjectEpisodeSection> {
  int? _selectedRawType;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final accentColor = CupertinoTheme.of(context).primaryColor;

    String? countText;
    Widget body;

    switch (state) {
      case _EpisodeSectionLoading():
        body = const SizedBox(
          height: 64,
          child: Center(child: CupertinoActivityIndicator(radius: 10)),
        );

      case _EpisodeSectionFailed(:final message):
        body = Column(
          children: <Widget>[
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: secondaryLabel),
            ),
            const SizedBox(height: 10),
            _TintedActionButton(
              label: '重试',
              color: accentColor,
              onPressed: widget.onRetryTapped,
            ),
          ],
        );

      case _EpisodeSectionLoaded(
        :final episodes,
        :final total,
        :final hasMore,
        :final isLoadingMore,
      ):
        if (episodes.isEmpty) {
          body = Text(
            '暂无剧集信息',
            style: TextStyle(fontSize: 14.5, color: secondaryLabel),
          );
        } else {
          countText = (hasMore && total > episodes.length)
              ? '已加载 ${episodes.length} / $total'
              : '共 ${math.max(total, episodes.length)} 集';

          final countsByType = <int, int>{};
          for (final episode in episodes) {
            countsByType[episode.type] = (countsByType[episode.type] ?? 0) + 1;
          }

          final orderedKnownTypes = SubjectEpisodeType.values
              .map((type) => type.rawValue)
              .where(countsByType.containsKey)
              .toList();
          final knownSet = orderedKnownTypes.toSet();
          final unknownTypes =
              countsByType.keys
                  .where((type) => !knownSet.contains(type))
                  .toList()
                ..sort();
          final availableRawTypes = <int>[
            ...orderedKnownTypes,
            ...unknownTypes,
          ];

          final selectedRawType = _resolveSelectedType(availableRawTypes);
          final showFilterChips = availableRawTypes.length > 1;
          final filteredEpisodes = showFilterChips
              ? episodes
                    .where((episode) => episode.type == selectedRawType)
                    .toList(growable: false)
              : episodes;
          final referenceDate = widget.dateProvider?.call() ?? DateTime.now();

          body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (showFilterChips) ...<Widget>[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (var i = 0; i < availableRawTypes.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        _TypeFilterChip(
                          title:
                              '${SubjectEpisodeType.fromRawValue(availableRawTypes[i])?.shortTitle ?? '其他'} '
                              '${countsByType[availableRawTypes[i]] ?? 0}',
                          selected: availableRawTypes[i] == selectedRawType,
                          accentColor: accentColor,
                          onTap: () {
                            if (_selectedRawType == availableRawTypes[i]) {
                              return;
                            }
                            setState(
                              () => _selectedRawType = availableRawTypes[i],
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (filteredEpisodes.isNotEmpty)
                _EpisodeGrid(
                  episodes: filteredEpisodes,
                  referenceDate: referenceDate,
                  onSelectEpisode: widget.onSelectEpisode,
                ),
              if (hasMore) ...<Widget>[
                const SizedBox(height: 16),
                Center(
                  child: _TintedActionButton(
                    label: isLoadingMore ? '加载中…' : '加载更多',
                    color: accentColor,
                    isLoading: isLoadingMore,
                    onPressed: isLoadingMore ? null : widget.onLoadMoreTapped,
                  ),
                ),
              ],
            ],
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
                '剧集信息',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w500,
                  color: labelColor,
                ),
              ),
            ),
            if (countText != null)
              Text(
                countText,
                style: TextStyle(
                  fontSize: 13,
                  color: secondaryLabel,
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

  int? _resolveSelectedType(List<int> availableRawTypes) {
    final current = _selectedRawType;
    if (current != null && availableRawTypes.contains(current)) {
      return current;
    }
    if (availableRawTypes.contains(SubjectEpisodeType.mainStory.rawValue)) {
      return SubjectEpisodeType.mainStory.rawValue;
    }
    return availableRawTypes.isEmpty ? null : availableRawTypes.first;
  }
}

class _TypeFilterChip extends StatelessWidget {
  final String title;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  const _TypeFilterChip({
    required this.title,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final separatorColor = CupertinoColors.separator.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);

    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? accentColor.withValues(alpha: 0.14)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? accentColor.withValues(alpha: 0.35)
                  : separatorColor,
              width: 1,
            ),
          ),
          child: Text(
            title,
            maxLines: 1,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? accentColor : secondaryLabel,
            ),
          ),
        ),
      ),
    );
  }
}

class _TintedActionButton extends StatelessWidget {
  final String label;
  final Color color;
  final bool isLoading;
  final VoidCallback? onPressed;

  const _TintedActionButton({
    required this.label,
    required this.color,
    this.isLoading = false,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (isLoading) ...<Widget>[
              CupertinoActivityIndicator(radius: 7, color: color),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EpisodeGrid extends StatelessWidget {
  static const double horizontalSpacing = 6.0;
  static const double verticalSpacing = 6.0;
  static const double minCellWidth = 42.0;
  static const double cellHeight = 34.0;
  static const int minColumns = 5;

  final List<SubjectEpisode> episodes;
  final DateTime referenceDate;
  final ValueChanged<SubjectEpisode>? onSelectEpisode;

  const _EpisodeGrid({
    required this.episodes,
    required this.referenceDate,
    this.onSelectEpisode,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width <= 0 || episodes.isEmpty) {
          return const SizedBox.shrink();
        }
        final columns = math.max(
          minColumns,
          ((width + horizontalSpacing) / (minCellWidth + horizontalSpacing))
              .floor(),
        );
        final cellWidth = (width - (columns - 1) * horizontalSpacing) / columns;

        return Wrap(
          spacing: horizontalSpacing,
          runSpacing: verticalSpacing,
          children: <Widget>[
            for (final episode in episodes)
              SizedBox(
                width: cellWidth,
                height: cellHeight,
                child: _EpisodeTile(
                  episode: episode,
                  airStatus: episode.airStatus(relativeTo: referenceDate),
                  onTap: onSelectEpisode == null
                      ? null
                      : () => onSelectEpisode!(episode),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _EpisodeTile extends StatefulWidget {
  final SubjectEpisode episode;
  final SubjectEpisodeAirStatus airStatus;
  final VoidCallback? onTap;

  const _EpisodeTile({
    required this.episode,
    required this.airStatus,
    this.onTap,
  });

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    final normalAlpha = isDark ? 0.24 : 0.16;
    final pressedAlpha = isDark ? 0.36 : 0.28;
    final borderAlpha = isDark ? 0.45 : 0.35;

    final Color backgroundColor;
    final Color borderColor;
    final Color textColor;
    final String statusText;

    switch (widget.airStatus) {
      case SubjectEpisodeAirStatus.aired:
        final blue = CupertinoColors.systemBlue.resolveFrom(context);
        backgroundColor = blue.withValues(
          alpha: _isPressed ? pressedAlpha : normalAlpha,
        );
        borderColor = blue.withValues(alpha: borderAlpha);
        textColor = blue;
        statusText = '已放送';

      case SubjectEpisodeAirStatus.airingToday:
        final green = CupertinoColors.systemGreen.resolveFrom(context);
        backgroundColor = green.withValues(
          alpha: _isPressed ? pressedAlpha : normalAlpha,
        );
        borderColor = green.withValues(alpha: borderAlpha);
        textColor = green;
        statusText = '今日放送';

      case SubjectEpisodeAirStatus.upcoming:
        backgroundColor = _isPressed
            ? CupertinoColors.systemFill.resolveFrom(context)
            : CupertinoColors.secondarySystemFill.resolveFrom(context);
        borderColor = CupertinoColors.separator.resolveFrom(context);
        textColor = CupertinoColors.secondaryLabel.resolveFrom(context);
        statusText = '尚未放送';
    }

    final title = widget.episode.displayTitle;
    final semanticLabel = title.isEmpty
        ? '${widget.episode.episodeLabel}，$statusText'
        : '${widget.episode.episodeLabel}，$title，$statusText';
    final numberText = widget.episode.displayNumber;

    return Semantics(
      button: true,
      label: semanticLabel,
      hint: '点击查看该集详情',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        onTap: widget.onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor, width: 0.5),
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  numberText.isEmpty ? '-' : numberText,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
