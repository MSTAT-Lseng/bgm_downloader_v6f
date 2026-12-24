// App
// Smoke test for the root tab shell.

import 'package:bgm_downloader/app/BgmApp.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Matches the placeholder text of the page body, not the tab bar labels.
Finder pageText(String text) =>
    find.descendant(of: find.byType(Center), matching: find.text(text));

void main() {
  testWidgets('shows four tabs and switches pages', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(const BgmApp());
    await tester.pumpAndSettle();

    // Tabs are addressed by their stable semantics identifiers; the glass tab
    // bar renders each label twice (unselected layer and selected lens layer),
    // so label text cannot be used to target a tab.
    expect(find.bySemanticsIdentifier('tab_calendar'), findsOneWidget);
    expect(find.bySemanticsIdentifier('tab_favorite'), findsOneWidget);
    expect(find.bySemanticsIdentifier('tab_source'), findsOneWidget);
    expect(find.bySemanticsIdentifier('tab_settings'), findsOneWidget);
    expect(pageText('日历'), findsOneWidget);

    // The placeholder must use the theme's body style, not the red monospace
    // fallback that Text falls back to without a Material ancestor.
    final style = DefaultTextStyle.of(tester.element(pageText('日历'))).style;
    expect(style.decoration, TextDecoration.none);
    expect(style.fontSize, 14.0);
    expect(style.fontWeight, FontWeight.w400);

    // Tab labels must not inherit the fallback error style either.
    for (final label in <String>['日历', '收藏', '源', '设置']) {
      for (final element in find.text(label).evaluate()) {
        expect(
          DefaultTextStyle.of(element).style.decoration,
          TextDecoration.none,
          reason: 'tab label "$label" must not be underlined',
        );
      }
    }

    await tester.tap(find.bySemanticsIdentifier('tab_settings'));
    await tester.pumpAndSettle();

    expect(pageText('设置'), findsOneWidget);
    expect(pageText('日历'), findsNothing);

    semantics.dispose();
  });
}
