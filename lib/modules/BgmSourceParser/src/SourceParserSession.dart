// BgmSourceParser
// High-level runtime session orchestrating search, episodes, video, and extensions.

import 'dart:typed_data';

import 'BgmSourceParser.dart';
import 'SourceHTMLBridge.dart';
import 'SourceHTMLBridgeProtocol.dart';
import 'SourceHTTPClient.dart';
import 'SourceHeadlessWebView.dart';
import 'SourceJSRuntime.dart';
import 'SourceManifest.dart';
import 'SourceModels.dart';
import 'SourceParserError.dart';
import 'SourcePersistentStore.dart';
import 'SourceValue.dart';
import 'SourceWebViewScript.dart';

/// High-level runtime session bound to a loaded [SourcePackage] and its dedicated
/// [SourcePersistentStore].
///
/// Orchestrates all three core search source workflows plus custom extensions:
/// 1. [search] — In-app WebView fallback or native HTML/API search parsing.
/// 2. [fetchEpisodes] — In-app WebView fallback or native episode catalog extraction.
/// 3. [resolveVideo] — In-app WebView fallback or native playable stream URL extraction.
class SourceParserSession {
  final SourcePackage package;
  final SourcePersistentStore store;
  final SourceHTTPTransport httpTransport;
  final SourceHTMLBridgeFactory htmlBridgeFactory;
  final SourceJSRuntimeConfiguration runtimeConfiguration;

  final SourceJSRuntime _jsRuntime;

  SourceParserSession({
    required this.package,
    required this.store,
    SourceHTTPTransport? httpTransport,
    SourceHTMLBridgeFactory? htmlBridgeFactory,
    this.runtimeConfiguration = const SourceJSRuntimeConfiguration(),
  }) : httpTransport = httpTransport ?? DioSourceHTTPTransport(),
       htmlBridgeFactory = htmlBridgeFactory ?? const DartHTMLBridgeFactory(),
       _jsRuntime = SourceJSRuntime(
         package: package,
         store: store,
         httpTransport: httpTransport ?? DioSourceHTTPTransport(),
         htmlBridgeFactory: htmlBridgeFactory ?? const DartHTMLBridgeFactory(),
         configuration: runtimeConfiguration,
       );

  /// Creates a [SourceParserSession] resolving the per-package store from [storageRegistry].
  static Future<SourceParserSession> create({
    required SourcePackage package,
    SourcePersistentStore? store,
    SourceStorageRegistry? storageRegistry,
    SourceHTTPTransport? httpTransport,
    SourceHTMLBridgeFactory? htmlBridgeFactory,
    SourceJSRuntimeConfiguration runtimeConfiguration =
        const SourceJSRuntimeConfiguration(),
  }) async {
    final resolvedStore =
        store ??
        await (storageRegistry ?? SourceStorageRegistry.shared)
            .storeForPackageName(package.manifest.packageName);
    return SourceParserSession(
      package: package,
      store: resolvedStore,
      httpTransport: httpTransport,
      htmlBridgeFactory: htmlBridgeFactory,
      runtimeConfiguration: runtimeConfiguration,
    );
  }

  /// Creates a [SourceParserSession] directly from raw `.zip` bytes.
  static Future<SourceParserSession> fromZipData(
    Uint8List zipData, {
    SourcePersistentStore? store,
    SourceStorageRegistry? storageRegistry,
    SourceHTTPTransport? httpTransport,
    SourceHTMLBridgeFactory? htmlBridgeFactory,
    SourceJSRuntimeConfiguration runtimeConfiguration =
        const SourceJSRuntimeConfiguration(),
    bool validateCompatibility = true,
    bool verifyCryptographicSignature = true,
  }) async {
    final loaded = await SourcePackage.loadFromZipData(
      zipData,
      validateCompatibility: validateCompatibility,
      verifyCryptographicSignature: verifyCryptographicSignature,
    );
    return create(
      package: loaded,
      store: store,
      storageRegistry: storageRegistry,
      httpTransport: httpTransport,
      htmlBridgeFactory: htmlBridgeFactory,
      runtimeConfiguration: runtimeConfiguration,
    );
  }

  // MARK: - Capability & WebView Fallback Helpers

  /// Whether this module parses search results natively rather than falling back to WebView.
  bool get supportsNativeSearch =>
      package.manifest.features.search.supportsNativeSearch;

  /// Whether this module parses episode catalogs natively rather than falling back to WebView.
  bool get supportsNativeEpisodes =>
      package.manifest.features.episodes?.supportsNativeEpisodes == true;

  /// Whether this module resolves playable video streams natively rather than falling back to WebView.
  bool get supportsNativeVideo =>
      package.manifest.features.video?.supportsNativeVideo == true;

  /// Returns the module's packaged WebView user scripts active for [stage].
  List<SourceWebViewUserScript> webViewUserScripts(
    SourceWebViewFallbackStage stage,
  ) => package.webViewScriptsFor(stage);

