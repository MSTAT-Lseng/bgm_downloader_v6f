// BgmSourceParser
// Manifest schema models, parser, and validation rules.

import 'package:flutter/foundation.dart';

import 'SourceModels.dart';
import 'SourceParserError.dart';
import 'SourceValue.dart';
import 'SourceVersionRange.dart';
import 'SourceWebViewScript.dart';
import 'SourceYAMLParser.dart';
import 'SourceZipArchive.dart';

/// HTTP method supported by search source request templates and browser navigation actions.
enum SourceHTTPMethod {
  get('GET'),
  post('POST');

  final String rawValue;
  const SourceHTTPMethod(this.rawValue);

  static SourceHTTPMethod? fromRaw(String raw) => switch (raw.toUpperCase()) {
    'GET' => SourceHTTPMethod.get,
    'POST' => SourceHTTPMethod.post,
    _ => null,
  };
}

/// Request body encoding for `POST` templates.
enum SourceBodyEncoding {
  form,
  json,
  raw;

  static SourceBodyEncoding? fromRaw(String raw) => switch (raw.toLowerCase()) {
    'form' => SourceBodyEncoding.form,
    'json' => SourceBodyEncoding.json,
    'raw' => SourceBodyEncoding.raw,
    _ => null,
  };
}

/// Publisher signature metadata declared in `manifest.yaml`.
///
/// Supports two modes:
/// 1. [SourceTokenSignature]: Publisher fingerprint/token string pinned across updates.
/// 2. [SourceEd25519Signature]: Cryptographic Ed25519 public key (Base64 or hex,
///    either 32-byte raw or 44-byte SPKI DER), verified against either a detached
///    `SIGNATURE` file in the ZIP or an inline `signature` value.
sealed class SourceSignatureInfo {
  const SourceSignatureInfo();

  const factory SourceSignatureInfo.token(String value) = SourceTokenSignature;
  const factory SourceSignatureInfo.ed25519({
    required String publicKey,
    String? signature,
  }) = SourceEd25519Signature;
}

final class SourceTokenSignature extends SourceSignatureInfo {
  final String value;
  const SourceTokenSignature(this.value);

  @override
  bool operator ==(Object other) =>
      other is SourceTokenSignature && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

final class SourceEd25519Signature extends SourceSignatureInfo {
  final String publicKey;
  final String? signature;
  const SourceEd25519Signature({required this.publicKey, this.signature});

  @override
  bool operator ==(Object other) =>
      other is SourceEd25519Signature &&
      other.publicKey == publicKey &&
      other.signature == signature;

  @override
  int get hashCode => Object.hash(publicKey, signature);
}

/// Declarative HTTP request template used for search requests (both browser-jump and native fetch modes).
class SourceRequestTemplate {
  final String urlTemplate;
  final SourceHTTPMethod method;
  final String? keywordParam;
  final Map<String, String> extraParams;
  final SourceBodyEncoding bodyEncoding;
  final String? bodyTemplate;
  final Map<String, String> headers;
  final String? encoding;

