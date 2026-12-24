// BgmDownloader
// App entry point.
// TODO: Prepare log storage and install the URL rewrite hook before runApp.

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'app/BgmApp.dart';
import 'app/SystemProxy.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemProxyManager.install();
  await LiquidGlassWidgets.initialize();
  runApp(
    LiquidGlassWidgets.wrap(
      adaptiveQuality: true,
      respectSystemAccessibility: true,
      brightnessResolver: Theme.maybeBrightnessOf,
      theme: const GlassThemeData(),
      child: const BgmApp(),
    ),
  );
}
