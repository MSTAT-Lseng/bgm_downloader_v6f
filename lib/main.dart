// BgmDownloader
// App entry point.

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'app/BgmApp.dart';
import 'app/SystemProxy.dart';
import 'modules/BgmCore/BgmCore.dart';
import 'modules/BgmLogger/BgmLogger.dart';
import 'modules/BgmSettings/BgmSettings.dart';
import 'modules/BgmURLRewrite/BgmURLRewrite.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BgmLogger.prepareStorage();
  await AppUpdatePreferences.shared.prepare();
  try {
    await PlaybackPreferences.shared.prepare();
  } catch (error) {
    BgmLogger.shared.w('Cannot load playback preferences', error: error);
  }
  await URLRewriteStore.shared.prepare();
  URLRewriteCenter.install(URLRewriteStore.shared);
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
