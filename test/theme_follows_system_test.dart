// App
// The app must follow the system light/dark setting.

import 'package:bgm_downloader/app/BgmApp.dart';
import 'package:bgm_downloader/app/MainTabShell.dart';
import 'package:bgm_downloader/modules/BgmCalendar/BgmCalendar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget appWithGlassTheme() {
  // Mirrors lib/main.dart so the glass theme is in scope.
  return LiquidGlassWidgets.wrap(
    adaptiveQuality: true,
    respectSystemAccessibility: true,
    brightnessResolver: Theme.maybeBrightnessOf,
    theme: const GlassThemeData(),
    child: const BgmApp(),
  );
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('follows system $brightness', (tester) async {
      SharedPreferences.setMockInitialValues({
        'BgmOnboarding.hasCompletedOnboarding': true,
      });
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpWidget(appWithGlassTheme());
      await tester.pumpAndSettle();

      // Must be below MaterialApp: above it Theme.of returns the fallback
      // theme, not the app's.
      final context = tester.element(find.byType(MainTabShell));
      expect(Theme.of(context).brightness, brightness);
      expect(GlassTheme.brightnessOf(context), brightness);

      final scaffold = tester.widget<GlassScaffold>(find.byType(GlassScaffold));
      final background = scaffold.backgroundColor!;
      final pageStyle = DefaultTextStyle.of(
        tester.element(find.byType(CalendarPage)),
      ).style;
      final textColor = pageStyle.color!;

      // Background and body text must actually flip, and stay readable.
      expect(
        background.computeLuminance() < 0.5,
        brightness == Brightness.dark,
      );
      expect(textColor.computeLuminance() > 0.5, brightness == Brightness.dark);
    });
  }
}
