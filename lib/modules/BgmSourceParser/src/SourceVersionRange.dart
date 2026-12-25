// BgmSourceParser
// Semantic version and SemVer compatibility range evaluator.

import 'package:flutter/foundation.dart';

/// A three-component semantic version (`major.minor.patch`).
class SourceSemanticVersion implements Comparable<SourceSemanticVersion> {
  final int major;
  final int minor;
  final int patch;

  const SourceSemanticVersion({
    required this.major,
    required this.minor,
    this.patch = 0,
  });

  /// Parses a semantic version string such as `"1.0.0"`, `"1.2"`, or `"v1.2.3"`.
  /// Returns `null` when [raw] is not a valid version string.
  static SourceSemanticVersion? tryParse(String raw) {
    var trimmed = raw.trim();
    if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
      trimmed = trimmed.substring(1);
    }
    // Strip optional build/prerelease suffix so base numeric tuple can be parsed cleanly.
    final dashIndex = trimmed.indexOf(RegExp(r'[-+]'));
    if (dashIndex >= 0) {
      trimmed = trimmed.substring(0, dashIndex);
    }
    final parts = trimmed.split('.');
    if (parts.isEmpty || parts.length > 3) return null;

    final major = int.tryParse(parts[0]);
    if (major == null || major < 0) return null;

    int minor = 0;
    if (parts.length >= 2) {
      final parsedMinor = int.tryParse(parts[1]);
      if (parsedMinor == null || parsedMinor < 0) return null;
      minor = parsedMinor;
    }

    int patch = 0;
    if (parts.length == 3) {
      final parsedPatch = int.tryParse(parts[2]);
      if (parsedPatch == null || parsedPatch < 0) return null;
      patch = parsedPatch;
    }

