// BgmSubjectDetail
// Section views for the Wiki and statistics tabs, plus shared row components.

import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import 'SubjectModels.dart';

/// Vertical section container with a consistent header, used across detail tabs.
class SubjectDetailSection extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const SubjectDetailSection({
    super.key,
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w500,
            color: CupertinoColors.label.resolveFrom(context),
          ),
        ),
        for (final child in children) ...<Widget>[
          const SizedBox(height: 12),
          child,
        ],
      ],
    );
  }
}

/// Caption/value row whose value wraps onto multiple lines.
class SubjectKeyValueRow extends StatelessWidget {
  final String caption;
  final String value;
  final double captionWidth;

  const SubjectKeyValueRow({
    super.key,
    required this.caption,
    required this.value,
    this.captionWidth = 76.0,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$caption：$value',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: captionWidth,
            child: Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: CupertinoColors.label.resolveFrom(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Caption / proportional bar / count row for collection statistics.
class SubjectCountRow extends StatelessWidget {
  final String caption;
  final int count;
  final int maxCount;

  const SubjectCountRow({
    super.key,
    required this.caption,
    required this.count,
    required this.maxCount,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = maxCount > 0 ? (count / maxCount).clamp(0.0, 1.0) : 0.0;
    final trackColor = CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final fillColor = CupertinoTheme.of(context).primaryColor;

    return Semantics(
      label: '$caption，$count',
      excludeSemantics: true,
      child: SizedBox(
        height: 24,
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 44,
              child: Text(
                caption,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: ColoredBox(
                  color: trackColor,
                  child: SizedBox(
                    height: 6,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: ratio,
                        child: ColoredBox(color: fillColor),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 52,
              child: Text(
                '$count',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: CupertinoColors.label.resolveFrom(context),
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Wiki infobox rendered as key/value rows in the Wiki tab.
class SubjectWikiInfo extends StatelessWidget {
  final List<SubjectInfoboxEntry> infobox;

  const SubjectWikiInfo({super.key, required this.infobox});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (final entry in infobox) {
      final key = entry.key.trim();
      if (key.isEmpty) {
        continue;
      }
      final value = _displayValue(entry.value);
      if (value.isEmpty) {
        continue;
      }
      rows.add(SubjectKeyValueRow(caption: key, value: value));
    }

    return SubjectDetailSection(
      title: 'Wiki 信息',
      children: rows.isEmpty
          ? <Widget>[
              Text(
                '暂无 Wiki 信息',
                style: TextStyle(
                  fontSize: 14,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ]
          : rows,
    );
  }

  static String _displayValue(SubjectInfoboxValue value) {
    return switch (value) {
      SubjectInfoboxStringValue(:final value) => value.trim(),
      SubjectInfoboxKeyValuesValue(:final items) =>
        items
            .map((item) {
              final key = item.key.trim();
              final text = item.value.trim();
              if (text.isEmpty) {
                return '';
              }
              return key.isEmpty ? text : '$key：$text';
            })
            .where((line) => line.isNotEmpty)
            .join('、'),
      SubjectInfoboxValuesValue(:final items) =>
        items
            .map((item) => item.value.trim())
            .where((line) => line.isNotEmpty)
            .join('、'),
    };
  }
}

/// Rating distribution rendered as a vertical bar chart with yellow bars.
class SubjectRatingDistribution extends StatelessWidget {
  final SubjectRating? rating;

  const SubjectRatingDistribution({super.key, required this.rating});

  @override
  Widget build(BuildContext context) {
    final data = rating;
    if (data == null) {
      return const SubjectDetailSection(title: '评分分布', children: <Widget>[]);
    }

    var maxCount = 0;
    for (var score = 1; score <= 10; score++) {
      maxCount = math.max(maxCount, data.count['$score'] ?? 0);
    }
    final rankText = data.rank > 0 ? ' · 排名 #${data.rank}' : '';

    return SubjectDetailSection(
      title: '评分分布',
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            for (var score = 1; score <= 10; score++)
              Expanded(
                child: _RatingBar(
                  score: score,
                  count: data.count['$score'] ?? 0,
                  maxCount: maxCount,
                ),
              ),
          ],
        ),
        Text(
          '共 ${data.total} 人评分$rankText',
          style: TextStyle(
            fontSize: 13,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
      ],
    );
  }
}

class _RatingBar extends StatelessWidget {
  static const double maxBarHeight = 120.0;
  static const double barWidth = 22.0;

  final int score;
  final int count;
  final int maxCount;

  const _RatingBar({
    required this.score,
    required this.count,
    required this.maxCount,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = maxCount > 0 ? (count / maxCount).clamp(0.0, 1.0) : 0.0;
    final fillHeight = maxBarHeight * ratio;
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);

    return Semantics(
      label: '$score 分，$count 人',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: maxBarHeight + 18,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: <Widget>[
                Container(
                  width: barWidth,
                  height: maxBarHeight,
                  decoration: BoxDecoration(
                    color: CupertinoColors.tertiarySystemFill.resolveFrom(
                      context,
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  alignment: Alignment.bottomCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      width: barWidth,
                      height: fillHeight,
                      color: CupertinoColors.systemYellow.resolveFrom(context),
                    ),
                  ),
                ),
                Positioned(
                  bottom: fillHeight + 4,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$count',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: secondaryLabel,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$score',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: secondaryLabel,
            ),
          ),
        ],
      ),
    );
  }
}

/// Site-wide collection counts shown in the statistics tab.
class SubjectCollectionStats extends StatelessWidget {
  final SubjectCollection? collection;

  const SubjectCollectionStats({super.key, required this.collection});

  @override
  Widget build(BuildContext context) {
    final data = collection;
    if (data == null) {
      return const SubjectDetailSection(title: '收藏统计', children: <Widget>[]);
    }

    final rows = <(String, int)>[
      ('想看', data.wish),
      ('看过', data.collect),
      ('在看', data.doing),
      ('搁置', data.onHold),
      ('弃坑', data.dropped),
    ];
    final maxCount = rows.fold<int>(0, (max, item) => math.max(max, item.$2));

    return SubjectDetailSection(
      title: '收藏统计',
      children: <Widget>[
        Column(
          children: <Widget>[
            for (var i = 0; i < rows.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: 10),
              SubjectCountRow(
                caption: rows[i].$1,
                count: rows[i].$2,
                maxCount: maxCount,
              ),
            ],
          ],
        ),
        Text(
          '来自 Bangumi 的全站统计',
          style: TextStyle(
            fontSize: 12,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
      ],
    );
  }
}
