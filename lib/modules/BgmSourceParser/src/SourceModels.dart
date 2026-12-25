// BgmSourceParser
// SourcePackage, URL resolver, request builder, and search/episode/video outcome models.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'BgmSourceParser.dart';
import 'SourceManifest.dart';
import 'SourceParserError.dart';
import 'SourceSignatureVerifier.dart';
import 'SourceVersionRange.dart';
import 'SourceWebViewScript.dart';
import 'SourceZipArchive.dart';

/// Forgiving URL resolver capable of handling relative paths, protocol-relative URLs (`//...`),
/// and raw Unicode characters found in scraped HTML links.
abstract final class SourceURLResolver {
  static Uri? resolve(String raw, {Uri? baseURL}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('//')) {
      final scheme = baseURL?.scheme.isNotEmpty == true
          ? baseURL!.scheme
          : 'https';
      return resolve('$scheme:$trimmed');
    }

    final parsed = _tryParseWithEncoding(trimmed);
    if (parsed == null) return null;

    final resolved = baseURL != null ? baseURL.resolveUri(parsed) : parsed;
    if (resolved.scheme.isEmpty) return null;
    return resolved;
  }

  static Uri? _tryParseWithEncoding(String input) {
    try {
      final direct = Uri.parse(input);
      // Verify no unencoded whitespace caused Dart to misparse.
      if (!input.contains(' ') &&
          !input.contains('\t') &&
          !input.contains('\n')) {
        return direct;
      }
    } on FormatException {
      // Fall through to percent-encoding.
    }

    final encoded = _percentEncodeNonAsciiAndWhitespace(input);
    try {
      return Uri.parse(encoded);
    } on FormatException {
      return null;
    }
  }

  /// Percent-encodes raw non-ASCII bytes and whitespace while preserving
  /// ASCII URL delimiters and existing `%XX` escape sequences.
  static String _percentEncodeNonAsciiAndWhitespace(String input) {
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      if (rune > 0x7F || rune <= 0x20 || rune == 0x7F) {
        final bytes = utf8.encode(String.fromCharCode(rune));
        for (final byte in bytes) {
          buffer.write('%');
          buffer.write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
        }
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }
}

/// Complete browser navigation payload when a feature falls back to external/in-app browser opening.
class SourceBrowserNavigationAction {
  final Uri url;
  final SourceHTTPMethod method;
  final Map<String, String> headers;
  final Map<String, String> parameters;
  final Uint8List? body;

  const SourceBrowserNavigationAction({
    required this.url,
    this.method = SourceHTTPMethod.get,
    this.headers = const {},
    this.parameters = const {},
    this.body,
  });

  /// Generates an auto-submitting HTML `<form>` document for `POST` form requests
  /// when jumping to a browser view. Returns `null` for `GET` requests.
  String? autoSubmittingHTMLForm() {
    if (method != SourceHTTPMethod.post) return null;
    final escapedAction = _escapeHTMLAttribute(url.toString());
    final sortedKeys = parameters.keys.toList()..sort();
    final inputs = sortedKeys
        .map((key) {
          final k = _escapeHTMLAttribute(key);
          final v = _escapeHTMLAttribute(parameters[key]!);
          return '<input type="hidden" name="$k" value="$v">';
        })
        .join('\n');

    return '''
<!doctype html>
<html>
<head><meta charset="utf-8"></head>
<body onload="document.forms[0].submit()">
<form method="POST" action="$escapedAction">
$inputs
</form>
</body>
</html>''';
  }

