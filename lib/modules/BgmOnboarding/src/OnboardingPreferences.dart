// BgmOnboarding
// Persists onboarding completion and the history of recommended modules.

import 'package:shared_preferences/shared_preferences.dart';

import 'PresetModuleModels.dart';

class OnboardingPreferences {
  static const shared = OnboardingPreferences();
  static const _completedKey = 'BgmOnboarding.hasCompletedOnboarding';
  static const _knownPackagesKey = 'BgmOnboarding.knownPresetPackages';
  static const _pendingPackagesKey = 'BgmOnboarding.pendingPresetPackages';
  static const _ignoredPackagesKey = 'BgmOnboarding.ignoredPresetPackages';

  const OnboardingPreferences();

  Future<bool> get hasCompletedOnboarding async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.get(_completedKey) == true;
  }

  Future<void> markCompleted() => _write(true);

  Future<void> reset() => _write(false);

  /// Package identity survives version changes, channel changes and removal from the catalog.
  Future<void> rememberRecommendations(List<PresetModuleItem> items) async {
    final preferences = await SharedPreferences.getInstance();
    final previous = preferences.getStringList(_knownPackagesKey);
    final previousSet = <String>{...?previous};
    final known = <String>{
      ...previousSet,
      for (final item in items) item.package,
    };
    if (previousSet.length != known.length || !previousSet.containsAll(known)) {
      await _writeStringList(
        preferences,
        _knownPackagesKey,
        known.toList()..sort(),
      );
    }
  }

  /// A missing snapshot means an upgrade or an unavailable catalog during onboarding.
  Future<void> establishBaselineIfNeeded(PresetModuleCatalog catalog) async {
    final preferences = await SharedPreferences.getInstance();
    if (!preferences.containsKey(_knownPackagesKey)) {
      await rememberRecommendations(catalog.allModules);
    }
  }

  Future<List<PresetModuleItem>> newRecommendations({
    required PresetModuleCatalog catalog,
    required Set<String> installedPackages,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    if (!preferences.containsKey(_knownPackagesKey)) {
      await rememberRecommendations(catalog.allModules);
      return const [];
    }
    final known = <String>{...?preferences.getStringList(_knownPackagesKey)};
    final pending = <String>{
      ...?preferences.getStringList(_pendingPackagesKey),
    };
    final ignored = <String>{
      ...?preferences.getStringList(_ignoredPackagesKey),
    };
    final newItems = catalog.allModules
        .where(
          (item) =>
              (pending.contains(item.package) ||
                  !known.contains(item.package)) &&
              !ignored.contains(item.package) &&
              !installedPackages.contains(item.package),
        )
        .toList(growable: false);
    await rememberRecommendations(catalog.allModules);
    pending
      ..addAll(newItems.map((item) => item.package))
      ..removeAll(installedPackages);
    await _writeStringList(
      preferences,
      _pendingPackagesKey,
      pending.toList()..sort(),
    );
    return newItems;
  }

  Future<void> declineRecommendations(List<PresetModuleItem> items) async {
    final preferences = await SharedPreferences.getInstance();
    final packages = items.map((item) => item.package);
    final ignored = <String>{
      ...?preferences.getStringList(_ignoredPackagesKey),
      ...packages,
    };
    final pending = <String>{...?preferences.getStringList(_pendingPackagesKey)}
      ..removeAll(packages);
    await _writeStringList(
      preferences,
      _ignoredPackagesKey,
      ignored.toList()..sort(),
    );
    await _writeStringList(
      preferences,
      _pendingPackagesKey,
      pending.toList()..sort(),
    );
  }

  Future<void> markRecommendationsInstalled(Iterable<String> packages) async {
    final preferences = await SharedPreferences.getInstance();
    final pending = <String>{...?preferences.getStringList(_pendingPackagesKey)}
      ..removeAll(packages);
    await _writeStringList(
      preferences,
      _pendingPackagesKey,
      pending.toList()..sort(),
    );
  }

  Future<List<PresetModuleItem>> filteredNewRecommendations({
    required PresetModuleCatalog catalog,
    required Set<String> installedPackages,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final ignored = <String>{
      ...?preferences.getStringList(_ignoredPackagesKey),
    };
    final items = await newRecommendations(
      catalog: catalog,
      installedPackages: installedPackages,
    );
    return items
        .where((item) => !ignored.contains(item.package))
        .toList(growable: false);
  }

  Future<void> _write(bool completed) async {
    final preferences = await SharedPreferences.getInstance();
    try {
      final saved = completed
          ? await preferences.setBool(_completedKey, true)
          : await preferences.remove(_completedKey);
      if (!saved) throw StateError('Failed to save onboarding state');
    } catch (_) {
      // A failed platform write can still change the in-memory cache.
      await preferences.reload();
      rethrow;
    }
  }

  Future<void> _writeStringList(
    SharedPreferences preferences,
    String key,
    List<String> value,
  ) async {
    try {
      final saved = await preferences.setStringList(key, value);
      if (!saved) throw StateError('Failed to save onboarding preference $key');
    } catch (_) {
      // A failed platform write can still change the in-memory cache.
      await preferences.reload();
      rethrow;
    }
  }
}
