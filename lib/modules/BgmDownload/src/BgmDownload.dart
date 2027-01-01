// BgmDownload
// Module namespace and shared logger.

import '../../BgmLogger/BgmLogger.dart';

abstract final class BgmDownload {
  static const String version = '1.0.0';
  static final BgmLogger logger = BgmLogger.module('BgmDownload');
}