  /// Builds the in-app WebView navigation action for [detailURL] when native
  /// episode parsing is not enabled.
  SourceBrowserNavigationAction makeEpisodesWebViewAction(Uri detailURL) {
    final episodesConfig = package.manifest.features.episodes;
    final ua = _effectiveUserAgent(episodesConfig?.userAgent);
    final headers = Map<String, String>.from(
      episodesConfig?.headers ?? const {},
    );
    if (!_hasHeaderIgnoreCase(headers, 'user-agent')) {
      headers['User-Agent'] = ua;
    }
    return SourceBrowserNavigationAction(
      url: detailURL,
      method: SourceHTTPMethod.get,
      headers: headers,
    );
  }

  /// Builds the in-app WebView navigation action for [playPageURL] when native
  /// video parsing is not enabled.
  SourceBrowserNavigationAction makeVideoWebViewAction(Uri playPageURL) {
    final videoConfig = package.manifest.features.video;
    final ua = _effectiveUserAgent(videoConfig?.userAgent);
    final headers = Map<String, String>.from(videoConfig?.headers ?? const {});
    if (!_hasHeaderIgnoreCase(headers, 'user-agent')) {
      headers['User-Agent'] = ua;
    }
    return SourceBrowserNavigationAction(
      url: playPageURL,
      method: SourceHTTPMethod.get,
      headers: headers,
    );
  }

  // MARK: - Cookie Verification

  /// Builds the [SourceCookieChallenge] descriptor for presenting a verification WebView.
  SourceCookieChallenge makeCookieChallenge({String? reason}) {
    final searchConfig = package.manifest.features.search;
    final verification = searchConfig.cookieVerification;
    if (verification == null) {
      throw const SourceParserError.cookieVerificationNotConfigured();
    }
    final ua = _effectiveUserAgent(searchConfig.userAgent);
    return SourceCookieChallenge(
      packageName: package.manifest.packageName,
      sourceName: package.manifest.name,
      verificationURL: verification.url,
      userAgent: ua,
      reason: reason,
    );
  }

  /// Resolves an optional module-customized user-facing message for a search
  /// failure or non-result state.
  ///
  /// Priority order:
  /// 1. Explicit dynamic JS message ([explicitMessage]).
  /// 2. Optional JS hook (`features.search.failureMessageFunction` or `"formatSearchFailure"`).
  /// 3. Static text in `manifest.yaml` under `features.search.messages.<reason>`.
  /// 4. `null` so the UI falls back to its built-in default copy.
  Future<String?> resolveSearchFailureMessage({
    required SourceSearchFailureReason reason,
    required String keyword,
    String? explicitMessage,
    String? challengeReason,
    Object? error,
    String? defaultMessage,
  }) async {
    final explicit = _nonEmptyTrimmed(explicitMessage);
    if (explicit != null) return explicit;

    final searchConfig = package.manifest.features.search;
    if (package.entryScriptSource != null) {
      final hookName =
          searchConfig.failureMessageFunction ?? 'formatSearchFailure';
      final ua = _effectiveUserAgent(searchConfig.userAgent);
      final errorCode = error == null ? null : _diagnosticErrorCode(error);
      final errorText = error is SourceParserError
          ? error.errorDescription
          : error?.toString();
      final errorMessage = _nonEmptyTrimmed(errorText ?? challengeReason);
      final ctx = SourceValue.object({
        'reason': SourceValue.string(reason.rawValue),
        'keyword': SourceValue.string(keyword),
        'errorCode': errorCode != null
            ? SourceValue.string(errorCode)
            : const SourceNullValue(),
        'errorMessage': errorMessage != null
            ? SourceValue.string(errorMessage)
            : const SourceNullValue(),
        'defaultMessage': defaultMessage != null
            ? SourceValue.string(defaultMessage)
            : const SourceNullValue(),
      });

      try {
        final execution = await _jsRuntime.invokeOptional(
          functionName: hookName,
          argument: ctx,
          effectiveUserAgent: ua,
        );
        if (execution != null) {
          switch (execution) {
            case SourceJSValueResult(:final value):
              final direct = _nonEmptyTrimmed(value.stringValue);
              if (direct != null) return direct;
              final obj = value.objectValue;
              if (obj != null) {
                final text = _nonEmptyTrimmed(
                  (obj['message'] ?? obj['text'])?.coercedStringValue,
                );
                if (text != null) return text;
              }
            case SourceJSSearchFailedResult(:final message):
              final text = _nonEmptyTrimmed(message);
              if (text != null) return text;
            case SourceJSCookieVerificationResult(:final reason):
              final text = _nonEmptyTrimmed(reason);
              if (text != null) return text;
            case SourceJSHeadlessWebViewResult():
              break;
          }
        }
      } catch (_) {
        // Optional hook failures fall back to manifest messages or null.
      }
    }

    return searchConfig.messages.messageFor(reason);
  }

