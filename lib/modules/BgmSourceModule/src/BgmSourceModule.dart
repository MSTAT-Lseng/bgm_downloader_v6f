// BgmSourceModule
// Search source module installation, update, storage management, and UI.

import '../../BgmLogger/BgmLogger.dart';

/// Namespace and version marker for the search source management module.
abstract final class BgmSourceModule {
  static const String version = '1.0.0';

  /// Persistent module logger shared with Settings log viewer.
  static final BgmLogger logger = BgmLogger.module('BgmSourceModule');
}
