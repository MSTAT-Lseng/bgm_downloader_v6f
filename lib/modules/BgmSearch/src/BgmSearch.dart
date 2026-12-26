// BgmSearch
// Bangumi search feature: keyword search over anime subjects.

import '../../BgmLogger/BgmLogger.dart';

abstract final class BgmSearch {
  /// Module version used in the default User-Agent.
  static const String version = '1.0';

  static final BgmLogger logger = BgmLogger.module('BgmSearch');
}