  // MARK: - Feature 1: Search

  /// Executes Feature 1 (`search`) for [keyword].
  Future<SourceSearchOutcome> search(String keyword) async {
    final searchConfig = package.manifest.features.search;
    final packageName = package.manifest.packageName;
    final ua = _effectiveUserAgent(searchConfig.userAgent);
    final action = searchConfig.request.buildAction(
      keyword: keyword,
      effectiveUserAgent: ua,
    );
    BgmSourceParser.logger.i(
      '[$packageName] Starting search (keyword=$keyword, native=${searchConfig.supportsNativeSearch})',
    );

    if (!searchConfig.supportsNativeSearch) {
      BgmSourceParser.logger.v(
        '[$packageName] Opening search in browser: ${action.url}',
      );
      return SourceSearchOutcome.openInBrowser(action);
    }

    final SourceHTTPResponseData? fetched;
    if (searchConfig.skipInitialFetch) {
      fetched = null;
    } else {
      fetched = await _performInitialFetch(
        url: action.url,
        method: action.method.rawValue,
        headers: action.headers,
        body: action.body,
        preferredEncoding: searchConfig.request.encoding,
        userAgent: ua,
      );
    }

    final baseURL = fetched?.finalURL ?? action.url;
    final ctx = _makeSearchContext(
      keyword: keyword,
      action: action,
      response: fetched,
      userAgent: ua,
    );

    final execution = await _jsRuntime.invoke(
      functionName: searchConfig.function,
      argument: ctx,
      effectiveUserAgent: ua,
      stageContext: SourceJSStageContext(
        stage: SourceHeadlessWebViewStage.search,
        defaultAction: action,
      ),
    );

    switch (execution) {
      case SourceJSCookieVerificationResult(:final reason):
        if (searchConfig.cookieVerification != null) {
          return SourceSearchOutcome.requiresCookieVerification(
            makeCookieChallenge(reason: reason),
          );
        }
        throw const SourceParserError.cookieVerificationNotConfigured();

      case SourceJSSearchFailedResult(:final message):
        BgmSourceParser.logger.w(
          '[$packageName] Search reported module failure: $message',
        );
        return SourceSearchOutcome.failure(
          reason: SourceSearchFailureReason.error,
          message: message,
        );

      case SourceJSHeadlessWebViewResult(:final request):
        final output = await _executeHeadlessWebView(request);
        switch (output) {
          case SourceHeadlessWebViewCookieVerificationOutput(:final reason):
            if (searchConfig.cookieVerification != null) {
              return SourceSearchOutcome.requiresCookieVerification(
                makeCookieChallenge(reason: reason),
              );
            }
            throw const SourceParserError.cookieVerificationNotConfigured();

          case SourceHeadlessWebViewSearchFailedOutput(:final message):
            BgmSourceParser.logger.w(
              '[$packageName] Search headless WebView reported failure: $message',
            );
            return SourceSearchOutcome.failure(
              reason: SourceSearchFailureReason.error,
              message: message,
            );

          case SourceHeadlessWebViewResolvedOutput(
            :final value,
            :final finalURL,
          ):
            final fnLabel = '${searchConfig.function}[headlessWebView]';
            final (items, customMessage) = decodeSearchResult(
              value,
              baseURL: finalURL,
              functionName: fnLabel,
            );
            if (items != null) {
              if (items.isEmpty && customMessage != null) {
                BgmSourceParser.logger.i(
                  '[$packageName] Headless WebView search returned 0 results with custom message',
                );
                return SourceSearchOutcome.failure(
                  reason: SourceSearchFailureReason.empty,
                  message: customMessage,
                );
              }
              BgmSourceParser.logger.i(
                '[$packageName] Headless WebView search completed: ${items.length} results',
              );
              return SourceSearchOutcome.results(items);
            }
            if (customMessage != null) {
              BgmSourceParser.logger.w(
                '[$packageName] Headless WebView search returned failure message: $customMessage',
              );
              return SourceSearchOutcome.failure(
                reason: SourceSearchFailureReason.error,
                message: customMessage,
              );
            }
            throw SourceParserError.invalidScriptOutput(
              function: fnLabel,
              message: 'Expected an array of search items, { items: [...], message? }, or { message }.',
            );
        }

      case SourceJSValueResult(:final value):
        final (items, customMessage) = decodeSearchResult(
          value,
          baseURL: baseURL,
          functionName: searchConfig.function,
        );
        if (items != null) {
          if (items.isEmpty && customMessage != null) {
            BgmSourceParser.logger.i(
              '[$packageName] Search returned 0 results with custom message',
            );
            return SourceSearchOutcome.failure(
              reason: SourceSearchFailureReason.empty,
              message: customMessage,
            );
          }
          BgmSourceParser.logger.i(
            '[$packageName] Search completed: ${items.length} results',
          );
          return SourceSearchOutcome.results(items);
        }
        if (customMessage != null) {
          BgmSourceParser.logger.w(
            '[$packageName] Search returned failure message: $customMessage',
          );
          return SourceSearchOutcome.failure(
            reason: SourceSearchFailureReason.error,
            message: customMessage,
          );
        }
        throw SourceParserError.invalidScriptOutput(
          function: searchConfig.function,
          message: 'Expected an array of search items, { items: [...], message? }, or { message }.',
        );
    }
  }

