// BgmURLRewrite
// Pure URL rewrite matching engine.

import 'BgmURLRewrite.dart';
import 'URLRewriteRule.dart';

/// Compiles or fetches a cached [RegExp] for a rule pattern, returning `null`
/// if the pattern cannot be compiled.
typedef URLRewriteRegexProvider = RegExp? Function(String pattern);

/// Outcome of evaluating a URL against an ordered rule list.
class URLRewriteMatchResult {
  final Uri url;
  final URLRewriteRule? rule;

  const URLRewriteMatchResult({required this.url, required this.rule});
}

/// Matches an input URL against an ordered list of rewrite rules.
abstract final class URLRewriteEngine {
  static final RegExp _whitespacePattern = RegExp(r'\s');

  /// Returns the rewritten URL and matched rule, or `(url, null)` when no rule
  /// hits.
  ///
  /// - Rules are evaluated in order; the first matching rule wins.
  /// - Rules with an empty (whitespace-trimmed) replacement URL are skipped.
  /// - Only the first regex match in `url.toString()` is replaced; `$1`-style
  ///   capture group references are supported.
  /// - If a rule matches but produces an invalid or schemeless URL, a warning
  ///   is logged and the original URL is returned as a hit (matching stops).
  static URLRewriteMatchResult rewrite(
    Uri url, {
    required List<URLRewriteRule> rules,
    URLRewriteRegexProvider? regexProvider,
  }) {
    final resolveRegex = regexProvider ?? _defaultCompileRegex;
    final source = url.toString();

    for (final rule in rules) {
      final replacement = rule.replacementURL.trim();
      if (replacement.isEmpty) {
        continue;
      }
      final expression = resolveRegex(rule.originalURLPattern);
      if (expression == null) {
        continue;
      }
      final match = expression.firstMatch(source);
      if (match == null) {
        continue;
      }

      final expanded = _expandTemplate(match, replacement);
      final candidateString = source.replaceRange(
        match.start,
        match.end,
        expanded,
      );

      final candidateURL = _parseValidURL(candidateString);
      if (candidateURL == null) {
        BgmURLRewrite.logger.w(
          "Rule '${rule.name}' produced invalid URL '$candidateString' from '$source'",
        );
        return URLRewriteMatchResult(url: url, rule: rule);
      }
      return URLRewriteMatchResult(url: candidateURL, rule: rule);
    }

    return URLRewriteMatchResult(url: url, rule: null);
  }

  static RegExp? _defaultCompileRegex(String pattern) {
    try {
      return RegExp(pattern);
    } on FormatException {
      return null;
    }
  }

  static Uri? _parseValidURL(String candidate) {
    if (candidate.isEmpty || _whitespacePattern.hasMatch(candidate)) {
      return null;
    }
    final parsed = Uri.tryParse(candidate);
    if (parsed == null || !parsed.hasScheme || parsed.scheme.isEmpty) {
      return null;
    }
    return parsed;
  }

  static String _expandTemplate(Match match, String template) {
    final buffer = StringBuffer();
    var i = 0;
    while (i < template.length) {
      final code = template.codeUnitAt(i);
      // Handle backslash escapes (e.g. `\$` -> `$`, `\\` -> `\`).
      if (code == 0x5C && i + 1 < template.length) {
        buffer.write(template[i + 1]);
        i += 2;
        continue;
      }
      // Handle `$0`..`$N` capture group references using the longest valid
      // digit prefix within `match.groupCount`.
      if (code == 0x24 &&
          i + 1 < template.length &&
          _isDigit(template.codeUnitAt(i + 1))) {
        var end = i + 1;
        var selectedIndex = -1;
        var selectedEnd = i + 1;
        var accumulated = 0;
        while (end < template.length && _isDigit(template.codeUnitAt(end))) {
          accumulated = accumulated * 10 + (template.codeUnitAt(end) - 0x30);
          if (accumulated <= match.groupCount) {
            selectedIndex = accumulated;
            selectedEnd = end + 1;
          }
          end++;
        }
        if (selectedIndex >= 0) {
          buffer.write(match.group(selectedIndex) ?? '');
          i = selectedEnd;
          continue;
        }
      }
      buffer.write(template[i]);
      i++;
    }
    return buffer.toString();
  }

  static bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;
}
