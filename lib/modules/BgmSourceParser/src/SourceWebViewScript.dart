// BgmSourceParser
// WebView user script models and URL wildcard matching.

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Fallback workflow stage when a search source module loads a page in the in-app WebView.
enum SourceWebViewFallbackStage {
  search,
  episodes,
  video;

  static SourceWebViewFallbackStage? fromRaw(String raw) => switch (raw) {
    'search' => SourceWebViewFallbackStage.search,
    'episodes' => SourceWebViewFallbackStage.episodes,
    'video' => SourceWebViewFallbackStage.video,
    _ => null,
  };
}

/// Document lifecycle timing for injecting a WebView user script.
enum SourceWebViewScriptInjectionTime {
  /// Injects immediately after the document element is created, before other page assets finish loading.
  documentStart,

  /// Injects after the DOM document finishes loading.
  documentEnd;

  static SourceWebViewScriptInjectionTime? fromRaw(String raw) => switch (raw) {
    'documentStart' => SourceWebViewScriptInjectionTime.documentStart,
    'documentEnd' => SourceWebViewScriptInjectionTime.documentEnd,
    _ => null,
  };
}

/// Declarative specification for a standalone JavaScript file packaged inside a `.zip` module
/// to be injected when the module falls back to the in-app WebView (e.g. ad-blocking or page beautification).
class SourceWebViewUserScriptConfig {
  /// Normalized relative path to the `.js` file inside the module `.zip` archive (e.g. `"webview/adblock.js"`).
  final String path;

  /// Document lifecycle timing for script injection (defaults to [SourceWebViewScriptInjectionTime.documentEnd]).
  final SourceWebViewScriptInjectionTime injectionTime;

  /// When `true` (default), injects only into the main frame; when `false`, injects into all frames including `<iframe>`s.
  final bool forMainFrameOnly;

  /// Optional set of fallback stages where this script is active (`null` means active across all fallback stages).
  final Set<SourceWebViewFallbackStage>? stages;

  /// Optional wildcard URL patterns (`*` and `*://*.domain/*`). Empty means all URLs match.
  final List<String> matchURLPatterns;

  /// Optional wildcard URL exclusion patterns. Any matching URL skips executing this script.
  final List<String> excludeURLPatterns;

  const SourceWebViewUserScriptConfig({
    required this.path,
    this.injectionTime = SourceWebViewScriptInjectionTime.documentEnd,
    this.forMainFrameOnly = true,
    this.stages,
    this.matchURLPatterns = const [],
    this.excludeURLPatterns = const [],
  });

  /// Returns whether this script is enabled for the given WebView fallback [stage].
  bool appliesTo(SourceWebViewFallbackStage stage) {
    final s = stages;
    if (s == null) return true;
    return s.contains(stage);
  }

  /// Evaluates [excludeURLPatterns] and [matchURLPatterns] against [url].
  bool matchesURL(Uri url) => matchesURLString(url.toString());

  /// Evaluates [excludeURLPatterns] and [matchURLPatterns] against [urlString].
  bool matchesURLString(String urlString) {
    for (final pattern in excludeURLPatterns) {
      if (_matchesWildcardPattern(pattern, urlString)) {
        return false;
      }
    }
    if (matchURLPatterns.isEmpty) {
      return true;
    }
    return matchURLPatterns.any((p) => _matchesWildcardPattern(p, urlString));
  }

