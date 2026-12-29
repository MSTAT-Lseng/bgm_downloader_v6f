// BgmSourceParser
// Flexible ZIP + YAML + JavaScript search source parser engine.

import '../../BgmLogger/BgmLogger.dart';
import 'SourceVersionRange.dart';

/// Namespace and version metadata for the search source parser engine.
abstract final class BgmSourceParser {
  /// Current semantic version string of the parser engine.
  static const String version = '1.0.1';

  /// Persistent module logger shared with Settings log viewer.
  static final BgmLogger logger = BgmLogger.module('BgmSourceParser');

  /// Parsed semantic version of the parser engine used for module compatibility checks.
  static const SourceSemanticVersion semanticVersion = SourceSemanticVersion(
    major: 1,
    minor: 0,
    patch: 1,
  );

  /// Default HTTP User-Agent used when neither a feature nor the module manifest specifies one.
  static const String defaultUserAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.0 Mobile/15E148 Safari/604.1';
}
