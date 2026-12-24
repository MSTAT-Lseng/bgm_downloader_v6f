// BgmSubjectDetail
// Bangumi subject detail module: data layer and UI for GET /v0/subjects/{subject_id}.

import '../../BgmLogger/BgmLogger.dart';

abstract final class BgmSubjectDetail {
  /// Current module version, used to build the User-Agent.
  static const String version = '1.0';

  static final BgmLogger logger = BgmLogger.module('BgmSubjectDetail');
}
