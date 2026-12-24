// BgmCalendar
// Bangumi calendar module: daily broadcast data layer and UI.

import '../../BgmLogger/BgmLogger.dart';

abstract final class BgmCalendar {
  /// Current module version, used to build the User-Agent.
  static const String version = '1.0';

  static final BgmLogger logger = BgmLogger.module('BgmCalendar');
}
