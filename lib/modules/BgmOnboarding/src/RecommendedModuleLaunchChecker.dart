// BgmOnboarding
// Fetches recommended modules published since the last successful catalog snapshot.

import 'BgmOnboarding.dart';
import 'OnboardingPreferences.dart';
import 'PresetModuleClient.dart';
import 'PresetModuleModels.dart';

class RecommendedModuleLaunchChecker {
  final PresetModuleClient _client;
  final OnboardingPreferences _preferences;

  RecommendedModuleLaunchChecker({
    PresetModuleClient? client,
    this._preferences = OnboardingPreferences.shared,
  }) : _client = client ?? PresetModuleClient();

  Future<List<PresetModuleItem>> check({
    required Set<String> installedPackages,
  }) async {
    try {
      final catalog = await _client.fetchCatalog();
      return await _preferences.filteredNewRecommendations(
        catalog: catalog,
        installedPackages: installedPackages,
      );
    } catch (error) {
      BgmOnboarding.logger.e(
        'Launch recommended module check failed',
        error: error,
      );
      return const [];
    }
  }
}
