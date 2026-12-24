// BgmFavorite
// Entry page for the favorites tab, displaying a filterable single-column list
// of locally stored favorites with asynchronous metadata loading.
// TODO: Replace the placeholder with the favorites UI.

import 'package:material_ui/material_ui.dart';

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    // Material supplies the ambient text style. Without it Text falls back to
    // the red monospace error style (48px, w900, yellow double underline).
    return const Material(
      type: MaterialType.transparency,
      child: Center(child: Text('收藏')),
    );
  }
}
