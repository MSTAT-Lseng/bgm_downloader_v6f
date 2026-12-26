// BgmSettings
// Displays the app license and the licenses of shipped third-party projects.

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show SelectableText;

final class _LicenseEntry {
  final String name;
  final String license;
  final String resourceName;

  const _LicenseEntry({
    required this.name,
    required this.license,
    required this.resourceName,
  });
}

final class _LicenseSection {
  final String title;
  final List<_LicenseEntry> entries;

  const _LicenseSection({required this.title, required this.entries});
}

/// Read-only list of the licenses shipped with the Android app.
class OpenSourceLicensesPage extends StatelessWidget {
  const OpenSourceLicensesPage({super.key});

  static const _sections = <_LicenseSection>[
    _LicenseSection(
      title: '本项目',
      entries: [
        _LicenseEntry(
          name: '番剧下载',
          license: 'GNU General Public License v3.0（GPLv3）',
          resourceName: 'GPLv3.txt',
        ),
      ],
    ),
    _LicenseSection(
      title: 'Flutter 与 Dart',
      entries: [
        _LicenseEntry(
          name: 'Flutter SDK',
          license: 'BSD-style license',
          resourceName: 'flutter-BSD.txt',
        ),
        _LicenseEntry(
          name: 'archive 4.8.0',
          license: 'MIT License',
          resourceName: 'archive-MIT.txt',
        ),
        _LicenseEntry(
          name: 'archive bundled components',
          license: 'MIT, BSD-style and public-domain notices',
          resourceName: 'archive-other.txt',
        ),
        _LicenseEntry(
          name: 'charset 2.0.1',
          license: 'Apache License 2.0',
          resourceName: 'charset-Apache2.txt',
        ),
        _LicenseEntry(
          name: 'chewie 1.18.1',
          license: 'MIT License',
          resourceName: 'chewie-MIT.txt',
        ),
        _LicenseEntry(
          name: 'crypto 3.0.8',
          license: 'BSD-style license',
          resourceName: 'crypto-BSD.txt',
        ),
        _LicenseEntry(
          name: 'cryptography 2.9.0',
          license: 'Apache License 2.0',
          resourceName: 'cryptography-Apache2.txt',
        ),
        _LicenseEntry(
          name: 'cupertino_icons 1.0.9',
          license: 'MIT License',
          resourceName: 'cupertino-icons-MIT.txt',
        ),
        _LicenseEntry(
          name: 'cupertino_ui 1.1.8',
          license: 'BSD-style license',
          resourceName: 'cupertino-ui-BSD.txt',
        ),
        _LicenseEntry(
          name: 'dio 5.11.1',
          license: 'MIT License',
          resourceName: 'dio-MIT.txt',
        ),
        _LicenseEntry(
          name: 'flutter_inappwebview 6.1.5',
          license: 'Apache License 2.0',
          resourceName: 'flutter-inappwebview-Apache2.txt',
        ),
        _LicenseEntry(
          name: 'flutter_js 0.8.7',
          license: 'MIT License',
          resourceName: 'flutter-js-MIT.txt',
        ),
        _LicenseEntry(
          name: 'html 0.15.8',
          license: 'MIT License',
          resourceName: 'html-MIT.txt',
        ),
        _LicenseEntry(
          name: 'liquid_glass_widgets 1.32.1',
          license: 'MIT License',
          resourceName: 'liquid-glass-widgets-MIT.txt',
        ),
        _LicenseEntry(
          name: 'liquid_glass_widgets third-party notices',
          license: 'MIT and BSD-style notices',
          resourceName: 'liquid-glass-widgets-third-party.txt',
        ),
        _LicenseEntry(
          name: 'material_ui 1.14.0',
          license: 'BSD-style license',
          resourceName: 'material-ui-BSD.txt',
        ),
        _LicenseEntry(
          name: 'native_synchronization 0.3.1',
          license: 'BSD-style license',
          resourceName: 'native-synchronization-BSD.txt',
        ),
        _LicenseEntry(
          name: 'path_provider 2.1.7',
          license: 'BSD-style license',
          resourceName: 'path-provider-BSD.txt',
        ),
        _LicenseEntry(
          name: 'provider 6.1.6',
          license: 'MIT License',
          resourceName: 'provider-MIT.txt',
        ),
        _LicenseEntry(
          name: 'shared_preferences 2.5.6',
          license: 'BSD-style license',
          resourceName: 'shared-preferences-BSD.txt',
        ),
        _LicenseEntry(
          name: 'video_player 2.14.1',
          license: 'BSD-style license',
          resourceName: 'video-player-BSD.txt',
        ),
        _LicenseEntry(
          name: 'wakelock_plus 1.8.2',
          license: 'BSD 3-Clause License',
          resourceName: 'wakelock-plus-BSD.txt',
        ),
        _LicenseEntry(
          name: 'yaml 3.1.4',
          license: 'MIT License',
          resourceName: 'yaml-MIT.txt',
        ),
      ],
    ),
    _LicenseSection(
      title: '原生 Android 组件',
      entries: [
        _LicenseEntry(
          name: 'AndroidX, Kotlin, Okio, Guava, ReLinker 与 Media3',
          license: 'Apache License 2.0',
          resourceName: 'android-dependencies-Apache2.txt',
        ),
        _LicenseEntry(
          name: 'Protocol Buffers（AndroidX DataStore）',
          license: 'BSD 3-Clause License',
          resourceName: 'protobuf-BSD3.txt',
        ),
        _LicenseEntry(
          name: 'QuickJS',
          license: 'MIT License',
          resourceName: 'quickjs-MIT.txt',
        ),
        _LicenseEntry(
          name: 'fastdev-jsruntimes QuickJS wrapper',
          license: 'MIT License',
          resourceName: 'fastdev-quickjs-MIT.txt',
        ),
        _LicenseEntry(
          name: 'RSVP.js Promise polyfill',
          license: 'MIT License',
          resourceName: 'rsvp-MIT.txt',
        ),
        _LicenseEntry(
          name: 'zlib.js',
          license: 'MIT License',
          resourceName: 'zlib-js-MIT.txt',
        ),
        _LicenseEntry(
          name: 'Chromium T-Rex Runner assets',
          license: 'BSD-style license',
          resourceName: 'chromium-BSD.txt',
        ),
      ],
    ),
    _LicenseSection(
      title: '字体',
      entries: [
        _LicenseEntry(
          name: 'Material Icons font',
          license: 'Creative Commons Attribution 4.0 International',
          resourceName: 'material-icons-CCBY4.txt',
        ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemGroupedBackground.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final systemBlue = CupertinoColors.systemBlue.resolveFrom(context);
    final mediaPadding = MediaQuery.paddingOf(context);

    return GlassScaffold(
      extendBody: false,
      backgroundColor: backgroundColor,
      appBar: GlassAppBar(
        toolbarHeight: 60,
        backgroundColor: backgroundColor,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('开源许可证'),
      ),
      body: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: <Widget>[
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
          for (final section in _sections) ...<Widget>[
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: Text(section.title),
                children: <Widget>[
                  for (final entry in section.entries)
                    GlassListTile(
                      leading: Icon(CupertinoIcons.doc_text, color: systemBlue),
                      title: Text(entry.name),
                      titleStyle: TextStyle(fontSize: 16, color: labelColor),
                      subtitle: Text(
                        entry.license,
                        style: TextStyle(fontSize: 13.5, color: secondaryLabel),
                      ),
                      trailing: GlassListTile.chevron,
                      onTap: () => Navigator.of(context).push(
                        GlassPageRoute<void>(
                          builder: (_) => _LicenseTextPage(entry: entry),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          ],
          SliverToBoxAdapter(child: SizedBox(height: mediaPadding.bottom + 86)),
        ],
      ),
    );
  }
}

class _LicenseTextPage extends StatelessWidget {
  final _LicenseEntry entry;

  const _LicenseTextPage({required this.entry});

  Future<String> _loadText() async {
    try {
      return await rootBundle.loadString(
        'lib/modules/BgmSettings/resources/${entry.resourceName}',
      );
    } on FlutterError {
      return '未找到许可证全文。';
    }
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final mediaPadding = MediaQuery.paddingOf(context);

    return GlassScaffold(
      extendBody: false,
      backgroundColor: backgroundColor,
      appBar: GlassAppBar(
        toolbarHeight: 60,
        backgroundColor: backgroundColor,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(entry.name),
      ),
      body: FutureBuilder<String>(
        future: _loadText(),
        builder: (context, snapshot) {
          final text = snapshot.data ?? '正在加载许可证全文…';
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, mediaPadding.bottom + 24),
            children: <Widget>[
              SelectableText(
                text,
                contextMenuBuilder: GlassEditMenu.adaptiveBuilder,
                magnifierConfiguration:
                    GlassTextMagnifier.adaptiveConfiguration,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 1.4,
                  color: labelColor,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
