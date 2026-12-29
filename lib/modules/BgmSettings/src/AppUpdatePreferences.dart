// BgmSettings
// Persisted preferences for launch-time update checks.

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../BgmLogger/BgmLogger.dart';

/// Stores independent preferences for app and source module updates.
class AppUpdatePreferences {
  static final shared = AppUpdatePreferences();
  static final _logger = BgmLogger.module('BgmSettings');

  final _autoCheck = _UpdateFlag('BgmSettings.autoCheckUpdate');
  final _moduleCheck = _UpdateFlag('BgmSettings.checkModuleUpdates');
  Future<void> _writeQueue = Future<void>.value();
  SharedPreferences? _preferences;

  AppUpdatePreferences({SharedPreferences? preferences}) {
    if (preferences != null) _load(preferences);
  }

  /// Read both switches before the first frame.
  Future<void> prepare() async {
    try {
      await _ensureLoaded();
    } catch (error) {
      _logger.w('Cannot load update preferences', error: error);
    }
  }

  Future<void> _ensureLoaded() async {
    if (_preferences == null) _load(await SharedPreferences.getInstance());
  }

  void _load(SharedPreferences preferences) {
    if (_preferences != null) return;
    _preferences = preferences;
    _autoCheck.load(preferences);
    _moduleCheck.load(preferences);
  }

  ValueListenable<bool> get autoCheckEnabled => _autoCheck.current;
  ValueListenable<bool> get moduleCheckEnabled => _moduleCheck.current;

  Future<bool> get isAutoCheckEnabled async {
    await _ensureLoaded();
    return autoCheckEnabled.value;
  }

  /// Controls both installed source updates and new recommendations.
  Future<bool> get isModuleCheckEnabled async {
    await _ensureLoaded();
    return moduleCheckEnabled.value;
  }

  Future<void> setAutoCheckEnabled(bool enabled) => _save(_autoCheck, enabled);

  Future<void> setModuleCheckEnabled(bool enabled) =>
      _save(_moduleCheck, enabled);

  Future<void> _save(_UpdateFlag flag, bool enabled) {
    final generation = ++flag.generation;
    flag.current.value = enabled;

    // Serialize writes and cache reloads across both keys. A failed write must
    // not block later taps or undo a newer selection on the same switch.
    final write = _writeQueue.then((_) async {
      try {
        await _ensureLoaded();
        final preferences = _preferences!;
        if (!await preferences.setBool(flag.key, enabled)) {
          throw StateError('Could not save ${flag.key}');
        }
        flag.saved = enabled;
        _logger.i('${flag.key} set to $enabled from Settings');
      } catch (error) {
        _logger.w('Cannot save ${flag.key}', error: error);
        try {
          // SharedPreferences updates its cache before the platform write.
          await _preferences?.reload();
        } catch (reloadError) {
          _logger.w('Cannot reload update preferences', error: reloadError);
        }
        if (generation != flag.generation) return;
        flag.current.value = flag.saved;
        rethrow;
      }
    });
    _writeQueue = write.catchError((Object _) {});
    return write;
  }
}

class _UpdateFlag {
  _UpdateFlag(this.key);

  final String key;
  final current = ValueNotifier(true);
  bool saved = true;
  int generation = 0;

  void load(SharedPreferences preferences) {
    final value = preferences.get(key);
    saved = value is bool ? value : true;
    // A tap may have arrived during a retry after startup storage failed.
    if (generation == 0) current.value = saved;
  }
}
