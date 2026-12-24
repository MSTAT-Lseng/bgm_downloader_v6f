// BgmSourceModule
// Entry page for the 源 tab: import menu, reorder mode, swipe actions, empty state.
// TODO: Replace the placeholder with the source management UI.

import 'package:material_ui/material_ui.dart';

class SourceManagementPage extends StatelessWidget {
  const SourceManagementPage({super.key});

  @override
  Widget build(BuildContext context) {
    // Material supplies the ambient text style. Without it Text falls back to
    // the red monospace error style (48px, w900, yellow double underline).
    return const Material(
      type: MaterialType.transparency,
      child: Center(child: Text('源')),
    );
  }
}
