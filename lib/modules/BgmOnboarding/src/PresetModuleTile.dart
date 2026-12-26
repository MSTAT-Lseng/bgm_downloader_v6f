// BgmOnboarding
// Selectable recommended source row.

import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'PresetModuleIconLoader.dart';
import 'PresetModuleModels.dart';

class PresetModuleTile extends StatelessWidget {
  final PresetModuleItem item;
  final PresetModuleChannel channel;
  final InstalledPresetModuleInfo? installed;
  final bool selected;
  final VoidCallback onToggle;

  const PresetModuleTile({
    super.key,
    required this.item,
    required this.channel,
    required this.installed,
    required this.selected,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final state = item.installState(installed);
    final enabled = state.isSelectable;
    final blue = CupertinoColors.systemBlue.resolveFrom(context);
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    final description = item.description.trim();
    final update = state == PresetModuleInstallState.updateAvailable;
    final version = update
        ? 'v${installed!.versionName} → v${item.versionName}'
        : 'v${item.versionName}';
    final beta = channel == PresetModuleChannel.beta;
    final versionLabel = update
        ? '当前版本 ${installed!.versionName}，可更新至 ${item.versionName}'
        : '版本 ${item.versionName}';

    return Semantics(
      excludeSemantics: true,
      button: enabled,
      enabled: enabled,
      selected: enabled && selected,
      label:
          '${item.name}，$versionLabel${beta ? '，测试版' : ''}${enabled ? '' : '，已安装最新版本'}',
      onTap: enabled ? onToggle : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.52,
        child: GlassListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
          onTap: enabled ? onToggle : null,
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              Icon(
                !enabled || selected
                    ? CupertinoIcons.checkmark_circle_fill
                    : CupertinoIcons.circle,
                size: 24,
                color: enabled && selected
                    ? blue
                    : CupertinoColors.tertiaryLabel.resolveFrom(context),
              ),
              _ModuleIcon(url: item.resolvedIconURL),
            ],
          ),
          title: Wrap(
            spacing: 6,
            runSpacing: 3,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(version, style: TextStyle(fontSize: 12, color: secondary)),
              if (beta)
                _badge(
                  '测试版',
                  CupertinoColors.systemOrange.resolveFrom(context),
                ),
              if (update) _badge('可更新', blue),
              if (!enabled) _badge('已是最新', secondary),
            ],
          ),
          subtitle: description.isEmpty
              ? null
              : Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: secondary),
                ),
        ),
      ),
    );
  }

  Widget _badge(String label, Color color) {
    return Container(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _ModuleIcon extends StatefulWidget {
  final Uri? url;

  _ModuleIcon({required this.url}) : super(key: ValueKey(url));

  @override
  State<_ModuleIcon> createState() => _ModuleIconState();
}

class _ModuleIconState extends State<_ModuleIcon> {
  // Keyed by URL so selection changes don't restart failed requests.
  late final _request = PresetModuleIconLoader.shared.loadIcon(widget.url!);

  @override
  Widget build(BuildContext context) {
    final source = widget.url;
    final placeholder = Icon(
      CupertinoIcons.cube_box_fill,
      size: 20,
      color: CupertinoColors.systemBlue.resolveFrom(context),
    );
    return Container(
      width: 40,
      height: 40,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
        borderRadius: BorderRadius.circular(9),
      ),
      child: source == null
          ? placeholder
          : FutureBuilder<Uint8List?>(
              future: _request,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes == null) return placeholder;
                return Image.memory(
                  bytes,
                  cacheWidth: (40 * MediaQuery.devicePixelRatioOf(context))
                      .ceil(),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) {
                    PresetModuleIconLoader.shared.discard(source, _request);
                    return placeholder;
                  },
                );
              },
            ),
    );
  }
}