  static String _escapeHTMLAttribute(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('"', '&quot;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  @override
  bool operator ==(Object other) =>
      other is SourceBrowserNavigationAction &&
      other.url == url &&
      other.method == method &&
      mapEquals(other.headers, headers) &&
      mapEquals(other.parameters, parameters) &&
      listEquals(other.body, body);

  @override
  int get hashCode => Object.hash(
    url,
    method,
    Object.hashAllUnordered(
      headers.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      parameters.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    body == null ? null : Object.hashAll(body!),
  );
}

/// Request template materialization helpers matching Swift `extension SourceRequestTemplate`.
extension SourceRequestTemplateBuilder on SourceRequestTemplate {
  /// Materializes a concrete request/navigation descriptor for a search [keyword].
  SourceBrowserNavigationAction buildAction({
    required String keyword,
    String? effectiveUserAgent,
  }) {
    final encodedKeyword = formURLEncode(keyword);
    var resolvedURLString = urlTemplate
        .replaceAll('{keyword}', encodedKeyword)
        .replaceAll('{rawKeyword}', keyword);

    final urlAlreadyReplacedKeyword =
        urlTemplate.contains('{keyword}') ||
        urlTemplate.contains('{rawKeyword}');

    final allParameters = Map<String, String>.from(extraParams);
    if (keywordParam != null && !urlAlreadyReplacedKeyword) {
      allParameters[keywordParam!] = keyword;
    }

    final finalHeaders = Map<String, String>.from(headers);
    if (effectiveUserAgent != null &&
        !_hasHeaderIgnoreCase(finalHeaders, 'User-Agent')) {
      finalHeaders['User-Agent'] = effectiveUserAgent;
    }

    switch (method) {
      case SourceHTTPMethod.get:
        if (allParameters.isNotEmpty) {
          final parsed = SourceURLResolver.resolve(resolvedURLString);
          if (parsed == null) {
            throw SourceParserError.invalidRequestConfiguration(
              "Invalid search URL: '$resolvedURLString'.",
            );
          }
          final sortedKeys = allParameters.keys.toList()..sort();
          final queryPairs = <String>[
            if (parsed.query.isNotEmpty) parsed.query,
            for (final key in sortedKeys)
              '${formURLEncode(key)}=${formURLEncode(allParameters[key]!)}',
          ];
          final rebuilt = parsed.replace(query: queryPairs.join('&'));
          resolvedURLString = rebuilt.toString();
        }

        final finalURL = SourceURLResolver.resolve(resolvedURLString);
        if (finalURL == null) {
          throw SourceParserError.invalidRequestConfiguration(
            "Invalid resolved GET URL: '$resolvedURLString'.",
          );
        }
        return SourceBrowserNavigationAction(
          url: finalURL,
          method: SourceHTTPMethod.get,
          headers: Map.unmodifiable(finalHeaders),
          parameters: Map.unmodifiable(allParameters),
        );

      case SourceHTTPMethod.post:
        final finalURL = SourceURLResolver.resolve(resolvedURLString);
        if (finalURL == null) {
          throw SourceParserError.invalidRequestConfiguration(
            "Invalid resolved POST URL: '$resolvedURLString'.",
          );
        }

        final Uint8List bodyBytes;
        switch (bodyEncoding) {
          case SourceBodyEncoding.form:
            if (!_hasHeaderIgnoreCase(finalHeaders, 'Content-Type')) {
              finalHeaders['Content-Type'] =
                  'application/x-www-form-urlencoded; charset=utf-8';
            }
            final sortedKeys = allParameters.keys.toList()..sort();
            final encodedPairs = sortedKeys
                .map(
                  (k) =>
                      '${formURLEncode(k)}=${formURLEncode(allParameters[k]!)}',
                )
                .join('&');
            bodyBytes = Uint8List.fromList(utf8.encode(encodedPairs));

          case SourceBodyEncoding.json:
            if (!_hasHeaderIgnoreCase(finalHeaders, 'Content-Type')) {
              finalHeaders['Content-Type'] = 'application/json; charset=utf-8';
            }
            if (bodyTemplate != null) {
              final jsonEscapedKeyword = _escapeJSONStringContent(keyword);
              final rendered = bodyTemplate!
                  .replaceAll('{keyword}', jsonEscapedKeyword)
                  .replaceAll('{rawKeyword}', keyword);
              bodyBytes = Uint8List.fromList(utf8.encode(rendered));
            } else {
              final sortedKeys = allParameters.keys.toList()..sort();
              final sortedMap = {
                for (final k in sortedKeys) k: allParameters[k],
              };
              bodyBytes = Uint8List.fromList(
                utf8.encode(jsonEncode(sortedMap)),
              );
            }

          case SourceBodyEncoding.raw:
            final rendered = (bodyTemplate ?? '')
                .replaceAll('{keyword}', encodedKeyword)
                .replaceAll('{rawKeyword}', keyword);
            bodyBytes = Uint8List.fromList(utf8.encode(rendered));
        }

        return SourceBrowserNavigationAction(
          url: finalURL,
          method: SourceHTTPMethod.post,
          headers: Map.unmodifiable(finalHeaders),
          parameters: Map.unmodifiable(allParameters),
          body: bodyBytes,
        );
    }
  }

  /// RFC 3986 unreserved-safe percent-encoding matching Swift's `formURLEncode`.
  static String formURLEncode(String text) {
    final bytes = utf8.encode(text);
    final buffer = StringBuffer();
    for (final byte in bytes) {
      final isUnreserved =
          (byte >= 0x41 && byte <= 0x5A) || // A-Z
          (byte >= 0x61 && byte <= 0x7A) || // a-z
          (byte >= 0x30 && byte <= 0x39) || // 0-9
          byte == 0x2D || // -
          byte == 0x2E || // .
          byte == 0x5F || // _
          byte == 0x7E; // ~
      if (isUnreserved) {
        buffer.writeCharCode(byte);
      } else {
        buffer.write('%');
        buffer.write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return buffer.toString();
  }

  static bool _hasHeaderIgnoreCase(Map<String, String> headers, String name) {
    final lower = name.toLowerCase();
    return headers.keys.any((k) => k.toLowerCase() == lower);
  }

  static String _escapeJSONStringContent(String text) {
    final quoted = jsonEncode(text);
    if (quoted.length >= 2) {
      return quoted.substring(1, quoted.length - 1);
    }
    return text;
  }
}

/// Information required by the host UI to present WebView captcha/cookie verification.
class SourceCookieChallenge {
  final String packageName;
  final String sourceName;
  final Uri verificationURL;
  final String userAgent;
  final String? reason;

  const SourceCookieChallenge({
    required this.packageName,
    required this.sourceName,
    required this.verificationURL,
    required this.userAgent,
    this.reason,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceCookieChallenge &&
      other.packageName == packageName &&
      other.sourceName == sourceName &&
      other.verificationURL == verificationURL &&
      other.userAgent == userAgent &&
      other.reason == reason;

  @override
  int get hashCode =>
      Object.hash(packageName, sourceName, verificationURL, userAgent, reason);
}

// MARK: - Feature 1: Search Models

/// Minimal structured search entry returned by a native search parser.
class SourceSearchItem {
  final String title;
  final Uri detailURL;

  const SourceSearchItem({required this.title, required this.detailURL});

  Map<String, Object?> toJson() => {
    'title': title,
    'detailURL': detailURL.toString(),
  };

  factory SourceSearchItem.fromJson(Map<String, Object?> json) =>
      SourceSearchItem(
        title: json['title'] as String,
        detailURL: Uri.parse(json['detailURL'] as String),
      );

  @override
  bool operator ==(Object other) =>
      other is SourceSearchItem &&
      other.title == title &&
      other.detailURL == detailURL;

  @override
  int get hashCode => Object.hash(title, detailURL);
}

/// Result of invoking Feature 1 (`search`).
sealed class SourceSearchOutcome {
  const SourceSearchOutcome();

  /// Module does not implement native search; load the returned request in the in-app WebView.
  const factory SourceSearchOutcome.openInBrowser(
    SourceBrowserNavigationAction action,
  ) = SourceSearchOpenInBrowser;

  /// Native search requires valid cookies; present a WebView for [SourceCookieChallenge].
  const factory SourceSearchOutcome.requiresCookieVerification(
    SourceCookieChallenge challenge,
  ) = SourceSearchRequiresCookieVerification;

  /// Native search succeeded with parsed entries.
  const factory SourceSearchOutcome.results(List<SourceSearchItem> items) =
      SourceSearchResults;

  /// Native search reported a module-defined user-facing message.
  const factory SourceSearchOutcome.failure({
    required SourceSearchFailureReason reason,
    required String message,
  }) = SourceSearchFailure;
}

final class SourceSearchOpenInBrowser extends SourceSearchOutcome {
  final SourceBrowserNavigationAction action;
  const SourceSearchOpenInBrowser(this.action);

  @override
  bool operator ==(Object other) =>
      other is SourceSearchOpenInBrowser && other.action == action;

  @override
  int get hashCode => action.hashCode;
}

final class SourceSearchRequiresCookieVerification extends SourceSearchOutcome {
  final SourceCookieChallenge challenge;
  const SourceSearchRequiresCookieVerification(this.challenge);

  @override
  bool operator ==(Object other) =>
      other is SourceSearchRequiresCookieVerification &&
      other.challenge == challenge;

  @override
  int get hashCode => challenge.hashCode;
}

final class SourceSearchResults extends SourceSearchOutcome {
  final List<SourceSearchItem> items;
  const SourceSearchResults(this.items);

  @override
  bool operator ==(Object other) =>
      other is SourceSearchResults && listEquals(other.items, items);

  @override
  int get hashCode => Object.hashAll(items);
}

final class SourceSearchFailure extends SourceSearchOutcome {
  final SourceSearchFailureReason reason;
  final String message;
  const SourceSearchFailure({required this.reason, required this.message});

  @override
  bool operator ==(Object other) =>
      other is SourceSearchFailure &&
      other.reason == reason &&
      other.message == message;

  @override
  int get hashCode => Object.hash(reason, message);
}

// MARK: - Feature 2: Episode List Models

/// A single episode entry with its title and play page URL.
class SourceEpisode {
  final String title;
  final Uri playPageURL;

  const SourceEpisode({required this.title, required this.playPageURL});

  Map<String, Object?> toJson() => {
    'title': title,
    'playPageURL': playPageURL.toString(),
  };

  factory SourceEpisode.fromJson(Map<String, Object?> json) => SourceEpisode(
    title: json['title'] as String,
    playPageURL: Uri.parse(json['playPageURL'] as String),
  );

  @override
  bool operator ==(Object other) =>
      other is SourceEpisode &&
      other.title == title &&
      other.playPageURL == playPageURL;

  @override
  int get hashCode => Object.hash(title, playPageURL);
}

/// An optional episode group within a play line (e.g. `"正片"`, `"OVA"`).
/// [name] is `null` when the site does not group episodes.
class SourceEpisodeGroup {
  final String? name;
  final List<SourceEpisode> episodes;

  const SourceEpisodeGroup({this.name, required this.episodes});

  Map<String, Object?> toJson() => {
    'name': name,
    'episodes': episodes.map((e) => e.toJson()).toList(),
  };

  factory SourceEpisodeGroup.fromJson(Map<String, Object?> json) =>
      SourceEpisodeGroup(
        name: json['name'] as String?,
        episodes: (json['episodes'] as List<Object?>)
            .cast<Map<String, Object?>>()
            .map(SourceEpisode.fromJson)
            .toList(),
      );

  @override
  bool operator ==(Object other) =>
      other is SourceEpisodeGroup &&
      other.name == name &&
      listEquals(other.episodes, episodes);

  @override
  int get hashCode => Object.hash(name, Object.hashAll(episodes));
}

/// An optional play line / route (e.g. `"线路一"`, `"备用线路"`).
/// [name] is `null` when the site does not distinguish play lines.
class SourcePlayLine {
  final String? name;
  final List<SourceEpisodeGroup> groups;

  const SourcePlayLine({this.name, required this.groups});

  List<SourceEpisode> get allEpisodes =>
      groups.expand((g) => g.episodes).toList(growable: false);

  Map<String, Object?> toJson() => {
    'name': name,
    'groups': groups.map((g) => g.toJson()).toList(),
  };

  factory SourcePlayLine.fromJson(Map<String, Object?> json) => SourcePlayLine(
    name: json['name'] as String?,
    groups: (json['groups'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(SourceEpisodeGroup.fromJson)
        .toList(),
  );

  @override
  bool operator ==(Object other) =>
      other is SourcePlayLine &&
      other.name == name &&
      listEquals(other.groups, groups);

  @override
  int get hashCode => Object.hash(name, Object.hashAll(groups));
}

/// Structured episode catalog returned by Feature 2 (`episodes`).
class SourceEpisodeCatalog {
  final List<SourcePlayLine> lines;

  const SourceEpisodeCatalog({required this.lines});

  /// `true` when at least one play line provides an explicit line name.
  bool get hasNamedLines => lines.any((l) => l.name?.isNotEmpty == true);

  /// `true` when at least one episode group provides an explicit group name.
  bool get hasNamedGroups =>
      lines.any((line) => line.groups.any((g) => g.name?.isNotEmpty == true));

  /// Flattened list of all episodes across all play lines and groups.
  List<SourceEpisode> get allEpisodes =>
      lines.expand((l) => l.allEpisodes).toList(growable: false);

  Map<String, Object?> toJson() => {
    'lines': lines.map((l) => l.toJson()).toList(),
  };

  factory SourceEpisodeCatalog.fromJson(Map<String, Object?> json) =>
      SourceEpisodeCatalog(
        lines: (json['lines'] as List<Object?>)
            .cast<Map<String, Object?>>()
            .map(SourcePlayLine.fromJson)
            .toList(),
      );

  @override
  bool operator ==(Object other) =>
      other is SourceEpisodeCatalog && listEquals(other.lines, lines);

  @override
  int get hashCode => Object.hashAll(lines);
}

/// Result of invoking Feature 2 (`episodes`).
sealed class SourceEpisodesOutcome {
  const SourceEpisodesOutcome();

  /// Module does not implement native episode parsing; load `detailURL` in the in-app WebView.
  const factory SourceEpisodesOutcome.openInBrowser(
    SourceBrowserNavigationAction action,
  ) = SourceEpisodesOpenInBrowser;

  /// Site requested cookie verification while loading episode data.
  const factory SourceEpisodesOutcome.requiresCookieVerification(
    SourceCookieChallenge challenge,
  ) = SourceEpisodesRequiresCookieVerification;

  /// Native episode parsing succeeded.
  const factory SourceEpisodesOutcome.catalog(SourceEpisodeCatalog catalog) =
      SourceEpisodesCatalog;
}

final class SourceEpisodesOpenInBrowser extends SourceEpisodesOutcome {
  final SourceBrowserNavigationAction action;
  const SourceEpisodesOpenInBrowser(this.action);

  @override
  bool operator ==(Object other) =>
      other is SourceEpisodesOpenInBrowser && other.action == action;

  @override
  int get hashCode => action.hashCode;
}

final class SourceEpisodesRequiresCookieVerification
    extends SourceEpisodesOutcome {
  final SourceCookieChallenge challenge;
  const SourceEpisodesRequiresCookieVerification(this.challenge);

  @override
  bool operator ==(Object other) =>
      other is SourceEpisodesRequiresCookieVerification &&
      other.challenge == challenge;

  @override
  int get hashCode => challenge.hashCode;
}

final class SourceEpisodesCatalog extends SourceEpisodesOutcome {
  final SourceEpisodeCatalog catalog;
  const SourceEpisodesCatalog(this.catalog);

  @override
  bool operator ==(Object other) =>
      other is SourceEpisodesCatalog && other.catalog == catalog;

  @override
  int get hashCode => catalog.hashCode;
}

// MARK: - Feature 3: Native Video URL Models

/// Resolved playable stream URL (plus optional playback HTTP headers such as `Referer` or `User-Agent`).
class SourceVideoStream {
  final Uri url;
  final Map<String, String> headers;

  const SourceVideoStream({required this.url, this.headers = const {}});

  Map<String, Object?> toJson() => {'url': url.toString(), 'headers': headers};

  factory SourceVideoStream.fromJson(Map<String, Object?> json) =>
      SourceVideoStream(
        url: Uri.parse(json['url'] as String),
        headers: (json['headers'] as Map<String, Object?>? ?? const {}).map(
          (k, v) => MapEntry(k, v.toString()),
        ),
      );

  @override
  bool operator ==(Object other) =>
      other is SourceVideoStream &&
      other.url == url &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode => Object.hash(
    url,
    Object.hashAllUnordered(
      headers.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

/// Result of invoking Feature 3 (`video`).
sealed class SourceVideoOutcome {
  const SourceVideoOutcome();

  /// Module does not implement native video URL extraction; load `playPageURL` in the in-app WebView.
  const factory SourceVideoOutcome.openInBrowser(
    SourceBrowserNavigationAction action,
  ) = SourceVideoOpenInBrowser;

  /// Site requested cookie verification while loading video data.
  const factory SourceVideoOutcome.requiresCookieVerification(
    SourceCookieChallenge challenge,
  ) = SourceVideoRequiresCookieVerification;

  /// Native video extraction succeeded with a playable URL.
  const factory SourceVideoOutcome.stream(SourceVideoStream stream) =
      SourceVideoStreamOutcome;
}

final class SourceVideoOpenInBrowser extends SourceVideoOutcome {
  final SourceBrowserNavigationAction action;
  const SourceVideoOpenInBrowser(this.action);

  @override
  bool operator ==(Object other) =>
      other is SourceVideoOpenInBrowser && other.action == action;

  @override
  int get hashCode => action.hashCode;
}

final class SourceVideoRequiresCookieVerification extends SourceVideoOutcome {
  final SourceCookieChallenge challenge;
  const SourceVideoRequiresCookieVerification(this.challenge);

  @override
  bool operator ==(Object other) =>
      other is SourceVideoRequiresCookieVerification &&
      other.challenge == challenge;

  @override
  int get hashCode => challenge.hashCode;
}

final class SourceVideoStreamOutcome extends SourceVideoOutcome {
  final SourceVideoStream stream;
  const SourceVideoStreamOutcome(this.stream);

  @override
  bool operator ==(Object other) =>
      other is SourceVideoStreamOutcome && other.stream == stream;

  @override
  int get hashCode => stream.hashCode;
}

// MARK: - Unpacked Source Package

/// Unpacked, validated representation of a search source `.zip` module.
class SourcePackage {
  final SourceManifest manifest;
  final SourceZipArchive archive;
  final Uint8List? iconData;
  final Uri? remoteIconURL;
  final String? entryScriptSource;
  final List<SourceWebViewUserScript> webViewUserScripts;

  const SourcePackage({
    required this.manifest,
    required this.archive,
    this.iconData,
    this.remoteIconURL,
    this.entryScriptSource,
    this.webViewUserScripts = const [],
  });

  /// Returns all packaged WebView user scripts configured for the given fallback [stage],
  /// preserving their declaration order in `manifest.yaml`.
  List<SourceWebViewUserScript> webViewScriptsFor(
    SourceWebViewFallbackStage stage,
  ) => webViewUserScripts
      .where((script) => script.config.appliesTo(stage))
      .toList(growable: false);

  /// Returns all `.js` files inside the module root keyed by normalized relative path.
  Map<String, String> allPackagedJavaScriptFiles() {
    final result = <String, String>{};
    for (final entry in archive.moduleFiles().entries) {
      if (entry.key.toLowerCase().endsWith('.js')) {
        try {
          result[entry.key] = utf8.decode(entry.value);
        } on FormatException {
          // Skip non-UTF-8 assets; `require` will raise an error if explicitly loaded.
        }
      }
    }
    return result;
  }

  /// Unpacks, validates, checks parser version compatibility, and optionally verifies
  /// cryptographic signatures for a search source `.zip` archive in memory.
  static Future<SourcePackage> loadFromZipData(
    Uint8List data, {
    SourceSemanticVersion currentParserVersion =
        BgmSourceParser.semanticVersion,
    bool validateCompatibility = true,
    bool verifyCryptographicSignature = true,
    SourceZipExtractionLimits limits = SourceZipExtractionLimits.standard,
  }) async {
    final archive = SourceZipArchive.fromBytes(data, limits: limits);
    final String manifestText;
    try {
      manifestText = utf8.decode(archive.manifestData);
    } on FormatException {
      throw SourceParserError.invalidManifest(
        'Manifest file is not valid UTF-8.',
      );
    }
    final manifest = SourceManifest.parse(manifestText);

    if (validateCompatibility &&
        !manifest.parserVersionRange.contains(currentParserVersion)) {
      throw SourceParserError.incompatibleParserVersion(
        requiredRange: manifest.compatibleParserVersion,
        currentVersion: currentParserVersion.toString(),
      );
    }

    // Resolve icon (either packaged file inside ZIP or external http(s) URL).
    Uint8List? iconData;
    Uri? remoteIconURL;
    final iconSpec = manifest.icon;
    if (iconSpec != null) {
      final lowerIcon = iconSpec.toLowerCase();
      if (lowerIcon.startsWith('http://') || lowerIcon.startsWith('https://')) {
        remoteIconURL = SourceURLResolver.resolve(iconSpec);
      } else {
        final bytes = archive.dataForRelativePath(iconSpec);
        if (bytes == null) {
          throw SourceParserError.invalidManifest(
            "Icon file '$iconSpec' declared in manifest was not found in ZIP archive.",
          );
        }
        iconData = bytes;
      }
    }

    // Load entry JavaScript file if any native/JS feature is enabled (or if the script file exists).
    final String? entryScriptSource;
    final scriptText = archive.utf8StringForRelativePath(manifest.scriptPath);
    if (scriptText != null) {
      entryScriptSource = scriptText;
    } else if (manifest.requiresJavaScriptRuntime) {
      throw SourceParserError.missingScriptFile(manifest.scriptPath);
    } else {
      entryScriptSource = null;
    }

    // Load dedicated WebView user scripts declared in `manifest.webView.scripts`.
    final webViewUserScripts = <SourceWebViewUserScript>[];
    for (final scriptConfig in manifest.webView.scripts) {
      final scriptSource = archive.utf8StringForRelativePath(scriptConfig.path);
      if (scriptSource == null) {
        throw SourceParserError.missingScriptFile(scriptConfig.path);
      }
      webViewUserScripts.add(
        SourceWebViewUserScript(
          packageName: manifest.packageName,
          config: scriptConfig,
          source: scriptSource,
        ),
      );
    }

    final package = SourcePackage(
      manifest: manifest,
      archive: archive,
      iconData: iconData,
      remoteIconURL: remoteIconURL,
      entryScriptSource: entryScriptSource,
      webViewUserScripts: List.unmodifiable(webViewUserScripts),
    );

    if (verifyCryptographicSignature) {
      await SourceSignatureVerifier.verifyPackageIntegrity(package);
    }

    return package;
  }

  /// Unpacks and validates a search source `.zip` file at [file].
  static Future<SourcePackage> loadFromZipFile(
    File file, {
    SourceSemanticVersion currentParserVersion =
        BgmSourceParser.semanticVersion,
    bool validateCompatibility = true,
    bool verifyCryptographicSignature = true,
    SourceZipExtractionLimits limits = SourceZipExtractionLimits.standard,
  }) async {
    final Uint8List data;
    try {
      data = await file.readAsBytes();
    } catch (error) {
      throw SourceParserError.invalidZipArchive(error.toString());
    }
    return loadFromZipData(
      data,
      currentParserVersion: currentParserVersion,
      validateCompatibility: validateCompatibility,
      verifyCryptographicSignature: verifyCryptographicSignature,
      limits: limits,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SourcePackage &&
      other.manifest == manifest &&
      other.archive == archive &&
      listEquals(other.iconData, iconData) &&
      other.remoteIconURL == remoteIconURL &&
      other.entryScriptSource == entryScriptSource &&
      listEquals(other.webViewUserScripts, webViewUserScripts);

  @override
  int get hashCode => Object.hash(
    manifest,
    archive,
    iconData == null ? null : Object.hashAll(iconData!),
    remoteIconURL,
    entryScriptSource,
    Object.hashAll(webViewUserScripts),
  );
}
