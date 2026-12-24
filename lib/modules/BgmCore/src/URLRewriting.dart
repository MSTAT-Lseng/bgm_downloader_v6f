// BgmCore
// Generic URL rewrite hook installed by the app layer.

/// Converts an outgoing URL into a rewritten URL without performing any network
/// request.
abstract interface class URLRewriting {
  Uri rewrittenURL(Uri url);
}

/// Process-wide hook for rewriting outgoing non-WebView URLs.
abstract final class URLRewriteCenter {
  static URLRewriting? _rewriter;

  /// Installs or clears the active URL rewriter.
  static void install(URLRewriting? rewriter) {
    _rewriter = rewriter;
  }

  /// Returns the rewritten URL from the installed rewriter, or [url] unchanged
  /// if none is installed.
  static Uri rewrite(Uri url) => _rewriter?.rewrittenURL(url) ?? url;
}