  // MARK: - Feature 2: Episode List

  /// Executes Feature 2 (`episodes`) for a [detailURL] returned by Feature 1.
  Future<SourceEpisodesOutcome> fetchEpisodes(Uri detailURL) async {
    final episodesConfig = package.manifest.features.episodes;
    final supportsNative = episodesConfig?.supportsNativeEpisodes == true;
    final packageName = package.manifest.packageName;
    BgmSourceParser.logger.i(
      '[$packageName] Fetching episodes (url=$detailURL, native=$supportsNative)',
    );

    final fallbackAction = makeEpisodesWebViewAction(detailURL);
    if (episodesConfig == null || !supportsNative) {
      BgmSourceParser.logger.v(
        '[$packageName] Falling back to in-app WebView for episodes: $detailURL',
      );
      return SourceEpisodesOutcome.openInBrowser(fallbackAction);
    }

    final ua = _effectiveUserAgent(episodesConfig.userAgent);
    final SourceHTTPResponseData? fetched;
    if (episodesConfig.skipInitialFetch) {
      fetched = null;
    } else {
      fetched = await _performInitialFetch(
        url: detailURL,
        method: 'GET',
        headers: fallbackAction.headers,
        body: null,
        preferredEncoding: episodesConfig.encoding,
        userAgent: ua,
      );
    }

    final baseURL = fetched?.finalURL ?? detailURL;
    final ctx = _makePageContext(
      primaryKey: 'detailUrl',
      inputURL: detailURL,
      response: fetched,
      userAgent: ua,
    );

    final execution = await _jsRuntime.invoke(
      functionName: episodesConfig.function,
      argument: ctx,
      effectiveUserAgent: ua,
      stageContext: SourceJSStageContext(
        stage: SourceHeadlessWebViewStage.episodes,
        defaultAction: fallbackAction,
      ),
    );

    switch (execution) {
      case SourceJSCookieVerificationResult(:final reason):
        return SourceEpisodesOutcome.requiresCookieVerification(
          makeCookieChallenge(reason: reason),
        );

      case SourceJSSearchFailedResult(:final message):
        throw SourceParserError.scriptExecutionFailed(
          function: episodesConfig.function,
          message: message,
        );

      case SourceJSHeadlessWebViewResult(:final request):
        final output = await _executeHeadlessWebView(request);
        switch (output) {
          case SourceHeadlessWebViewCookieVerificationOutput(:final reason):
            return SourceEpisodesOutcome.requiresCookieVerification(
              makeCookieChallenge(reason: reason),
            );

          case SourceHeadlessWebViewSearchFailedOutput(:final message):
            throw SourceParserError.headlessWebViewExecutionFailed(
              stage: SourceHeadlessWebViewStage.episodes,
              message: message,
            );

          case SourceHeadlessWebViewResolvedOutput(
            :final value,
            :final finalURL,
          ):
            final catalog = decodeEpisodeCatalog(
              value,
              baseURL: finalURL,
              functionName: '${episodesConfig.function}[headlessWebView]',
            );
            final episodeCount = catalog.lines.fold<int>(
              0,
              (total, line) =>
                  total +
                  line.groups.fold<int>(0, (s, g) => s + g.episodes.length),
            );
            BgmSourceParser.logger.i(
              '[$packageName] Headless WebView fetched episodes: ${catalog.lines.length} lines, $episodeCount episodes',
            );
            return SourceEpisodesOutcome.catalog(catalog);
        }

      case SourceJSValueResult(:final value):
        final catalog = decodeEpisodeCatalog(
          value,
          baseURL: baseURL,
          functionName: episodesConfig.function,
        );
        final episodeCount = catalog.lines.fold<int>(
          0,
          (total, line) =>
              total + line.groups.fold<int>(0, (s, g) => s + g.episodes.length),
        );
        BgmSourceParser.logger.i(
          '[$packageName] Fetched episodes: ${catalog.lines.length} lines, $episodeCount episodes',
        );
        return SourceEpisodesOutcome.catalog(catalog);
    }
  }

  // MARK: - Feature 3: Video URL

