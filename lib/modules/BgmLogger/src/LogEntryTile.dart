// BgmLogger
// List row displaying a single structured log entry in the log viewer.

import 'package:cupertino_ui/cupertino_ui.dart';

import 'LogEntry.dart';
import 'LogLevel.dart';

/// UI color helpers for [LogLevel].
extension LogLevelPresentation on LogLevel {
  /// Resolves the badge accent color matching the iOS log viewer palette.
  Color resolveBadgeColor(BuildContext context) {
    return switch (this) {
      LogLevel.verbose => CupertinoColors.systemGrey.resolveFrom(context),
      LogLevel.info => CupertinoColors.systemBlue.resolveFrom(context),
      LogLevel.warning => CupertinoColors.systemOrange.resolveFrom(context),
      LogLevel.error => CupertinoColors.systemRed.resolveFrom(context),
    };
  }
}

/// Compact list row summarizing a single [LogEntry].
class LogEntryTile extends StatefulWidget {
  final LogEntry entry;
  final VoidCallback? onTap;
  final bool showSeparator;

  const LogEntryTile({
    super.key,
    required this.entry,
    this.onTap,
    this.showSeparator = true,
  });

  @override
  State<LogEntryTile> createState() => _LogEntryTileState();
}

class _LogEntryTileState extends State<LogEntryTile> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final accent = entry.level.resolveBadgeColor(context);
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final separatorColor = CupertinoColors.systemGrey2.resolveFrom(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final separatorHeight = dpr > 0.0 ? 1.0 / dpr : 0.5;
    final backgroundColor = _isPressed
        ? CupertinoColors.systemFill.resolveFrom(context)
        : const Color(0x00000000);

    return Semantics(
      button: true,
      label:
          '${entry.level.displayName}，模块 ${entry.module}，${entry.compactTimestamp}',
      value: entry.message,
      hint: '查看日志详情',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null
            ? null
            : (_) => setState(() => _isPressed = true),
        onTapUp: widget.onTap == null
            ? null
            : (_) => setState(() => _isPressed = false),
        onTapCancel: widget.onTap == null
            ? null
            : () => setState(() => _isPressed = false),
        onTap: widget.onTap,
        child: ColoredBox(
          color: backgroundColor,
          child: Stack(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: <Widget>[
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 22,
                                  minHeight: 18,
                                ),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 1,
                                    ),
                                    child: Center(
                                      widthFactor: 1.0,
                                      heightFactor: 1.0,
                                      child: Text(
                                        entry.level.shortCode,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  entry.module,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: secondaryLabel,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                entry.compactTimestamp,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w400,
                                  color: tertiaryLabel,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            entry.message,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, color: labelColor),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            entry.location,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: tertiaryLabel,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      CupertinoIcons.chevron_forward,
                      size: 15,
                      color: tertiaryLabel,
                    ),
                  ],
                ),
              ),
              if (widget.showSeparator)
                Positioned(
                  left: 16,
                  right: 0,
                  bottom: 0,
                  height: separatorHeight,
                  child: ColoredBox(color: separatorColor),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
