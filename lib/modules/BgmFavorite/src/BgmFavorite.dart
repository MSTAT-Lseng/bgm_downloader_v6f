// BgmFavorite
// Bangumi favorites feature: local persistence and UI for the user's collection.

import '../../BgmLogger/BgmLogger.dart';

abstract final class BgmFavorite {
  /// Current module version, used to build the User-Agent for cover image requests.
  static const String version = '1.0';

  static final BgmLogger logger = BgmLogger.module('BgmFavorite');
}
