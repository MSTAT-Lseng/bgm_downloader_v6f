// BgmURLRewrite
// URL rewrite rule storage, matching engine, and management UI.

import '../../BgmLogger/BgmLogger.dart';

abstract final class BgmURLRewrite {
  static const String version = '1.0.0';

  static final BgmLogger logger = BgmLogger.module('BgmURLRewrite');
}
