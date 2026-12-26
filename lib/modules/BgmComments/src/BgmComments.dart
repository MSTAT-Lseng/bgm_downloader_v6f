// BgmComments
// Bangumi short comments (吐槽) module: data layer for scraping subject comments.

import '../../BgmLogger/BgmLogger.dart';

/// Shared metadata and logging for the comments module.
abstract final class BgmComments {
  /// Current module version, used to build the User-Agent.
  static const String version = '1.0';

  /// Module-scoped logger.
  static final BgmLogger logger = BgmLogger.module('BgmComments');
}
