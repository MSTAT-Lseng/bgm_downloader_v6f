// BgmSettings
// Basic app information, update check, official website entry, and log settings.
// TODO: Replace the placeholder with the settings UI.

import 'package:material_ui/material_ui.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    // Material supplies the ambient text style. Without it Text falls back to
    // the red monospace error style (48px, w900, yellow double underline).
    return const Material(
      type: MaterialType.transparency,
      child: Center(child: Text('设置')),
    );
  }
}