  const SourceRequestTemplate({
    required this.urlTemplate,
    this.method = SourceHTTPMethod.get,
    this.keywordParam,
    this.extraParams = const {},
    this.bodyEncoding = SourceBodyEncoding.form,
    this.bodyTemplate,
    this.headers = const {},
    this.encoding,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceRequestTemplate &&
      other.urlTemplate == urlTemplate &&
      other.method == method &&
      other.keywordParam == keywordParam &&
      mapEquals(other.extraParams, extraParams) &&
      other.bodyEncoding == bodyEncoding &&
      other.bodyTemplate == bodyTemplate &&
      mapEquals(other.headers, headers) &&
      other.encoding == encoding;

  @override
  int get hashCode => Object.hash(
    urlTemplate,
    method,
    keywordParam,
    Object.hashAllUnordered(
      extraParams.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    bodyEncoding,
    bodyTemplate,
    Object.hashAllUnordered(
      headers.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    encoding,
  );
}

/// Cookie verification settings declared under `features.search.cookieVerification`.
class SourceCookieVerificationConfig {
  final Uri url;

  const SourceCookieVerificationConfig({required this.url});

  @override
  bool operator ==(Object other) =>
      other is SourceCookieVerificationConfig && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// Category of a search failure or non-result state for customizing user-facing search feedback messages.
enum SourceSearchFailureReason {
  /// Search completed without error, but returned zero items.
  empty('empty'),

  /// Search requires interactive cookie/captcha verification before proceeding.
  cookieVerification('cookieVerification'),

  /// Search still requires cookie verification immediately after a verification attempt.
  cookieVerificationRetry('cookieVerificationRetry'),

  /// Search failed due to a network error, script error, invalid output, or explicit module failure.
  error('error');

  final String rawValue;
  const SourceSearchFailureReason(this.rawValue);
}

/// Optional static user-facing messages configured under `features.search.messages` in `manifest.yaml`.
class SourceSearchMessagesConfig {
  final String? empty;
  final String? cookieVerification;
  final String? cookieVerificationRetry;
  final String? error;

  const SourceSearchMessagesConfig({
    this.empty,
    this.cookieVerification,
    this.cookieVerificationRetry,
    this.error,
  });

  String? messageFor(SourceSearchFailureReason reason) => switch (reason) {
    SourceSearchFailureReason.empty => empty,
    SourceSearchFailureReason.cookieVerification => cookieVerification,
    SourceSearchFailureReason.cookieVerificationRetry =>
      cookieVerificationRetry,
    SourceSearchFailureReason.error => error,
  };

  @override
  bool operator ==(Object other) =>
      other is SourceSearchMessagesConfig &&
      other.empty == empty &&
      other.cookieVerification == cookieVerification &&
      other.cookieVerificationRetry == cookieVerificationRetry &&
      other.error == error;

  @override
  int get hashCode =>
      Object.hash(empty, cookieVerification, cookieVerificationRetry, error);
}

/// Feature 1 configuration: Search (`features.search`, required for all modules).
class SourceSearchFeatureConfig {
  final bool supportsNativeSearch;
  final bool requiresCookieVerification;
  final String? userAgent;
  final SourceRequestTemplate request;
  final SourceCookieVerificationConfig? cookieVerification;
  final bool skipInitialFetch;
  final String function;

  /// Optional explicit JS hook function name for formatting search failures
  /// (falls back to `"formatSearchFailure"` by convention if omitted).
  final String? failureMessageFunction;

  /// Optional static user-facing messages for search failure / empty / verification states.
  final SourceSearchMessagesConfig messages;

  const SourceSearchFeatureConfig({
    required this.supportsNativeSearch,
    this.requiresCookieVerification = false,
    this.userAgent,
    required this.request,
    this.cookieVerification,
    this.skipInitialFetch = false,
    this.function = 'parseSearch',
    this.failureMessageFunction,
    this.messages = const SourceSearchMessagesConfig(),
  });

  @override
  bool operator ==(Object other) =>
      other is SourceSearchFeatureConfig &&
      other.supportsNativeSearch == supportsNativeSearch &&
      other.requiresCookieVerification == requiresCookieVerification &&
      other.userAgent == userAgent &&
      other.request == request &&
      other.cookieVerification == cookieVerification &&
      other.skipInitialFetch == skipInitialFetch &&
      other.function == function &&
      other.failureMessageFunction == failureMessageFunction &&
      other.messages == messages;

  @override
  int get hashCode => Object.hash(
    supportsNativeSearch,
    requiresCookieVerification,
    userAgent,
    request,
    cookieVerification,
    skipInitialFetch,
    function,
    failureMessageFunction,
    messages,
  );
}

/// Feature 2 configuration: Episode list parsing (`features.episodes`, optional;
/// defaults to in-app WebView fallback when omitted).
class SourceEpisodesFeatureConfig {
  final bool supportsNativeEpisodes;
  final String? userAgent;
  final Map<String, String> headers;
  final String? encoding;
  final bool skipInitialFetch;
  final String function;

  const SourceEpisodesFeatureConfig({
    required this.supportsNativeEpisodes,
    this.userAgent,
    this.headers = const {},
    this.encoding,
    this.skipInitialFetch = false,
    this.function = 'parseEpisodes',
  });

  @override
  bool operator ==(Object other) =>
      other is SourceEpisodesFeatureConfig &&
      other.supportsNativeEpisodes == supportsNativeEpisodes &&
      other.userAgent == userAgent &&
      mapEquals(other.headers, headers) &&
      other.encoding == encoding &&
      other.skipInitialFetch == skipInitialFetch &&
      other.function == function;

  @override
  int get hashCode => Object.hash(
    supportsNativeEpisodes,
    userAgent,
    Object.hashAllUnordered(
      headers.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    encoding,
    skipInitialFetch,
    function,
  );
}

/// Feature 3 configuration: Native video URL parsing (`features.video`, optional;
/// defaults to in-app WebView fallback when omitted).
class SourceVideoFeatureConfig {
  final bool supportsNativeVideo;
  final String? userAgent;
  final Map<String, String> headers;
  final String? encoding;
  final bool skipInitialFetch;
  final String function;

  const SourceVideoFeatureConfig({
    required this.supportsNativeVideo,
    this.userAgent,
    this.headers = const {},
    this.encoding,
    this.skipInitialFetch = false,
    this.function = 'parseVideo',
  });

  @override
  bool operator ==(Object other) =>
      other is SourceVideoFeatureConfig &&
      other.supportsNativeVideo == supportsNativeVideo &&
      other.userAgent == userAgent &&
      mapEquals(other.headers, headers) &&
      other.encoding == encoding &&
      other.skipInitialFetch == skipInitialFetch &&
      other.function == function;

  @override
  int get hashCode => Object.hash(
    supportsNativeVideo,
    userAgent,
    Object.hashAllUnordered(
      headers.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    encoding,
    skipInitialFetch,
    function,
  );
}

/// Extensible custom feature configuration declared under `features.<customKey>`.
class SourceExtensionFeatureConfig {
  final String name;
  final String function;
  final String? userAgent;
  final Map<String, SourceValue> options;

  const SourceExtensionFeatureConfig({
    required this.name,
    required this.function,
    this.userAgent,
    this.options = const {},
  });

  @override
  bool operator ==(Object other) =>
      other is SourceExtensionFeatureConfig &&
      other.name == name &&
      other.function == function &&
      other.userAgent == userAgent &&
      mapEquals(other.options, options);

  @override
  int get hashCode => Object.hash(
    name,
    function,
    userAgent,
    Object.hashAllUnordered(
      options.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

/// Container of all declared capabilities under `features`.
class SourceFeaturesConfig {
  final SourceSearchFeatureConfig search;
  final SourceEpisodesFeatureConfig? episodes;
  final SourceVideoFeatureConfig? video;
  final Map<String, SourceExtensionFeatureConfig> extensions;

  const SourceFeaturesConfig({
    required this.search,
    this.episodes,
    this.video,
    this.extensions = const {},
  });

  @override
  bool operator ==(Object other) =>
      other is SourceFeaturesConfig &&
      other.search == search &&
      other.episodes == episodes &&
      other.video == video &&
      mapEquals(other.extensions, extensions);

  @override
  int get hashCode => Object.hash(
    search,
    episodes,
    video,
    Object.hashAllUnordered(
      extensions.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

/// Validated metadata and feature specification parsed from `manifest.yaml` / `manifest.yml`.
class SourceManifest {
  // MARK: - Basic Properties
  final String name;
  final String? icon;
  final String packageName;
  final String versionName;
  final int versionCode;
  final String compatibleParserVersion;
  final SourceVersionRange parserVersionRange;
  final String description;
  final String developer;
  final SourceSignatureInfo? signature;
  final Uri? updateURL;
  final Uri? developerURL;
  final Uri? homepageURL;

  // MARK: - Runtime & Extensibility
  final String scriptPath;
  final String? userAgent;
  final SourceWebViewConfig webView;
  final Map<String, SourceValue> extra;
  final SourceFeaturesConfig features;

  /// Raw parsed YAML dictionary preserved for script inspection (`env.manifest`).
  final Map<String, SourceValue> rawRepresentation;

  const SourceManifest({
    required this.name,
    this.icon,
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.compatibleParserVersion,
    required this.parserVersionRange,
    required this.description,
    required this.developer,
    this.signature,
    this.updateURL,
    this.developerURL,
    this.homepageURL,
    this.scriptPath = 'script.js',
    this.userAgent,
    this.webView = const SourceWebViewConfig(),
    this.extra = const {},
    required this.features,
    this.rawRepresentation = const {},
  });

  /// Whether any configured feature requires loading and executing JavaScript code.
  bool get requiresJavaScriptRuntime {
    if (features.search.supportsNativeSearch ||
        features.search.requiresCookieVerification ||
        features.search.failureMessageFunction != null) {
      return true;
    }
    if (features.episodes?.supportsNativeEpisodes == true) return true;
    if (features.video?.supportsNativeVideo == true) return true;
    if (features.extensions.isNotEmpty) return true;
    return false;
  }

  /// Parses and validates a [SourceManifest] from raw YAML text.
  static SourceManifest parse(String yamlText) {
    final rootValue = SourceYAMLParser.parse(yamlText);
    return decode(rootValue);
  }

  /// Decodes and validates a [SourceManifest] from a parsed [SourceValue].
  static SourceManifest decode(SourceValue value) {
    final root = value.objectValue;
    if (root == null) {
      throw SourceParserError.invalidManifest(
        'Root YAML node must be a mapping.',
      );
    }

    final name = _requireNonEmptyString('name', root);
    final icon = _optionalNonEmptyString('icon', root);

    final packageName = _requireNonEmptyString('packageName', root);
    if (!_isValidPackageName(packageName)) {
      throw SourceParserError.invalidManifest(
        "Invalid 'packageName' ('$packageName'). Expected reverse-DNS identifier such as 'com.example.source'.",
      );
    }

    final versionName = _requireCoercedString('versionName', root);
    final versionCode = root['versionCode']?.intValue;
    if (versionCode == null || versionCode < 1) {
      throw SourceParserError.invalidManifest(
        "'versionCode' must be an integer >= 1.",
      );
    }

    final compatibleParserVersion = _requireCoercedString(
      'compatibleParserVersion',
      root,
    );
    final parserVersionRange = SourceVersionRange.tryParse(
      compatibleParserVersion,
    );
    if (parserVersionRange == null) {
      throw SourceParserError.invalidManifest(
        "Invalid 'compatibleParserVersion' SemVer range: '$compatibleParserVersion'.",
      );
    }

    final description = root['description']?.coercedStringValue?.trim() ?? '';
    final developer = _requireNonEmptyString('developer', root);
    final signature = _parseSignature(root['signature']);

    final updateURL = _parseOptionalHTTPURL('updateUrl', root);
    final developerURL = _parseOptionalHTTPURL('developerUrl', root);
    final homepageURL = _parseOptionalHTTPURL('homepageUrl', root);

    final scriptPath = _optionalNonEmptyString('script', root) ?? 'script.js';
    final userAgent = _optionalNonEmptyString('userAgent', root);
    final webView = _parseWebViewConfig(root['webView'], scriptPath);

    final featuresDict = root['features']?.objectValue;
    if (featuresDict == null) {
      throw SourceParserError.invalidManifest(
        "Missing required 'features' mapping.",
      );
    }
    final features = _parseFeatures(featuresDict);

    const knownRootKeys = {
      'name',
      'icon',
      'packageName',
      'versionName',
      'versionCode',
      'compatibleParserVersion',
      'description',
      'developer',
      'signature',
      'updateUrl',
      'developerUrl',
      'homepageUrl',
      'script',
      'userAgent',
      'webView',
      'extra',
      'features',
    };
    final extra = <String, SourceValue>{...?root['extra']?.objectValue};
    for (final entry in root.entries) {
      if (!knownRootKeys.contains(entry.key)) {
        extra[entry.key] = entry.value;
      }
    }

    return SourceManifest(
      name: name,
      icon: icon,
      packageName: packageName,
      versionName: versionName,
      versionCode: versionCode,
      compatibleParserVersion: compatibleParserVersion,
      parserVersionRange: parserVersionRange,
      description: description,
      developer: developer,
      signature: signature,
      updateURL: updateURL,
      developerURL: developerURL,
      homepageURL: homepageURL,
      scriptPath: scriptPath,
      userAgent: userAgent,
      webView: webView,
      extra: Map.unmodifiable(extra),
      features: features,
      rawRepresentation: Map.unmodifiable(root),
    );
  }

  // MARK: - Feature parsing

  static SourceFeaturesConfig _parseFeatures(Map<String, SourceValue> dict) {
    final searchObj = dict['search']?.objectValue;
    if (searchObj == null) {
      throw SourceParserError.invalidManifest(
        "Missing required 'features.search' configuration.",
      );
    }
    final search = _parseSearchFeature(searchObj);

    SourceEpisodesFeatureConfig? episodes;
    final episodesVal = dict['episodes'];
    if (episodesVal != null && !episodesVal.isNull) {
      final episodesObj = episodesVal.objectValue;
      if (episodesObj == null) {
        throw SourceParserError.invalidManifest(
          "'features.episodes' must be a mapping.",
        );
      }
      episodes = _parseEpisodesFeature(episodesObj);
    }

    SourceVideoFeatureConfig? video;
    final videoVal = dict['video'];
    if (videoVal != null && !videoVal.isNull) {
      final videoObj = videoVal.objectValue;
      if (videoObj == null) {
        throw SourceParserError.invalidManifest(
          "'features.video' must be a mapping.",
        );
      }
      video = _parseVideoFeature(videoObj);
    }

    final extensions = <String, SourceExtensionFeatureConfig>{};
    for (final entry in dict.entries) {
      final key = entry.key;
      if (key == 'search' || key == 'episodes' || key == 'video') continue;
      final extObj = entry.value.objectValue;
      if (extObj == null) continue;
      extensions[key] = SourceExtensionFeatureConfig(
        name: key,
        function: _optionalNonEmptyString('function', extObj) ?? key,
        userAgent: _optionalNonEmptyString('userAgent', extObj),
        options: Map.unmodifiable(extObj),
      );
    }

    return SourceFeaturesConfig(
      search: search,
      episodes: episodes,
      video: video,
      extensions: Map.unmodifiable(extensions),
    );
  }

  static SourceSearchFeatureConfig _parseSearchFeature(
    Map<String, SourceValue> dict,
  ) {
    final supportsNativeSearch = _parseOptionalBoolean(
      'supportsNativeSearch',
      dict,
      defaultValue: false,
      fieldPath: 'features.search.supportsNativeSearch',
    );
    final requiresCookieVerification = _parseOptionalBoolean(
      'requiresCookieVerification',
      dict,
      defaultValue: false,
      fieldPath: 'features.search.requiresCookieVerification',
    );
    if (requiresCookieVerification && !supportsNativeSearch) {
      throw SourceParserError.invalidManifest(
        "'features.search.requiresCookieVerification' can only be enabled when 'supportsNativeSearch' is true.",
      );
    }

    final requestObj = dict['request']?.objectValue;
    if (requestObj == null) {
      throw SourceParserError.invalidManifest(
        "Missing required 'features.search.request' configuration.",
      );
    }
    final request = _parseRequestTemplate(
      requestObj,
      'features.search.request',
    );

    SourceCookieVerificationConfig? cookieConfig;
    final cookieVal = dict['cookieVerification'];
    if (cookieVal != null && !cookieVal.isNull) {
      final cookieObj = cookieVal.objectValue;
      if (cookieObj == null) {
        throw SourceParserError.invalidManifest(
          "'features.search.cookieVerification' must be a mapping.",
        );
      }
      final verifyURL = _parseOptionalHTTPURL('url', cookieObj);
      if (verifyURL == null) {
        throw SourceParserError.invalidManifest(
          "Missing valid 'features.search.cookieVerification.url'.",
        );
      }
      cookieConfig = SourceCookieVerificationConfig(url: verifyURL);
    }

    if (requiresCookieVerification && cookieConfig == null) {
      throw SourceParserError.invalidManifest(
        "'features.search.cookieVerification' (with 'url') is required when 'requiresCookieVerification' is true.",
      );
    }

    return SourceSearchFeatureConfig(
      supportsNativeSearch: supportsNativeSearch,
      requiresCookieVerification: requiresCookieVerification,
      userAgent: _optionalNonEmptyString('userAgent', dict),
      request: request,
      cookieVerification: cookieConfig,
      skipInitialFetch: dict['skipInitialFetch']?.boolValue ?? false,
      function: _optionalNonEmptyString('function', dict) ?? 'parseSearch',
      failureMessageFunction: _optionalNonEmptyString(
        'failureMessageFunction',
        dict,
      ),
      messages: _parseSearchMessages(dict['messages']),
    );
  }

  static SourceSearchMessagesConfig _parseSearchMessages(SourceValue? value) {
    if (value == null || value.isNull) {
      return const SourceSearchMessagesConfig();
    }
    final obj = value.objectValue;
    if (obj == null) {
      throw SourceParserError.invalidManifest(
        "'features.search.messages' must be a mapping.",
      );
    }

    String? optionalMessage(String key) {
      final fieldValue = obj[key];
      if (fieldValue == null || fieldValue.isNull) return null;
      final text = fieldValue.coercedStringValue?.trim();
      if (text == null) {
        throw SourceParserError.invalidManifest(
          "'features.search.messages.$key' must be a string.",
        );
      }
      return text.isEmpty ? null : text;
    }

    return SourceSearchMessagesConfig(
      empty: optionalMessage('empty'),
      cookieVerification: optionalMessage('cookieVerification'),
      cookieVerificationRetry: optionalMessage('cookieVerificationRetry'),
      error: optionalMessage('error'),
    );
  }

  static SourceRequestTemplate _parseRequestTemplate(
    Map<String, SourceValue> dict,
    String path,
  ) {
    final urlTemplate = _requireNonEmptyString('url', dict, pathPrefix: path);
    final lowerURL = urlTemplate.toLowerCase();
    if (!lowerURL.startsWith('http://') && !lowerURL.startsWith('https://')) {
      throw SourceParserError.invalidManifest(
        "'$path.url' must start with http:// or https://.",
      );
    }

    final methodRaw = (_optionalNonEmptyString('method', dict) ?? 'GET')
        .toUpperCase();
    final method = SourceHTTPMethod.fromRaw(methodRaw);
    if (method == null) {
      throw SourceParserError.invalidManifest(
        "'$path.method' must be 'GET' or 'POST'.",
      );
    }

    final keywordParam = _optionalNonEmptyString('keywordParam', dict);
    final bodyTemplate = _optionalNonEmptyString('bodyTemplate', dict);

    final urlHasPlaceholder =
        urlTemplate.contains('{keyword}') ||
        urlTemplate.contains('{rawKeyword}');
    final bodyHasPlaceholder =
        bodyTemplate?.contains('{keyword}') == true ||
        bodyTemplate?.contains('{rawKeyword}') == true;
    if (keywordParam == null && !urlHasPlaceholder && !bodyHasPlaceholder) {
      throw SourceParserError.invalidManifest(
        "'$path' must specify 'keywordParam' or include '{keyword}' in 'url' / 'bodyTemplate'.",
      );
    }

    final extraParams = _parseStringDictionary(
      dict['extraParams'],
      '$path.extraParams',
    );
    final headers = _parseStringDictionary(dict['headers'], '$path.headers');

    final bodyEncodingRaw =
        (_optionalNonEmptyString('bodyEncoding', dict) ?? 'form').toLowerCase();
    final bodyEncoding = SourceBodyEncoding.fromRaw(bodyEncodingRaw);
    if (bodyEncoding == null) {
      throw SourceParserError.invalidManifest(
        "'$path.bodyEncoding' must be 'form', 'json', or 'raw'.",
      );
    }

    return SourceRequestTemplate(
      urlTemplate: urlTemplate,
      method: method,
      keywordParam: keywordParam,
      extraParams: Map.unmodifiable(extraParams),
      bodyEncoding: bodyEncoding,
      bodyTemplate: bodyTemplate,
      headers: Map.unmodifiable(headers),
      encoding: _optionalNonEmptyString('encoding', dict),
    );
  }

  static SourceEpisodesFeatureConfig _parseEpisodesFeature(
    Map<String, SourceValue> dict,
  ) {
    final supportsNative = _parseOptionalBoolean(
      'supportsNativeEpisodes',
      dict,
      defaultValue: false,
      fieldPath: 'features.episodes.supportsNativeEpisodes',
    );
    return SourceEpisodesFeatureConfig(
      supportsNativeEpisodes: supportsNative,
      userAgent: _optionalNonEmptyString('userAgent', dict),
      headers: Map.unmodifiable(
        _parseStringDictionary(dict['headers'], 'features.episodes.headers'),
      ),
      encoding: _optionalNonEmptyString('encoding', dict),
      skipInitialFetch: dict['skipInitialFetch']?.boolValue ?? false,
      function: _optionalNonEmptyString('function', dict) ?? 'parseEpisodes',
    );
  }

  static SourceVideoFeatureConfig _parseVideoFeature(
    Map<String, SourceValue> dict,
  ) {
    final supportsNative = _parseOptionalBoolean(
      'supportsNativeVideo',
      dict,
      defaultValue: false,
      fieldPath: 'features.video.supportsNativeVideo',
    );
    return SourceVideoFeatureConfig(
      supportsNativeVideo: supportsNative,
      userAgent: _optionalNonEmptyString('userAgent', dict),
      headers: Map.unmodifiable(
        _parseStringDictionary(dict['headers'], 'features.video.headers'),
      ),
      encoding: _optionalNonEmptyString('encoding', dict),
      skipInitialFetch: dict['skipInitialFetch']?.boolValue ?? false,
      function: _optionalNonEmptyString('function', dict) ?? 'parseVideo',
    );
  }

  static SourceWebViewConfig _parseWebViewConfig(
    SourceValue? value,
    String entryScriptPath,
  ) {
    if (value == null || value.isNull) {
      return const SourceWebViewConfig();
    }
    final dict = value.objectValue;
    if (dict == null) {
      throw SourceParserError.invalidManifest("'webView' must be a mapping.");
    }
    final scriptsVal = dict['scripts'];
    if (scriptsVal == null || scriptsVal.isNull) {
      return const SourceWebViewConfig();
    }
    final scriptsArray = scriptsVal.arrayValue;
    if (scriptsArray == null) {
      throw SourceParserError.invalidManifest(
        "'webView.scripts' must be a list of '.js' script entries.",
      );
    }

    String? resolvedEntryPath;
    try {
      resolvedEntryPath = SourceZipArchive.resolveRelativePath(entryScriptPath);
    } catch (_) {
      resolvedEntryPath = null;
    }

    final configs = <SourceWebViewUserScriptConfig>[];
    for (var index = 0; index < scriptsArray.length; index++) {
      final item = scriptsArray[index];
      final itemPrefix = 'webView.scripts[$index]';
      final rawString = item.stringValue;
      final obj = item.objectValue;
      if (rawString != null) {
        final normalizedPath = _validateWebViewScriptPath(
          rawString,
          fieldPath: itemPrefix,
          reservedEntryPath: resolvedEntryPath,
          rawEntryPath: entryScriptPath,
        );
        configs.add(SourceWebViewUserScriptConfig(path: normalizedPath));
      } else if (obj != null) {
        if (obj.containsKey('code') ||
            obj.containsKey('inline') ||
            obj.containsKey('source')) {
          throw SourceParserError.invalidManifest(
            "'$itemPrefix' cannot embed inline JavaScript; place script logic in a separate '.js' file and reference it via 'path'.",
          );
        }
        final rawPath = _requireNonEmptyString(
          'path',
          obj,
          pathPrefix: itemPrefix,
        );
        final normalizedPath = _validateWebViewScriptPath(
          rawPath,
          fieldPath: '$itemPrefix.path',
          reservedEntryPath: resolvedEntryPath,
          rawEntryPath: entryScriptPath,
        );

        var injectionTime = SourceWebViewScriptInjectionTime.documentEnd;
        final rawTime = _optionalNonEmptyString('injectionTime', obj);
        if (rawTime != null) {
          final parsedTime = SourceWebViewScriptInjectionTime.fromRaw(rawTime);
          if (parsedTime == null) {
            throw SourceParserError.invalidManifest(
              "'$itemPrefix.injectionTime' must be 'documentStart' or 'documentEnd'.",
            );
          }
          injectionTime = parsedTime;
        }

        final forMainFrameOnly = _parseOptionalBoolean(
          'forMainFrameOnly',
          obj,
          defaultValue: true,
          fieldPath: '$itemPrefix.forMainFrameOnly',
        );

        Set<SourceWebViewFallbackStage>? stages;
        final stagesVal = obj['stages'];
        if (stagesVal != null && !stagesVal.isNull) {
          final stageArray = stagesVal.arrayValue;
          if (stageArray == null || stageArray.isEmpty) {
            throw SourceParserError.invalidManifest(
              "'$itemPrefix.stages' must be a non-empty list of stages ('search', 'episodes', 'video').",
            );
          }
          final parsedStages = <SourceWebViewFallbackStage>{};
          for (final rawStageVal in stageArray) {
            final rawStage = rawStageVal.stringValue?.trim();
            final stage = rawStage == null
                ? null
                : SourceWebViewFallbackStage.fromRaw(rawStage);
            if (stage == null) {
              throw SourceParserError.invalidManifest(
                "'$itemPrefix.stages' contains an invalid stage; expected 'search', 'episodes', or 'video'.",
              );
            }
            parsedStages.add(stage);
          }
          stages = Set.unmodifiable(parsedStages);
        }

        final matchPatterns = _parseURLPatternList(
          obj['match'] ?? obj['matchUrls'],
          '$itemPrefix.match',
        );
        final excludePatterns = _parseURLPatternList(
          obj['exclude'] ?? obj['excludeUrls'],
          '$itemPrefix.exclude',
        );

        configs.add(
          SourceWebViewUserScriptConfig(
            path: normalizedPath,
            injectionTime: injectionTime,
            forMainFrameOnly: forMainFrameOnly,
            stages: stages,
            matchURLPatterns: List.unmodifiable(matchPatterns),
            excludeURLPatterns: List.unmodifiable(excludePatterns),
          ),
        );
      } else {
        throw SourceParserError.invalidManifest(
          "'$itemPrefix' must be a '.js' file path string or mapping.",
        );
      }
    }

    return SourceWebViewConfig(scripts: List.unmodifiable(configs));
  }

  static String _validateWebViewScriptPath(
    String rawPath, {
    required String fieldPath,
    required String? reservedEntryPath,
    required String rawEntryPath,
  }) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) {
      throw SourceParserError.invalidManifest(
        "'$fieldPath' must be a non-empty '.js' file path.",
      );
    }
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      throw SourceParserError.invalidManifest(
        "'$fieldPath' ('$trimmed') must be a local '.js' file inside the ZIP package, not a remote URL.",
      );
    }
    final String normalized;
    try {
      normalized = SourceZipArchive.resolveRelativePath(trimmed);
    } catch (_) {
      throw SourceParserError.invalidManifest(
        "'$fieldPath' ('$trimmed') is not a valid archive-relative file path.",
      );
    }
    if (!normalized.toLowerCase().endsWith('.js')) {
      throw SourceParserError.invalidManifest(
        "'$fieldPath' ('$trimmed') must reference a '.js' file.",
      );
    }
    if (reservedEntryPath != null && normalized == reservedEntryPath) {
      throw SourceParserError.invalidManifest(
        "'$fieldPath' ('$trimmed') must reference a dedicated WebView '.js' file separate from parser entry script '$rawEntryPath'.",
      );
    }
    return normalized;
  }

  static List<String> _parseURLPatternList(
    SourceValue? value,
    String fieldPath,
  ) {
    if (value == null || value.isNull) return const [];
    final array = value.arrayValue;
    if (array == null) {
      throw SourceParserError.invalidManifest(
        "'$fieldPath' must be a list of URL pattern strings.",
      );
    }
    final patterns = <String>[];
    for (var idx = 0; idx < array.length; idx++) {
      final text = array[idx].stringValue?.trim();
      if (text == null || text.isEmpty) {
        throw SourceParserError.invalidManifest(
          "'$fieldPath[$idx]' must be a non-empty string.",
        );
      }
      try {
        RegExp(
          SourceWebViewUserScriptConfig.wildcardPatternToRegex(text),
          caseSensitive: false,
        );
      } on FormatException {
        throw SourceParserError.invalidManifest(
          "'$fieldPath[$idx]' ('$text') is not a valid URL pattern.",
        );
      }
      patterns.add(text);
    }
    return patterns;
  }

  static bool _parseOptionalBoolean(
    String key,
    Map<String, SourceValue> dict, {
    required bool defaultValue,
    required String fieldPath,
  }) {
    final value = dict[key];
    if (value == null || value.isNull) return defaultValue;
    final flag = value.boolValue;
    if (flag == null) {
      throw SourceParserError.invalidManifest(
        "'$fieldPath' must be a boolean.",
      );
    }
    return flag;
  }

  static SourceSignatureInfo? _parseSignature(SourceValue? value) {
    if (value == null || value.isNull) return null;
    final raw = value.coercedStringValue?.trim();
    if (raw != null && raw.isNotEmpty) {
      if (raw.toLowerCase().startsWith('ed25519:')) {
        final remainder = raw.substring('ed25519:'.length);
        final colonIdx = remainder.indexOf(':');
        final pubKey =
            (colonIdx >= 0 ? remainder.substring(0, colonIdx) : remainder)
                .trim();
        if (pubKey.isEmpty) {
          throw SourceParserError.invalidManifest(
            'Ed25519 signature must provide a non-empty public key.',
          );
        }
        final inlineSig = colonIdx >= 0
            ? remainder.substring(colonIdx + 1).trim()
            : null;
        return SourceSignatureInfo.ed25519(
          publicKey: pubKey,
          signature: (inlineSig != null && inlineSig.isNotEmpty)
              ? inlineSig
              : null,
        );
      }
      return SourceSignatureInfo.token(raw);
    }

    final obj = value.objectValue;
    if (obj != null) {
      final algorithm = (_optionalNonEmptyString('algorithm', obj) ?? 'token')
          .toLowerCase();
      if (algorithm == 'ed25519') {
        final pubKey = _requireNonEmptyString(
          'publicKey',
          obj,
          pathPrefix: 'signature',
        );
        final sig = _optionalNonEmptyString('value', obj);
        return SourceSignatureInfo.ed25519(publicKey: pubKey, signature: sig);
      } else if (algorithm == 'token') {
        final token = _requireNonEmptyString(
          'value',
          obj,
          pathPrefix: 'signature',
        );
        return SourceSignatureInfo.token(token);
      } else {
        throw SourceParserError.invalidManifest(
          "Unsupported signature algorithm: '$algorithm'.",
        );
      }
    }

    throw SourceParserError.invalidManifest(
      "'signature' must be a string or mapping.",
    );
  }

  // MARK: - Field validation helpers

  static final RegExp _packageNamePattern = RegExp(
    r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_-]*)+$',
  );

  static bool _isValidPackageName(String name) =>
      _packageNamePattern.hasMatch(name);

  static String _requireNonEmptyString(
    String key,
    Map<String, SourceValue> dict, {
    String? pathPrefix,
  }) {
    final label = pathPrefix != null ? '$pathPrefix.$key' : key;
    final raw = dict[key]?.stringValue?.trim();
    if (raw == null || raw.isEmpty) {
      throw SourceParserError.invalidManifest(
        "Missing or empty required string field '$label'.",
      );
    }
    return raw;
  }

  static String _requireCoercedString(
    String key,
    Map<String, SourceValue> dict, {
    String? pathPrefix,
  }) {
    final label = pathPrefix != null ? '$pathPrefix.$key' : key;
    final raw = dict[key]?.coercedStringValue?.trim();
    if (raw == null || raw.isEmpty) {
      throw SourceParserError.invalidManifest(
        "Missing or empty required field '$label'.",
      );
    }
    return raw;
  }

  static String? _optionalNonEmptyString(
    String key,
    Map<String, SourceValue> dict,
  ) {
    final raw = dict[key]?.coercedStringValue?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw;
  }

  static Uri? _parseOptionalHTTPURL(String key, Map<String, SourceValue> dict) {
    final raw = _optionalNonEmptyString(key, dict);
    if (raw == null) return null;
    final url = SourceURLResolver.resolve(raw);
    final scheme = url?.scheme.toLowerCase();
    if (url == null || (scheme != 'http' && scheme != 'https')) {
      throw SourceParserError.invalidManifest(
        "Field '$key' must be a valid http(s) URL, got '$raw'.",
      );
    }
    return url;
  }

  static Map<String, String> _parseStringDictionary(
    SourceValue? value,
    String fieldName,
  ) {
    if (value == null || value.isNull) return const {};
    final obj = value.objectValue;
    if (obj == null) {
      throw SourceParserError.invalidManifest(
        "'$fieldName' must be a string dictionary.",
      );
    }
    final out = <String, String>{};
    for (final entry in obj.entries) {
      final text = entry.value.coercedStringValue;
      if (text == null) {
        throw SourceParserError.invalidManifest(
          "'$fieldName.${entry.key}' must be a scalar value.",
        );
      }
      out[entry.key] = text;
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is SourceManifest &&
      other.name == name &&
      other.icon == icon &&
      other.packageName == packageName &&
      other.versionName == versionName &&
      other.versionCode == versionCode &&
      other.compatibleParserVersion == compatibleParserVersion &&
      other.parserVersionRange == parserVersionRange &&
      other.description == description &&
      other.developer == developer &&
      other.signature == signature &&
      other.updateURL == updateURL &&
      other.developerURL == developerURL &&
      other.homepageURL == homepageURL &&
      other.scriptPath == scriptPath &&
      other.userAgent == userAgent &&
      other.webView == webView &&
      mapEquals(other.extra, extra) &&
      other.features == features &&
      mapEquals(other.rawRepresentation, rawRepresentation);

  @override
  int get hashCode => Object.hash(
    name,
    icon,
    packageName,
    versionName,
    versionCode,
    compatibleParserVersion,
    parserVersionRange,
    description,
    developer,
    signature,
    updateURL,
    developerURL,
    homepageURL,
    scriptPath,
    userAgent,
    webView,
    features,
  );
}
