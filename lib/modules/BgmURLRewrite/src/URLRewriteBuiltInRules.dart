// BgmURLRewrite
// Built-in URL rewrite rule definitions bundled with the app.

/// Definition of a built-in URL rewrite rule shipped with the app.
class URLRewriteBuiltInRule {
  final String name;
  final String originalURLPattern;
  final String replacementURL;
  final int version;

  const URLRewriteBuiltInRule({
    required this.name,
    required this.originalURLPattern,
    required this.replacementURL,
    required this.version,
  });

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is URLRewriteBuiltInRule &&
            other.name == name &&
            other.originalURLPattern == originalURLPattern &&
            other.replacementURL == replacementURL &&
            other.version == version;
  }

  @override
  int get hashCode =>
      Object.hash(name, originalURLPattern, replacementURL, version);
}

abstract final class URLRewriteBuiltInRules {
  static const List<URLRewriteBuiltInRule> all = <URLRewriteBuiltInRule>[
    URLRewriteBuiltInRule(
      name: 'GitHub CDN',
      originalURLPattern: r'^(https://github\.com/.+)$',
      replacementURL: r'https://gh-proxy.org/$1',
      version: 1,
    ),
    URLRewriteBuiltInRule(
      name: 'GitHub RAW CDN',
      originalURLPattern: r'^(https://raw.githubusercontent.com/.+)$',
      replacementURL: r'https://gh-proxy.org/$1',
      version: 1,
    ),
    URLRewriteBuiltInRule(
      name: 'Bangumi API CDN',
      originalURLPattern: r'^https://api\.bgm\.tv(/.*)?$',
      replacementURL: r'https://bgmapi.anibt.net$1',
      version: 1,
    ),
  ];
}