    return SourceSemanticVersion(major: major, minor: minor, patch: patch);
  }

  @override
  int compareTo(SourceSemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator <(SourceSemanticVersion other) => compareTo(other) < 0;
  bool operator <=(SourceSemanticVersion other) => compareTo(other) <= 0;
  bool operator >(SourceSemanticVersion other) => compareTo(other) > 0;
  bool operator >=(SourceSemanticVersion other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is SourceSemanticVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

enum _RangeOperator {
  equal,
  greaterThan,
  greaterThanOrEqual,
  lessThan,
  lessThanOrEqual,
}

class _Comparator {
  final _RangeOperator op;
  final SourceSemanticVersion version;

  const _Comparator(this.op, this.version);

  bool matches(SourceSemanticVersion candidate) => switch (op) {
    _RangeOperator.equal => candidate == version,
    _RangeOperator.greaterThan => candidate > version,
    _RangeOperator.greaterThanOrEqual => candidate >= version,
    _RangeOperator.lessThan => candidate < version,
    _RangeOperator.lessThanOrEqual => candidate <= version,
  };

  @override
  bool operator ==(Object other) =>
      other is _Comparator && other.op == op && other.version == version;

  @override
  int get hashCode => Object.hash(op, version);
}

/// Evaluates SemVer compatibility expressions declared in `compatibleParserVersion`.
///
/// Supported syntax:
/// - Wildcards: `"*"`, `"1.x"`, `"1.2.*"`
/// - Exact version: `"1.0.0"` or `"=1.0.0"`
/// - Comparators: `">=1.0.0"`, `"<2.0.0"`, `">1.0.0"`, `"<=1.5.0"`
/// - Space-separated AND sets: `">=1.0.0 <2.0.0"`
/// - Caret ranges: `"^1.2.3"` (`>=1.2.3 <2.0.0`), `"^0.2.3"` (`>=0.2.3 <0.3.0`)
/// - Tilde ranges: `"~1.2.3"` (`>=1.2.3 <1.3.0`)
/// - Hyphen ranges: `"1.0.0 - 1.4.2"` (`>=1.0.0 <=1.4.2`)
/// - Disjunctions (`||`): `"^1.0.0 || ^2.0.0"`
class SourceVersionRange {
  final String rawExpression;
  final List<List<_Comparator>> _disjunctions;

  const SourceVersionRange._(this.rawExpression, this._disjunctions);

  /// Parses [expression] into a [SourceVersionRange], or returns `null` if invalid.
  static SourceVersionRange? tryParse(String expression) {
    final trimmed = expression.trim();
    if (trimmed.isEmpty) return null;

    final orClauses = trimmed.split('||');
    final parsedDisjunctions = <List<_Comparator>>[];

    for (final rawClause in orClauses) {
      final clause = rawClause.trim();
      if (clause.isEmpty) return null;
      final comparators = _parseConjunction(clause);
      if (comparators == null) return null;
      parsedDisjunctions.add(comparators);
    }

    return SourceVersionRange._(trimmed, parsedDisjunctions);
  }

  /// Returns whether [version] satisfies this version range.
  bool contains(SourceSemanticVersion version) {
    for (final conjunction in _disjunctions) {
      if (conjunction.every((c) => c.matches(version))) {
        return true;
      }
    }
    return false;
  }

  @override
  String toString() => rawExpression;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SourceVersionRange ||
        other.rawExpression != rawExpression ||
        other._disjunctions.length != _disjunctions.length) {
      return false;
    }
    for (var i = 0; i < _disjunctions.length; i++) {
      if (!listEquals(other._disjunctions[i], _disjunctions[i])) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => rawExpression.hashCode;

  static List<_Comparator>? _parseConjunction(String clause) {
    // Normalize operator spacing (e.g. ">= 1.0.0" -> ">=1.0.0") before tokenizing.
    var normalized = clause;
    for (final prefix in const ['>=', '<=', '>', '<', '=', '^', '~']) {
      while (normalized.contains('$prefix ')) {
        normalized = normalized.replaceAll('$prefix ', prefix);
      }
    }

    final tokens = normalized
        .split(RegExp(r'[\s,]+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return null;

    final result = <_Comparator>[];
    var index = 0;
    while (index < tokens.length) {
      // Check hyphen range: `<low> - <high>`
      if (index + 2 < tokens.length && tokens[index + 1] == '-') {
        final low = SourceSemanticVersion.tryParse(tokens[index]);
        final highComparators = _parseHyphenUpperBound(tokens[index + 2]);
        if (low == null || highComparators == null) return null;
        result.add(_Comparator(_RangeOperator.greaterThanOrEqual, low));
        result.addAll(highComparators);
        index += 3;
        continue;
      }

      final comparators = _parseSingleToken(tokens[index]);
      if (comparators == null) return null;
      result.addAll(comparators);
      index += 1;
    }
    return result;
  }

  static List<_Comparator>? _parseHyphenUpperBound(String raw) {
    final parts = raw.split('.');
    if (parts.length == 1) {
      final major = int.tryParse(parts[0]);
      if (major != null && major >= 0) {
        return [
          _Comparator(
            _RangeOperator.lessThan,
            SourceSemanticVersion(major: major + 1, minor: 0, patch: 0),
          ),
        ];
      }
    }
    if (parts.length == 2) {
      final major = int.tryParse(parts[0]);
      final minor = int.tryParse(parts[1]);
      if (major != null && minor != null && major >= 0 && minor >= 0) {
        return [
          _Comparator(
            _RangeOperator.lessThan,
            SourceSemanticVersion(major: major, minor: minor + 1, patch: 0),
          ),
        ];
      }
    }
    final exact = SourceSemanticVersion.tryParse(raw);
    if (exact == null) return null;
    return [_Comparator(_RangeOperator.lessThanOrEqual, exact)];
  }

  static List<_Comparator>? _parseSingleToken(String token) {
    if (token == '*' || token.toLowerCase() == 'x') {
      return const [
        _Comparator(
          _RangeOperator.greaterThanOrEqual,
          SourceSemanticVersion(major: 0, minor: 0, patch: 0),
        ),
      ];
    }

    if (token.startsWith('^')) {
      final base = SourceSemanticVersion.tryParse(token.substring(1));
      if (base == null) return null;
      final SourceSemanticVersion upper;
      if (base.major > 0) {
        upper = SourceSemanticVersion(
          major: base.major + 1,
          minor: 0,
          patch: 0,
        );
      } else if (base.minor > 0) {
        upper = SourceSemanticVersion(
          major: 0,
          minor: base.minor + 1,
          patch: 0,
        );
      } else {
        upper = SourceSemanticVersion(
          major: 0,
          minor: 0,
          patch: base.patch + 1,
        );
      }
      return [
        _Comparator(_RangeOperator.greaterThanOrEqual, base),
        _Comparator(_RangeOperator.lessThan, upper),
      ];
    }

    if (token.startsWith('~')) {
      final body = token.substring(1);
      final parts = body.split('.');
      final base = SourceSemanticVersion.tryParse(body);
      if (base == null) return null;
      final SourceSemanticVersion upper;
      if (parts.length == 1) {
        upper = SourceSemanticVersion(
          major: base.major + 1,
          minor: 0,
          patch: 0,
        );
      } else {
        upper = SourceSemanticVersion(
          major: base.major,
          minor: base.minor + 1,
          patch: 0,
        );
      }
      return [
        _Comparator(_RangeOperator.greaterThanOrEqual, base),
        _Comparator(_RangeOperator.lessThan, upper),
      ];
    }

    if (token.startsWith('>=')) {
      final v = SourceSemanticVersion.tryParse(token.substring(2));
      return v == null
          ? null
          : [_Comparator(_RangeOperator.greaterThanOrEqual, v)];
    }
    if (token.startsWith('<=')) {
      final v = SourceSemanticVersion.tryParse(token.substring(2));
      return v == null
          ? null
          : [_Comparator(_RangeOperator.lessThanOrEqual, v)];
    }
    if (token.startsWith('>')) {
      final v = SourceSemanticVersion.tryParse(token.substring(1));
      return v == null ? null : [_Comparator(_RangeOperator.greaterThan, v)];
    }
    if (token.startsWith('<')) {
      final v = SourceSemanticVersion.tryParse(token.substring(1));
      return v == null ? null : [_Comparator(_RangeOperator.lessThan, v)];
    }
    if (token.startsWith('=')) {
      final v = SourceSemanticVersion.tryParse(token.substring(1));
      return v == null ? null : [_Comparator(_RangeOperator.equal, v)];
    }

    // Check wildcard minor/patch forms: `1.x`, `1.*`, `1.2.x`, `1.2.*`
    final parts = token.split('.').map((p) => p.toLowerCase()).toList();
    if ((parts.length == 2 || parts.length == 3) &&
        parts.any((p) => p == 'x' || p == '*')) {
      final major = int.tryParse(parts[0]);
      if (major == null || major < 0) return null;
      if (parts[1] == 'x' || parts[1] == '*') {
        return [
          _Comparator(
            _RangeOperator.greaterThanOrEqual,
            SourceSemanticVersion(major: major, minor: 0, patch: 0),
          ),
          _Comparator(
            _RangeOperator.lessThan,
            SourceSemanticVersion(major: major + 1, minor: 0, patch: 0),
          ),
        ];
      }
      final minor = int.tryParse(parts[1]);
      if (minor == null || minor < 0) return null;
      if (parts.length == 3 && (parts[2] == 'x' || parts[2] == '*')) {
        return [
          _Comparator(
            _RangeOperator.greaterThanOrEqual,
            SourceSemanticVersion(major: major, minor: minor, patch: 0),
          ),
          _Comparator(
            _RangeOperator.lessThan,
            SourceSemanticVersion(major: major, minor: minor + 1, patch: 0),
          ),
        ];
      }
      return null;
    }

    final exact = SourceSemanticVersion.tryParse(token);
    return exact == null ? null : [_Comparator(_RangeOperator.equal, exact)];
  }
}
