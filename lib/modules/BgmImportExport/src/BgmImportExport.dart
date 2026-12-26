// BgmImportExport
// Version recorded in the import/export manifest.

import '../../BgmLogger/BgmLogger.dart';

abstract final class BgmImportExport {
  static const String version = '1.0.0';

  static final BgmLogger logger = BgmLogger.module('BgmImportExport');
}
