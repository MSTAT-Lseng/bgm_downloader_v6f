// App
// Application root: theme, localization, and the root navigator.
// TODO: Add localization and the launch-time update check.

import 'package:material_ui/material_ui.dart';

import 'MainTabShell.dart';

class BgmApp extends StatelessWidget {
  const BgmApp({super.key});

  @override
  Widget build(BuildContext context) {
    // themeMode defaults to ThemeMode.system, but without an explicit darkTheme
    // MaterialApp keeps using the light theme even when the system is dark.
    return MaterialApp(
      title: '番剧下载',
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      builder: (context, child) {
        final baseStyle =
            Theme.of(context).textTheme.bodyMedium ??
            const TextStyle(decoration: TextDecoration.none);
        return DefaultTextStyle(
          style: baseStyle.copyWith(decoration: TextDecoration.none),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const MainTabShell(),
    );
  }
}
