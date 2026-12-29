// BgmSettings
// Persisted preferences for launch-time update checks.

import 'package:shared_preferences/shared_preferences.dart';

/// Stores independent preferences for app and source module updates.
class AppUpdatePreferences {
  static const shared = AppUpdatePreferences();
  static const _autoCheckKey = 'BgmSettings.autoCheckUpdate';
  static const _moduleCheckKey = 'BgmSettings.checkModuleUpdates';

  const AppUpdatePreferences();

  Future<bool> get isAutoCheckEnabled => _readFlag(_autoCheckKey);

  Future<void> setAutoCheckEnabled(bool enabled) => _writeFlag(
    _autoCheckKey,
    enabled,
    'Could not save the auto-check preference',
  );

  /// Controls both installed source updates and new recommendations.
  Future<bool> get isModuleCheckEnabled => _readFlag(_moduleCheckKey);

  Future<void> setModuleCheckEnabled(bool enabled) => _writeFlag(
    _moduleCheckKey,
    enabled,
    'Could not save the module-check preference',
  );

  Future<bool> _readFlag(String key) async {
    final preferences = await SharedPreferences.getInstance();
    final value = preferences.get(key);
    return value is bool ? value : true;
  }

  Future<void> _writeFlag(String key, bool enabled, String errorMessage) async {
    final preferences = await SharedPreferences.getInstance();
    try {
      if (!await preferences.setBool(key, enabled)) {
        throw StateError(errorMessage);
      }
    } catch (_) {
      // SharedPreferences updates its cache even when the platform write fails.
      await preferences.reload();
      rethrow;
    }
  }
}
