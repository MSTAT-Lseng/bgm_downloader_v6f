// BgmSettings
// Persisted preference for the launch-time automatic update check.

import 'package:shared_preferences/shared_preferences.dart';

class AppUpdatePreferences {
  static const shared = AppUpdatePreferences();
  static const _key = 'BgmSettings.autoCheckUpdate';

  const AppUpdatePreferences();

  Future<bool> get isAutoCheckEnabled async {
    final preferences = await SharedPreferences.getInstance();
    final value = preferences.get(_key);
    return value is bool ? value : true;
  }

  Future<void> setAutoCheckEnabled(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    try {
      if (!await preferences.setBool(_key, enabled)) {
        throw StateError('Could not save the auto-check preference');
      }
    } catch (_) {
      // SharedPreferences updates its cache even when the platform write fails.
      await preferences.reload();
      rethrow;
    }
  }
}