  /// Executes Feature 3 (`video`) for a [playPageURL] returned by Feature 2.
  Future<SourceVideoOutcome> resolveVideo(Uri playPageURL) async {
    final videoConfig = package.manifest.features.video;
    final supportsNative = videoConfig?.supportsNativeVideo == true;
    final packageName = package.manifest.packageName;
    BgmSourceParser.logger.i(
      '[$packageName] Resolving video (url=$playPageURL, native=$supportsNative)',
    );

    final fallbackAction = makeVideoWebViewAction(playPageURL);
    if (videoConfig == null || !supportsNative) {
      BgmSourceParser.logger.v(
        '[$packageName] Falling back to in-app WebView for video: $playPageURL',
      );
      return SourceVideoOutcome.openInBrowser(fallbackAction);
    }

    final ua = _effectiveUserAgent(videoConfig.userAgent);
    final SourceHTTPResponseData? fetched;
    if (videoConfig.skipInitialFetch) {
      fetched = null;
    } else {
      fetched = await _performInitialFetch(
        url: playPageURL,
        method: 'GET',
        headers: fallbackAction.headers,
        body: null,
        preferredEncoding: videoConfig.encoding,
        userAgent: ua,
      );
    }

    final baseURL = fetched?.finalURL ?? playPageURL;
    final ctx = _makePageContext(
      primaryKey: 'playPageUrl',
      inputURL: playPageURL,
      response: fetched,
      userAgent: ua,
    );

    final execution = await _jsRuntime.invoke(
      functionName: videoConfig.function,
      argument: ctx,
      effectiveUserAgent: ua,
      stageContext: SourceJSStageContext(
        stage: SourceHeadlessWebViewStage.video,
        defaultAction: fallbackAction,
      ),
    );

    switch (execution) {
      case SourceJSCookieVerificationResult(:final reason):
        return SourceVideoOutcome.requiresCookieVerification(
          makeCookieChallenge(reason: reason),
        );

      case SourceJSSearchFailedResult(:final message):
        throw SourceParserError.scriptExecutionFailed(
          function: videoConfig.function,
          message: message,
        );

      case SourceJSHeadlessWebViewResult(:final request):
        final output = await _executeHeadlessWebView(request);
        switch (output) {
          case SourceHeadlessWebViewCookieVerificationOutput(:final reason):
            return SourceVideoOutcome.requiresCookieVerification(
              makeCookieChallenge(reason: reason),
            );

          case SourceHeadlessWebViewSearchFailedOutput(:final message):
            throw SourceParserError.headlessWebViewExecutionFailed(
              stage: SourceHeadlessWebViewStage.video,
              message: message,
            );

          case SourceHeadlessWebViewResolvedOutput(
            :final value,
            :final finalURL,
          ):
            final stream = decodeVideoStream(
              value,
              baseURL: finalURL,
              functionName: '${videoConfig.function}[headlessWebView]',
            );
            BgmSourceParser.logger.i(
              '[$packageName] Headless WebView resolved video stream: ${stream.url}',
            );
            return SourceVideoOutcome.stream(stream);
        }

      case SourceJSValueResult(:final value):
        final stream = decodeVideoStream(
          value,
          baseURL: baseURL,
          functionName: videoConfig.function,
        );
        BgmSourceParser.logger.i(
          '[$packageName] Resolved video stream: ${stream.url}',
        );
        return SourceVideoOutcome.stream(stream);
    }
  }

  // MARK: - Extensible Custom Features

  /// Invokes a custom extension feature declared under `features.<featureName>`.
  Future<SourceValue> executeExtension(
    String featureName, {
    SourceValue input = const SourceNullValue(),
  }) async {
    final ext = package.manifest.features.extensions[featureName];
    if (ext == null) {
      throw SourceParserError.featureNotConfigured(featureName);
    }
    final ua = _effectiveUserAgent(ext.userAgent);
    final execution = await _jsRuntime.invoke(
      functionName: ext.function,
      argument: input,
      effectiveUserAgent: ua,
    );
    switch (execution) {
      case SourceJSCookieVerificationResult():
        throw SourceParserError.scriptExecutionFailed(
          function: ext.function,
          message: 'Cookie verification was requested during custom extension execution.',
        );
      case SourceJSSearchFailedResult(:final message):
        throw SourceParserError.scriptExecutionFailed(
          function: ext.function,
          message: message,
        );
      case SourceJSHeadlessWebViewResult():
        throw SourceParserError.scriptExecutionFailed(
          function: ext.function,
          message: "Headless WebView is only available in native 'search', 'episodes', and 'video' stages.",
        );
      case SourceJSValueResult(:final value):
        return value;
    }
  }

  // MARK: - Private HTTP, Headless WebView & Context Builders

  Future<SourceHeadlessWebViewOutput> _executeHeadlessWebView(
    SourceHeadlessWebViewRequest request,
  ) {
    final SourceHeadlessWebViewExecutor executor =
        runtimeConfiguration.headlessWebViewExecutor ??
        const InAppSourceHeadlessWebViewExecutor();
    return executor.execute(request, store: store);
  }

  String _effectiveUserAgent(String? featureOverride) =>
      featureOverride ??
      package.manifest.userAgent ??
      BgmSourceParser.defaultUserAgent;

