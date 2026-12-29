// BgmSettings
// Launch-time automatic update check driven by the "自动检查更新" switch.

import 'package:flutter/widgets.dart';

import '../../BgmLogger/BgmLogger.dart';
import 'AppUpdateAlert.dart';
import 'AppUpdateClient.dart';
import 'AppUpdateManifest.dart';
import 'AppUpdatePreferences.dart';

class AppUpdateAutoChecker {
  static final _logger = BgmLogger.module('BgmSettings');

  final AppUpdateClient client;
  final AppUpdatePreferences preferences;
  final Future<bool> Function(Uri) onOpenExternalURL;

  AppUpdateAutoChecker({
    required this.client,
    required this.onOpenExternalURL,
    AppUpdatePreferences? preferences,
  }) : preferences = preferences ?? AppUpdatePreferences.shared;

  /// Called once by the root shell. Only a newer release needs user attention.
  Future<void> checkOnLaunch(BuildContext context) async {
    try {
      if (!await preferences.isAutoCheckEnabled) return;
      final installed = await InstalledAppVersion.read();
      final version = installed.version;
      if (version == null || !context.mounted) return;
      final result = await client.checkForUpdate(
        currentVersion: version,
        currentBuild: installed.build,
      );
      if (!result.updateAvailable || !context.mounted) return;
      await AppUpdateAlert.updateAvailable(
        context,
        result.manifest,
        onOpenExternalURL: onOpenExternalURL,
      );
    } on Exception catch (error) {
      _logger.w('Launch update check failed', error: error);
    }
  }
}
