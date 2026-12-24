// BgmSubjectDetail
// Self-sizing wrapping flow layout view for outlined subject tag chips.

import 'package:cupertino_ui/cupertino_ui.dart';

import 'SubjectModels.dart';

/// Displays subject tags as outlined rounded chips (`<name> <count>`) wrapping
/// across lines.
class SubjectTagFlow extends StatelessWidget {
  static const double horizontalSpacing = 8.0;
  static const double verticalSpacing = 10.0;
  static const double chipCornerRadius = 10.0;
  static const double chipHorizontalPadding = 14.0;
  static const double chipVerticalPadding = 9.0;

  final List<SubjectTag> tags;

  const SubjectTagFlow({super.key, required this.tags});

  @override
  Widget build(BuildContext context) {
    final validTags = tags
        .where((tag) => tag.name.trim().isNotEmpty)
        .toList(growable: false);
    if (validTags.isEmpty) {
      return const SizedBox.shrink();
    }

    final borderColor = CupertinoColors.separator.resolveFrom(context);
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final accentColor = CupertinoTheme.of(context).primaryColor;

    return Wrap(
      spacing: horizontalSpacing,
      runSpacing: verticalSpacing,
      children: <Widget>[
        for (final tag in validTags)
          _TagChip(
            name: tag.name.trim(),
            count: tag.count,
            borderColor: borderColor,
            labelColor: labelColor,
            accentColor: accentColor,
          ),
      ],
    );
  }
}

class _TagChip extends StatelessWidget {
  final String name;
  final int count;
  final Color borderColor;
  final Color labelColor;
  final Color accentColor;

  const _TagChip({
    required this.name,
    required this.count,
    required this.borderColor,
    required this.labelColor,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: count > 0 ? '$name，$count人标记' : name,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SubjectTagFlow.chipCornerRadius),
          border: Border.all(color: borderColor, width: 1),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: SubjectTagFlow.chipHorizontalPadding,
            vertical: SubjectTagFlow.chipVerticalPadding,
          ),
          child: Text.rich(
            TextSpan(
              children: <InlineSpan>[
                TextSpan(
                  text: name,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: labelColor,
                  ),
                ),
                if (count > 0)
                  TextSpan(
                    text: ' $count',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: accentColor,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