  Future<SourceHTTPResponseData> _performInitialFetch({
    required Uri url,
    required String method,
    required Map<String, String> headers,
    required Uint8List? body,
    required String? preferredEncoding,
    required String userAgent,
  }) async {
    final mergedHeaders = Map<String, String>.from(headers);
    if (!_hasHeaderIgnoreCase(mergedHeaders, 'user-agent')) {
      mergedHeaders['User-Agent'] = userAgent;
    }
    if (!_hasHeaderIgnoreCase(mergedHeaders, 'cookie')) {
      final cookieHeader = store.cookieHeader(url: url);
      if (cookieHeader != null) mergedHeaders['Cookie'] = cookieHeader;
    }

    final spec = SourceHTTPRequestSpec(
      url: url,
      method: method,
      headers: mergedHeaders,
      body: body,
      preferredEncoding: preferredEncoding,
      timeout: runtimeConfiguration.defaultRequestTimeout,
      followRedirects: true,
    );

    final response = await httpTransport.send(spec);
    if (response.setCookieHeaders.isNotEmpty) {
      try {
        await store.saveSetCookieHeaders(
          response.setCookieHeaders,
          response.finalURL,
        );
      } catch (_) {}
    }
    return response;
  }

  SourceValue _makeSearchContext({
    required String keyword,
    required SourceBrowserNavigationAction action,
    required SourceHTTPResponseData? response,
    required String userAgent,
  }) {
    final reqHeaders = {
      for (final e in action.headers.entries)
        e.key: SourceValue.string(e.value),
    };
    final reqParams = {
      for (final e in action.parameters.entries)
        e.key: SourceValue.string(e.value),
    };
    final respHeaders = {
      if (response != null)
        for (final e in response.headers.entries)
          e.key: SourceValue.string(e.value),
    };

    return SourceValue.object({
      'keyword': SourceValue.string(keyword),
      'url': SourceValue.string((response?.finalURL ?? action.url).toString()),
      'status': SourceValue.int(response?.statusCode ?? 0),
      'headers': SourceValue.object(respHeaders),
      'html': SourceValue.string(response?.decodedBody ?? ''),
      'userAgent': SourceValue.string(userAgent),
      'request': SourceValue.object({
        'url': SourceValue.string(action.url.toString()),
        'method': SourceValue.string(action.method.rawValue),
        'headers': SourceValue.object(reqHeaders),
        'parameters': SourceValue.object(reqParams),
      }),
    });
  }

  SourceValue _makePageContext({
    required String primaryKey,
    required Uri inputURL,
    required SourceHTTPResponseData? response,
    required String userAgent,
  }) {
    final respHeaders = {
      if (response != null)
        for (final e in response.headers.entries)
          e.key: SourceValue.string(e.value),
    };
    return SourceValue.object({
      primaryKey: SourceValue.string(inputURL.toString()),
      'url': SourceValue.string((response?.finalURL ?? inputURL).toString()),
      'status': SourceValue.int(response?.statusCode ?? 0),
      'headers': SourceValue.object(respHeaders),
      'html': SourceValue.string(response?.decodedBody ?? ''),
      'userAgent': SourceValue.string(userAgent),
    });
  }

  // MARK: - Script Output Decoders

  static (List<SourceSearchItem>?, String?) decodeSearchResult(
    SourceValue value, {
    required Uri baseURL,
    required String functionName,
  }) {
    final arr = value.arrayValue;
    if (arr != null) {
      return (
        _decodeSearchItemList(
          arr,
          baseURL: baseURL,
          functionName: functionName,
        ),
        null,
      );
    }
    final obj = value.objectValue;
    if (obj == null) {
      throw SourceParserError.invalidScriptOutput(
        function: functionName,
        message: 'Expected an array of search items (or { items: [...], message? }).',
      );
    }
    final message = _nonEmptyTrimmed(
      (obj['message'] ?? obj['error'] ?? obj['emptyMessage'])
          ?.coercedStringValue,
    );
    final itemsArr = (obj['items'] ?? obj['results'])?.arrayValue;
    if (itemsArr != null) {
      return (
        _decodeSearchItemList(
          itemsArr,
          baseURL: baseURL,
          functionName: functionName,
        ),
        message,
      );
    }
    if (message != null) return (null, message);
    throw SourceParserError.invalidScriptOutput(
      function: functionName,
      message: 'Expected an array of search items (or { items: [...], message? } / { message }).',
    );
  }

  static List<SourceSearchItem> decodeSearchItems(
    SourceValue value, {
    required Uri baseURL,
    required String functionName,
  }) {
    final (items, _) = decodeSearchResult(
      value,
      baseURL: baseURL,
      functionName: functionName,
    );
    if (items == null) {
      throw SourceParserError.invalidScriptOutput(
        function: functionName,
        message: 'Expected an array of search items (or { items: [...] }).',
      );
    }
    return items;
  }

