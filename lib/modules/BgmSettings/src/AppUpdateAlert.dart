// BgmSettings
// Shared dialog builders for app-update results.

import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../BgmLogger/BgmLogger.dart';
import 'AppUpdateManifest.dart';

abstract final class AppUpdateAlert {
  static Future<void> simple(
    BuildContext context, {
    required String title,
    required String message,
  }) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    await GlassDialog.show<void>(
      context: context,
      title: title,
      message: message,
      actions: [
        GlassDialogAction(
          label: '好',
          isPrimary: true,
          onPressed: () => navigator.pop(),
        ),
      ],
    );
  }

  static Future<void> updateAvailable(
    BuildContext context,
    AppUpdateManifest manifest, {
    required Future<bool> Function(Uri)? onOpenExternalURL,
  }) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final confirmed = await GlassDialog.show<bool>(
      context: context,
      title: '发现新版本 ${manifest.version}',
      message: message(manifest),
      actions: [
        GlassDialogAction(label: '稍后', onPressed: () => navigator.pop(false)),
        GlassDialogAction(
          label: '立即更新',
          isPrimary: true,
          onPressed: () => navigator.pop(true),
        ),
      ],
    );
    if (confirmed != true) return;

    var opened = false;
    try {
      opened = await onOpenExternalURL?.call(manifest.downloadURL) ?? false;
    } on Exception catch (error) {
      BgmLogger.module('BgmSettings')
          .w('Failed to open update URL', error: error);
    }
    if (!opened && context.mounted) {
      await simple(context, title: '无法打开下载链接', message: '请稍后重试。');
    }
  }

  static String message(AppUpdateManifest manifest) {
    final lines = [
      ?manifest.releaseNotes,
      if (manifest.build != null) '新版本构建号：${manifest.build}',
    ];
    return lines.isEmpty ? '服务器上发布了新版本，是否前往下载？' : lines.join('\n\n');
  }
}
