// App
// Application root: theme, localization, and the root navigator.

// The SDK Cupertino delegate is deprecated in favour of the `cupertino_ui`
// one, but it is the only one that provides the SDK CupertinoLocalizations
// type that `liquid_glass_widgets` looks up.
// ignore_for_file: deprecated_member_use
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalCupertinoLocalizations, GlobalWidgetsLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart' as cupertino_ui;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../modules/BgmSourceParser/BgmSourceParser.dart';
import 'MainTabShell.dart';

class BgmApp extends StatelessWidget {
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  const BgmApp({super.key});

  @override
  Widget build(BuildContext context) {
    SourceHeadlessWebViewHost.navigatorKey = navigatorKey;
    // themeMode defaults to ThemeMode.system, but without an explicit darkTheme
    // MaterialApp keeps using the light theme even when the system is dark.
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: '番剧下载',
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      // `material_ui` and `cupertino_ui` ship their own localization types,
      // while `liquid_glass_widgets` builds on the SDK ones from
      // `package:flutter/cupertino.dart`. The long-press edit menu of
      // GlassSearchBar (GlassEditMenu) reads the SDK CupertinoLocalizations,
      // which MaterialApp does not provide, so the SDK delegates are added
      // here. MaterialApp puts these before its own defaults.
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        cupertino_ui.GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const <Locale>[Locale('zh', 'CN'), Locale('en', 'US')],
      builder: (context, child) {
        final theme = Theme.of(context);
        final baseStyle =
            theme.textTheme.bodyMedium ??
            const TextStyle(decoration: TextDecoration.none);
        final overlayStyle = theme.brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: DefaultTextStyle(
            style: baseStyle.copyWith(decoration: TextDecoration.none),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: const MainTabShell(),
    );
  }
}
