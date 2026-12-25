// BgmSourceModule
// Single-column source row with icon, metadata, capability badges, and enable switch.

import 'dart:async';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'SourceIconLoader.dart';
import 'SourceModuleModels.dart';
import 'SourceModuleStore.dart';

/// List row displaying an installed search source with its icon,
/// developer/version subtitle, optional description, capability pills,
/// and an enable/disable switch (or reorder handle in reorder mode).
class SourceModuleTile extends StatefulWidget {
  final InstalledSourceRecord record;
  final SourceModuleStore store;
  final SourceIconLoader? iconLoader;
  final bool isReordering;
  final ValueChanged<bool>? onToggleEnabled;
  final VoidCallback? onTap;

  const SourceModuleTile({
    super.key,
    required this.record,
    required this.store,
    this.iconLoader,
    this.isReordering = false,
    this.onToggleEnabled,
    this.onTap,
  });

  @override
  State<SourceModuleTile> createState() => _SourceModuleTileState();
}

class _SourceModuleTileState extends State<SourceModuleTile> {
  late SourceIconLoader _iconLoader;
  Uint8List? _iconBytes;
  String? _loadedKey;

  String get _recordKey =>
      '${widget.record.packageName}:${widget.record.versionCode}:${widget.record.updatedAt.millisecondsSinceEpoch}';

  @override
  void initState() {
    super.initState();
    _iconLoader = widget.iconLoader ?? SourceIconLoader.shared;
    _syncIcon();
  }

  @override
  void didUpdateWidget(SourceModuleTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _iconLoader = widget.iconLoader ?? SourceIconLoader.shared;
    if (_recordKey != _loadedKey ||
        !identical(oldWidget.store, widget.store) ||
        !identical(oldWidget.iconLoader, widget.iconLoader)) {
      _syncIcon();
    }
  }

  void _syncIcon() {
    final key = _recordKey;
    _loadedKey = key;
    final cached = _iconLoader.cachedBytes(widget.record);
    _iconBytes = cached;
    if (cached != null) return;

    unawaited(() async {
      final loaded = await _iconLoader.loadIcon(widget.record, widget.store);
      if (!mounted || _loadedKey != key || loaded == null) return;
      setState(() => _iconBytes = loaded);
    }());
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final systemBlue = CupertinoColors.systemBlue.resolveFrom(context);
    final systemOrange = CupertinoColors.systemOrange.resolveFrom(context);
    final systemRed = CupertinoColors.systemRed.resolveFrom(context);
    final iconBg = CupertinoColors.secondarySystemBackground.resolveFrom(
      context,
    );
    final dimmedOpacity = record.isEnabled ? 1.0 : 0.55;
    final trimmedDesc = record.description.trim();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.isReordering ? null : widget.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Opacity(
              opacity: dimmedOpacity,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: ColoredBox(
                    color: iconBg,
                    child: _iconBytes != null
                        ? Image.memory(
                            _iconBytes!,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => Center(
                              child: Icon(
                                CupertinoIcons.cube_box_fill,
                                size: 22,
                                color: systemBlue,
                              ),
                            ),
                          )
                        : Center(
                            child: Icon(
                              CupertinoIcons.cube_box_fill,
                              size: 22,
                              color: systemBlue,
                            ),
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Opacity(
                opacity: dimmedOpacity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      record.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: labelColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${record.developer} · v${record.versionName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: secondaryLabel),
                    ),
                    if (trimmedDesc.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        trimmedDesc,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: tertiaryLabel),
                      ),
                    ],
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: <Widget>[
                        for (final title in record.capabilities.badgeTitles)
                          _CapabilityBadge(
                            text: title,
                            color: title == 'Cookie 验证'
                                ? systemOrange
                                : (record.capabilities.supportsNativeSearch
                                      ? systemBlue
                                      : secondaryLabel),
                          ),
                        if (!record.isCompatible())
                          _CapabilityBadge(text: '解析器不兼容', color: systemRed),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            if (widget.isReordering)
              Icon(
                CupertinoIcons.line_horizontal_3,
                size: 20,
                color: tertiaryLabel,
              )
            else
              Semantics(
                label: '${record.name} 启用开关',
                child: GlassSwitch(
                  value: record.isEnabled,
                  onChanged: widget.onToggleEnabled,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CapabilityBadge extends StatelessWidget {
  final String text;
  final Color color;

  const _CapabilityBadge({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
      ),
    );
  }
}