  static List<SourceSearchItem> _decodeSearchItemList(
    List<SourceValue> rawList, {
    required Uri baseURL,
    required String functionName,
  }) {
    final items = <SourceSearchItem>[];
    for (var idx = 0; idx < rawList.length; idx++) {
      final obj = rawList[idx].objectValue;
      if (obj == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message: 'Search item at index $idx must be an object.',
        );
      }
      final title = obj['title']?.coercedStringValue?.trim();
      if (title == null || title.isEmpty) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message: "Search item at index $idx is missing a non-empty 'title'.",
        );
      }
      final rawLink = (obj['detailUrl'] ?? obj['detailURL'] ?? obj['url'])
          ?.coercedStringValue;
      final resolvedURL = rawLink == null
          ? null
          : SourceURLResolver.resolve(rawLink, baseURL: baseURL);
      if (resolvedURL == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message:
              "Search item '$title' at index $idx has an invalid or missing 'detailUrl'.",
        );
      }
      items.add(SourceSearchItem(title: title, detailURL: resolvedURL));
    }
    return items;
  }

  static SourceEpisodeCatalog decodeEpisodeCatalog(
    SourceValue value, {
    required Uri baseURL,
    required String functionName,
  }) {
    // Shape 1: Direct flat array `[ { title, playPageUrl }, ... ]`
    final flatArray = value.arrayValue;
    if (flatArray != null) {
      final episodes = _decodeEpisodeArray(
        flatArray,
        baseURL: baseURL,
        functionName: functionName,
      );
      if (episodes.isEmpty) return const SourceEpisodeCatalog(lines: []);
      return SourceEpisodeCatalog(
        lines: [
          SourcePlayLine(groups: [SourceEpisodeGroup(episodes: episodes)]),
        ],
      );
    }

    final root = value.objectValue;
    if (root == null) {
      throw SourceParserError.invalidScriptOutput(
        function: functionName,
        message: 'Expected an object ({ lines }, { groups }, or { episodes }) or an episode array.',
      );
    }

    // Shape 2: `{ lines: [...] }` (alias `routes`)
    final linesArray = (root['lines'] ?? root['routes'])?.arrayValue;
    if (linesArray != null) {
      final lines = <SourcePlayLine>[];
      for (var lineIdx = 0; lineIdx < linesArray.length; lineIdx++) {
        final lineObj = linesArray[lineIdx].objectValue;
        if (lineObj == null) {
          throw SourceParserError.invalidScriptOutput(
            function: functionName,
            message: 'Play line at index $lineIdx must be an object.',
          );
        }
        final lineName = _nonEmptyTrimmed(lineObj['name']?.coercedStringValue);
        final groupsArray = lineObj['groups']?.arrayValue;
        final episodesArray = lineObj['episodes']?.arrayValue;
        if (groupsArray != null) {
          lines.add(
            SourcePlayLine(
              name: lineName,
              groups: _decodeGroupsArray(
                groupsArray,
                baseURL: baseURL,
                functionName: functionName,
              ),
            ),
          );
        } else if (episodesArray != null) {
          final episodes = _decodeEpisodeArray(
            episodesArray,
            baseURL: baseURL,
            functionName: functionName,
          );
          lines.add(
            SourcePlayLine(
              name: lineName,
              groups: [SourceEpisodeGroup(episodes: episodes)],
            ),
          );
        } else {
          throw SourceParserError.invalidScriptOutput(
            function: functionName,
            message:
                "Play line at index $lineIdx must contain either 'groups' or 'episodes'.",
          );
        }
      }
      return SourceEpisodeCatalog(lines: lines);
    }

    // Shape 3: `{ groups: [...] }`
    final groupsArray = root['groups']?.arrayValue;
    if (groupsArray != null) {
      final groups = _decodeGroupsArray(
        groupsArray,
        baseURL: baseURL,
        functionName: functionName,
      );
      return SourceEpisodeCatalog(
        lines: groups.isEmpty ? const [] : [SourcePlayLine(groups: groups)],
      );
    }

    // Shape 4: `{ episodes: [...] }`
    final episodesArray = root['episodes']?.arrayValue;
    if (episodesArray != null) {
      final episodes = _decodeEpisodeArray(
        episodesArray,
        baseURL: baseURL,
        functionName: functionName,
      );
      return SourceEpisodeCatalog(
        lines: episodes.isEmpty
            ? const []
            : [
                SourcePlayLine(
                  groups: [SourceEpisodeGroup(episodes: episodes)],
                ),
              ],
      );
    }

    throw SourceParserError.invalidScriptOutput(
      function: functionName,
      message: "Episode output object must specify 'lines', 'groups', or 'episodes'.",
    );
  }

  static List<SourceEpisodeGroup> _decodeGroupsArray(
    List<SourceValue> array, {
    required Uri baseURL,
    required String functionName,
  }) {
    final groups = <SourceEpisodeGroup>[];
    for (var groupIdx = 0; groupIdx < array.length; groupIdx++) {
      final groupObj = array[groupIdx].objectValue;
      if (groupObj == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message: 'Episode group at index $groupIdx must be an object.',
        );
      }
      final groupName = _nonEmptyTrimmed(groupObj['name']?.coercedStringValue);
      final episodesArray = groupObj['episodes']?.arrayValue;
      if (episodesArray == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message:
              "Episode group at index $groupIdx is missing an 'episodes' array.",
        );
      }
      groups.add(
        SourceEpisodeGroup(
          name: groupName,
          episodes: _decodeEpisodeArray(
            episodesArray,
            baseURL: baseURL,
            functionName: functionName,
          ),
        ),
      );
    }
    return groups;
  }

  static List<SourceEpisode> _decodeEpisodeArray(
    List<SourceValue> array, {
    required Uri baseURL,
    required String functionName,
  }) {
    final episodes = <SourceEpisode>[];
    for (var epIdx = 0; epIdx < array.length; epIdx++) {
      final epObj = array[epIdx].objectValue;
      if (epObj == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message: 'Episode at index $epIdx must be an object.',
        );
      }
      final title = _nonEmptyTrimmed(
        epObj['title']?.coercedStringValue ?? epObj['name']?.coercedStringValue,
      );
      if (title == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message: "Episode at index $epIdx is missing a non-empty 'title'.",
        );
      }
      final rawLink =
          (epObj['playPageUrl'] ?? epObj['playPageURL'] ?? epObj['url'])
              ?.coercedStringValue;
      final resolvedURL = rawLink == null
          ? null
          : SourceURLResolver.resolve(rawLink, baseURL: baseURL);
      if (resolvedURL == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message:
              "Episode '$title' at index $epIdx has an invalid or missing 'playPageUrl'.",
        );
      }
      episodes.add(SourceEpisode(title: title, playPageURL: resolvedURL));
    }
    return episodes;
  }

  static SourceVideoStream decodeVideoStream(
    SourceValue value, {
    required Uri baseURL,
    required String functionName,
  }) {
    final rawString = _nonEmptyTrimmed(value.stringValue);
    if (rawString != null) {
      final resolved = SourceURLResolver.resolve(rawString, baseURL: baseURL);
      if (resolved == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message: "Returned video URL '$rawString' is invalid.",
        );
      }
      return SourceVideoStream(url: resolved);
    }

    final obj = value.objectValue;
    if (obj != null) {
      final rawURL = _nonEmptyTrimmed(
        (obj['url'] ?? obj['videoUrl'] ?? obj['videoURL'])?.coercedStringValue,
      );
      final resolved = rawURL == null
          ? null
          : SourceURLResolver.resolve(rawURL, baseURL: baseURL);
      if (resolved == null) {
        throw SourceParserError.invalidScriptOutput(
          function: functionName,
          message: "Video output object must contain a valid 'url' string.",
        );
      }
      final headers = <String, String>{};
      final hdrObj = obj['headers']?.objectValue;
      if (hdrObj != null) {
        for (final entry in hdrObj.entries) {
          final text = entry.value.coercedStringValue;
          if (text != null) headers[entry.key] = text;
        }
      }
      return SourceVideoStream(url: resolved, headers: headers);
    }

    throw SourceParserError.invalidScriptOutput(
      function: functionName,
      message: 'Expected a playable URL string or { url, headers? } object.',
    );
  }

  static String _diagnosticErrorCode(Object error) {
    if (error is! SourceParserError) return 'UNKNOWN';
    return switch (error.kind) {
      SourceParserErrorKind.networkFailure => 'NETWORK_ERROR',
      SourceParserErrorKind.httpRequestLimitExceeded => 'HTTP_LIMIT',
      SourceParserErrorKind.scriptExecutionFailed => 'SCRIPT_ERROR',
      SourceParserErrorKind.invalidScriptOutput => 'INVALID_OUTPUT',
      SourceParserErrorKind.invalidRequestConfiguration => 'INVALID_REQUEST',
      SourceParserErrorKind.featureNotConfigured => 'UNSUPPORTED_FEATURE',
      SourceParserErrorKind.cookieVerificationNotConfigured =>
        'COOKIE_UNCONFIGURED',
      SourceParserErrorKind.storageFailure => 'STORAGE_ERROR',
      SourceParserErrorKind.headlessWebViewExecutionFailed => 'HEADLESS_ERROR',
      SourceParserErrorKind.headlessWebViewTimedOut => 'HEADLESS_TIMEOUT',
      _ => 'PARSER_ERROR',
    };
  }

  static bool _hasHeaderIgnoreCase(Map<String, String> headers, String lower) =>
      headers.keys.any((k) => k.toLowerCase() == lower);

  static String? _nonEmptyTrimmed(String? text) {
    final trimmed = text?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
