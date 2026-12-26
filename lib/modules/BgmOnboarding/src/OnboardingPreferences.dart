// BgmOnboarding
// The standalone installer never changes this preference.

import 'package:shared_preferences/shared_preferences.dart';

class OnboardingPreferences {
  static const shared = OnboardingPreferences();
  static const _key = 'BgmOnboarding.hasCompletedOnboarding';

  const OnboardingPreferences();

  Future<bool> get hasCompletedOnboarding async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.get(_key) == true;
  }

  Future<void> markCompleted() => _write(true);

  Future<void> reset() => _write(false);

  Future<void> _write(bool completed) async {
    final preferences = await SharedPreferences.getInstance();
    try {
      final saved = completed
          ? await preferences.setBool(_key, true)
          : await preferences.remove(_key);
      if (!saved) throw StateError('Failed to save onboarding state');
    } catch (_) {
      // A failed platform write can still change the in-memory cache.
      await preferences.reload();
      rethrow;
    }
  }
}
