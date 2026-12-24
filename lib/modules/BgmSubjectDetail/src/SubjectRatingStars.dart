// BgmSubjectDetail
// Five-star rating bar converting a 0-10 Bangumi score into full, half, and empty stars.

import 'package:cupertino_ui/cupertino_ui.dart';

/// Renders five solid-silhouette stars (full, half-filled, or muted empty) for
/// a 0-10 Bangumi score.
class SubjectRatingStars extends StatelessWidget {
  static const int starCount = 5;
  static const double starSize = 13.5;
  static const double starSpacing = 2.0;

  final double? score;

  const SubjectRatingStars({super.key, this.score});

  @override
  Widget build(BuildContext context) {
    final rawScore = score;
    final halfSteps = (rawScore != null && rawScore > 0)
        ? rawScore.clamp(0.0, 10.0).round()
        : 0;
    final activeColor = CupertinoTheme.of(context).primaryColor;
    final emptyColor = CupertinoColors.systemGrey4.resolveFrom(context);

    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var index = 0; index < starCount; index++) ...<Widget>[
            if (index > 0) const SizedBox(width: starSpacing),
            _StarItem(
              fillFraction: _fillFractionForStar(halfSteps, index),
              activeColor: activeColor,
              emptyColor: emptyColor,
            ),
          ],
        ],
      ),
    );
  }

  static double _fillFractionForStar(int halfSteps, int index) {
    final threshold = (index + 1) * 2;
    if (halfSteps >= threshold) {
      return 1.0;
    }
    if (halfSteps == threshold - 1) {
      return 0.5;
    }
    return 0.0;
  }
}

class _StarItem extends StatelessWidget {
  final double fillFraction;
  final Color activeColor;
  final Color emptyColor;

  const _StarItem({
    required this.fillFraction,
    required this.activeColor,
    required this.emptyColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: SubjectRatingStars.starSize,
      height: SubjectRatingStars.starSize,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Icon(
            CupertinoIcons.star_fill,
            size: SubjectRatingStars.starSize,
            color: emptyColor,
          ),
          if (fillFraction > 0)
            ClipRect(
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: fillFraction.clamp(0.0, 1.0),
                child: Icon(
                  CupertinoIcons.star_fill,
                  size: SubjectRatingStars.starSize,
                  color: activeColor,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