  /// Converts a URL wildcard pattern (`*` and `://*.`) into an anchored regular expression pattern string.
  ///
  /// - `*` matches any character sequence (`.*`).
  /// - `://*.` matches both the bare domain and any subdomain (`://(?:[^/]+\.)?`).
  /// - Other regex metacharacters (including `?` in query strings) are escaped as literals.
  static String wildcardPatternToRegex(String pattern) {
    final buffer = StringBuffer('^');
    var index = 0;
    const metacharacters = {
      '.',
      '+',
      '?',
      '^',
      r'$',
      '{',
      '}',
      '(',
      ')',
      '|',
      '[',
      ']',
      r'\',
    };

    while (index < pattern.length) {
      if (index + 4 < pattern.length && pattern.startsWith('://*.', index)) {
        buffer.write(r'://(?:[^/]+\.)?');
        index += 5;
        continue;
      }
      final ch = pattern[index];
      if (ch == '*') {
        buffer.write('.*');
      } else if (metacharacters.contains(ch)) {
        buffer.write(r'\');
        buffer.write(ch);
      } else {
        buffer.write(ch);
      }
      index += 1;
    }

    buffer.write(r'$');
    return buffer.toString();
  }

  static bool _matchesWildcardPattern(String pattern, String urlString) {
    try {
      final regex = RegExp(
        wildcardPatternToRegex(pattern),
        caseSensitive: false,
      );
      return regex.hasMatch(urlString);
    } on FormatException {
      return false;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is SourceWebViewUserScriptConfig &&
      other.path == path &&
      other.injectionTime == injectionTime &&
      other.forMainFrameOnly == forMainFrameOnly &&
      setEquals(other.stages, stages) &&
      listEquals(other.matchURLPatterns, matchURLPatterns) &&
      listEquals(other.excludeURLPatterns, excludeURLPatterns);

  @override
  int get hashCode => Object.hash(
    path,
    injectionTime,
    forMainFrameOnly,
    stages == null ? null : Object.hashAllUnordered(stages!),
    Object.hashAll(matchURLPatterns),
    Object.hashAll(excludeURLPatterns),
  );
}

/// Top-level `webView` configuration declared in `manifest.yaml`.
class SourceWebViewConfig {
  final List<SourceWebViewUserScriptConfig> scripts;

  const SourceWebViewConfig({this.scripts = const []});

  bool get isEmpty => scripts.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is SourceWebViewConfig && listEquals(other.scripts, scripts);

  @override
  int get hashCode => Object.hashAll(scripts);
}

/// Validated, unpacked WebView user script loaded from a `.zip` search source package.
class SourceWebViewUserScript {
  final String packageName;
  final SourceWebViewUserScriptConfig config;
  final String source;

  const SourceWebViewUserScript({
    required this.packageName,
    required this.config,
    required this.source,
  });

  /// Wraps [source] in an isolated IIFE so multiple `.js` files do not collide in global lexical scope,
  /// and enforces `matchURLPatterns` / `excludeURLPatterns` dynamically against `window.location.href`.
  String executableSource() {
    final sourceTag = '//# sourceURL=bgm-webview://$packageName/${config.path}';
    if (config.matchURLPatterns.isEmpty && config.excludeURLPatterns.isEmpty) {
      return '''
(function() {
$source
})();
$sourceTag''';
    }

    final excludeJSON = jsonEncode(
      config.excludeURLPatterns
          .map(SourceWebViewUserScriptConfig.wildcardPatternToRegex)
          .toList(),
    );
    final matchJSON = jsonEncode(
      config.matchURLPatterns
          .map(SourceWebViewUserScriptConfig.wildcardPatternToRegex)
          .toList(),
    );

    return '''
(function() {
try {
  var __bgmHref = String((typeof window !== "undefined" && window.location && window.location.href) || "");
  var __bgmExclude = $excludeJSON;
  for (var __i = 0; __i < __bgmExclude.length; __i++) {
    if (new RegExp(__bgmExclude[__i], "i").test(__bgmHref)) return;
  }
  var __bgmMatch = $matchJSON;
  if (__bgmMatch.length > 0) {
    var __bgmMatched = false;
    for (var __j = 0; __j < __bgmMatch.length; __j++) {
      if (new RegExp(__bgmMatch[__j], "i").test(__bgmHref)) {
        __bgmMatched = true;
        break;
      }
    }
    if (!__bgmMatched) return;
  }
} catch (_) {}
(function() {
$source
})();
})();
$sourceTag''';
  }

  @override
  bool operator ==(Object other) =>
      other is SourceWebViewUserScript &&
      other.packageName == packageName &&
      other.config == config &&
      other.source == source;

  @override
  int get hashCode => Object.hash(packageName, config, source);
}
