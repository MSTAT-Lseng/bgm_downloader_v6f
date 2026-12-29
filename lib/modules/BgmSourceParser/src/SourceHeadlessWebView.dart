// BgmSourceParser
// Headless WebView contracts, authorization coordinator, and Android runner.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter/widgets.dart' show GlobalKey, NavigatorState;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'BgmSourceParser.dart';
import 'SourceManifest.dart';
import 'SourceModels.dart';
import 'SourceParserError.dart';
import 'SourcePersistentStore.dart';
import 'SourceValue.dart';
import 'SourceWebViewScript.dart';

/// Native parsing entry stage that may request execution inside a headless WebView.
enum SourceHeadlessWebViewStage {
  search('search', '搜索结果解析'),
  episodes('episodes', '剧集解析'),
  video('video', '获取视频链接');

  final String rawValue;

  /// User-facing Chinese label for the parsing stage.
  final String displayName;

  const SourceHeadlessWebViewStage(this.rawValue, this.displayName);

  static SourceHeadlessWebViewStage? fromRaw(String raw) => switch (raw) {
    'search' => SourceHeadlessWebViewStage.search,
    'episodes' => SourceHeadlessWebViewStage.episodes,
    'video' => SourceHeadlessWebViewStage.video,
    _ => null,
  };
}

/// Persisted per-module user decision for headless WebView invocations.
enum SourceHeadlessWebViewAuthorization {
  notDetermined('notDetermined'),
  allowed('allowed'),
  denied('denied');

  final String rawValue;

  const SourceHeadlessWebViewAuthorization(this.rawValue);

  static SourceHeadlessWebViewAuthorization? fromRaw(String? raw) =>
      switch (raw) {
        'notDetermined' => SourceHeadlessWebViewAuthorization.notDetermined,
        'allowed' => SourceHeadlessWebViewAuthorization.allowed,
        'denied' => SourceHeadlessWebViewAuthorization.denied,
        _ => null,
      };
}

/// Metadata passed to the authorization handler on a module's first headless WebView request.
class SourceHeadlessWebViewAuthorizationPrompt {
  final String packageName;
  final String sourceName;
  final SourceHeadlessWebViewStage stage;
  final Uri targetURL;

  const SourceHeadlessWebViewAuthorizationPrompt({
    required this.packageName,
    required this.sourceName,
    required this.stage,
    required this.targetURL,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceHeadlessWebViewAuthorizationPrompt &&
      other.packageName == packageName &&
      other.sourceName == sourceName &&
      other.stage == stage &&
      other.targetURL == targetURL;

  @override
  int get hashCode => Object.hash(packageName, sourceName, stage, targetURL);
}

/// Outcome returned by an authorization prompt.
enum SourceHeadlessWebViewAuthorizationDecision {
  /// User allowed headless WebView usage (persisted as [SourceHeadlessWebViewAuthorization.allowed]).
  allow,

  /// User denied headless WebView usage (persisted as [SourceHeadlessWebViewAuthorization.denied]).
  deny,

  /// No interactive presenter was available (not persisted; treated as unapproved for this call).
  unavailable,
}

/// Custom hook used to ask the user for headless WebView permission (defaults to a [GlassDialog]).
typedef SourceHeadlessWebViewAuthorizationHandler =
    Future<SourceHeadlessWebViewAuthorizationDecision> Function(
      SourceHeadlessWebViewAuthorizationPrompt prompt,
    );

/// Host configuration providing the root [NavigatorState] key used to present
/// default first-time headless WebView authorization dialogs.
abstract final class SourceHeadlessWebViewHost {
  static GlobalKey<NavigatorState>? navigatorKey;
}

/// Explicit callback interface and data contract exposed by the parser to the headless WebView.
class SourceHeadlessWebViewContract {
  final String version;
  final SourceHeadlessWebViewStage stage;
  final String bridgeGlobal;
  final String resolveMethod;
  final String genericResolveMethod;
  final String rejectMethod;
  final String resultType;
  final SourceValue payloadSchema;

  const SourceHeadlessWebViewContract({
    this.version = BgmSourceParser.version,
    required this.stage,
    this.bridgeGlobal = '__bgmParser',
    required this.resolveMethod,
    this.genericResolveMethod = 'resolve',
    this.rejectMethod = 'reject',
    required this.resultType,
    required this.payloadSchema,
  });

  /// Returns the canonical parser-to-WebView callback contract for [stage].
  static SourceHeadlessWebViewContract standard(
    SourceHeadlessWebViewStage stage,
  ) => switch (stage) {
    SourceHeadlessWebViewStage.search => SourceHeadlessWebViewContract(
      stage: SourceHeadlessWebViewStage.search,
      resolveMethod: 'resolveSearch',
      resultType: 'SearchResult',
      payloadSchema: SourceValue.object({
        'oneOf': SourceValue.array([
          SourceValue.object({
            'type': const SourceStringValue('array'),
            'items': SourceValue.object({
              'type': const SourceStringValue('object'),
              'required': SourceValue.array([
                const SourceStringValue('title'),
                const SourceStringValue('detailUrl'),
              ]),
              'properties': SourceValue.object({
                'title': const SourceStringValue('String (non-empty)'),
                'detailUrl': const SourceStringValue(
                  'String (absolute or relative URL; aliases: detailURL, url)',
                ),
              }),
            }),
          }),
          SourceValue.object({
            'type': const SourceStringValue('object'),
            'properties': SourceValue.object({
              'items': const SourceStringValue(
                'Array<{ title: String, detailUrl: String }> (alias: results)',
              ),
              'message': const SourceStringValue(
                'String (optional custom empty/error message; aliases: error, emptyMessage)',
              ),
            }),
          }),
        ]),
      }),
    ),

    SourceHeadlessWebViewStage.episodes => SourceHeadlessWebViewContract(
      stage: SourceHeadlessWebViewStage.episodes,
      resolveMethod: 'resolveEpisodes',
      resultType: 'EpisodeCatalog',
      payloadSchema: SourceValue.object({
        'oneOf': SourceValue.array([
          SourceValue.object({
            'type': const SourceStringValue('object'),
            'required': SourceValue.array([const SourceStringValue('lines')]),
            'description': const SourceStringValue(
              '{ lines: [{ name?: String, groups?: [{ name?: String, episodes: Episode[] }], episodes?: Episode[] }] } (alias: routes)',
            ),
          }),
          SourceValue.object({
            'type': const SourceStringValue('object'),
            'required': SourceValue.array([const SourceStringValue('groups')]),
            'description': const SourceStringValue(
              '{ groups: [{ name?: String, episodes: Episode[] }] }',
            ),
          }),
          SourceValue.object({
            'type': const SourceStringValue('object'),
            'required': SourceValue.array([
              const SourceStringValue('episodes'),
            ]),
            'description': const SourceStringValue('{ episodes: Episode[] }'),
          }),
          SourceValue.object({
            'type': const SourceStringValue('array'),
            'description': const SourceStringValue(
              'Episode[] where Episode is { title: String (alias: name), playPageUrl: String (aliases: playPageURL, url) }',
            ),
          }),
        ]),
      }),
    ),

    SourceHeadlessWebViewStage.video => SourceHeadlessWebViewContract(
      stage: SourceHeadlessWebViewStage.video,
      resolveMethod: 'resolveVideo',
      resultType: 'VideoStream',
      payloadSchema: SourceValue.object({
        'oneOf': SourceValue.array([
          SourceValue.object({
            'type': const SourceStringValue('string'),
            'description': const SourceStringValue(
              'Direct playable video URL (absolute or relative to final frame URL)',
            ),
          }),
          SourceValue.object({
            'type': const SourceStringValue('object'),
            'required': SourceValue.array([const SourceStringValue('url')]),
            'properties': SourceValue.object({
              'url': const SourceStringValue(
                'String (playable URL; aliases: videoUrl, videoURL)',
              ),
              'headers': const SourceStringValue(
                'Object<{ [name: String]: String }> (optional playback HTTP headers)',
              ),
            }),
          }),
        ]),
      }),
    ),
  };

  /// Serializes this contract to a [SourceValue] for exposure to both native JS and WebView scripts.
  SourceValue toSourceValue() => SourceValue.object({
    'version': SourceValue.string(version),
    'stage': SourceValue.string(stage.rawValue),
    'bridgeGlobal': SourceValue.string(bridgeGlobal),
    'resolveMethod': SourceValue.string(resolveMethod),
    'genericResolveMethod': SourceValue.string(genericResolveMethod),
    'rejectMethod': SourceValue.string(rejectMethod),
    'resultType': SourceValue.string(resultType),
    'payloadSchema': payloadSchema,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceHeadlessWebViewContract &&
      other.version == version &&
      other.stage == stage &&
      other.bridgeGlobal == bridgeGlobal &&
      other.resolveMethod == resolveMethod &&
      other.genericResolveMethod == genericResolveMethod &&
      other.rejectMethod == rejectMethod &&
      other.resultType == resultType &&
      other.payloadSchema == payloadSchema;

  @override
  int get hashCode => Object.hash(
    version,
    stage,
    bridgeGlobal,
    resolveMethod,
    genericResolveMethod,
    rejectMethod,
    resultType,
    payloadSchema,
  );
}

/// Complete instruction descriptor for launching a headless WebView execution.
class SourceHeadlessWebViewRequest {
  final String packageName;
  final String sourceName;
  final SourceHeadlessWebViewStage stage;
  final Uri url;
  final SourceHTTPMethod method;
  final Map<String, String> headers;
  final Uint8List? body;
  final String? htmlString;
  final String userAgent;
  final String scriptSource;
  final String scriptLabel;
  final SourceWebViewScriptInjectionTime injectionTime;
  final bool forMainFrameOnly;
  final Duration timeoutInterval;
  final SourceValue arguments;
  final SourceHeadlessWebViewContract contract;

  SourceHeadlessWebViewRequest({
    required this.packageName,
    required this.sourceName,
    required this.stage,
    required this.url,
    this.method = SourceHTTPMethod.get,
    this.headers = const {},
    this.body,
    this.htmlString,
    required this.userAgent,
    required this.scriptSource,
    this.scriptLabel = 'inline.js',
    this.injectionTime = SourceWebViewScriptInjectionTime.documentEnd,
    this.forMainFrameOnly = false,
    this.timeoutInterval = const Duration(seconds: 30),
    this.arguments = const SourceNullValue(),
    SourceHeadlessWebViewContract? contract,
  }) : contract = contract ?? SourceHeadlessWebViewContract.standard(stage);

  @override
  bool operator ==(Object other) =>
      other is SourceHeadlessWebViewRequest &&
      other.packageName == packageName &&
      other.sourceName == sourceName &&
      other.stage == stage &&
      other.url == url &&
      other.method == method &&
      mapEquals(other.headers, headers) &&
      listEquals(other.body, body) &&
      other.htmlString == htmlString &&
      other.userAgent == userAgent &&
      other.scriptSource == scriptSource &&
      other.scriptLabel == scriptLabel &&
      other.injectionTime == injectionTime &&
      other.forMainFrameOnly == forMainFrameOnly &&
      other.timeoutInterval == timeoutInterval &&
      other.arguments == arguments &&
      other.contract == contract;

  @override
  int get hashCode => Object.hash(
    packageName,
    sourceName,
    stage,
    url,
    method,
    Object.hashAllUnordered(
      headers.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    body == null ? null : Object.hashAll(body!),
    htmlString,
    userAgent,
    scriptSource,
    scriptLabel,
    injectionTime,
    forMainFrameOnly,
    timeoutInterval,
    arguments,
    contract,
  );
}

/// Structured outcome reported back from a headless WebView execution.
sealed class SourceHeadlessWebViewOutput {
  const SourceHeadlessWebViewOutput();

  const factory SourceHeadlessWebViewOutput.resolved({
    required SourceValue value,
    required Uri finalURL,
  }) = SourceHeadlessWebViewResolvedOutput;

  const factory SourceHeadlessWebViewOutput.cookieVerificationRequested({
    String? reason,
  }) = SourceHeadlessWebViewCookieVerificationOutput;

  const factory SourceHeadlessWebViewOutput.searchFailed(String message) =
      SourceHeadlessWebViewSearchFailedOutput;
}

final class SourceHeadlessWebViewResolvedOutput
    extends SourceHeadlessWebViewOutput {
  final SourceValue value;
  final Uri finalURL;

  const SourceHeadlessWebViewResolvedOutput({
    required this.value,
    required this.finalURL,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceHeadlessWebViewResolvedOutput &&
      other.value == value &&
      other.finalURL == finalURL;

  @override
  int get hashCode => Object.hash(value, finalURL);
}

final class SourceHeadlessWebViewCookieVerificationOutput
    extends SourceHeadlessWebViewOutput {
  final String? reason;

  const SourceHeadlessWebViewCookieVerificationOutput({this.reason});

  @override
  bool operator ==(Object other) =>
      other is SourceHeadlessWebViewCookieVerificationOutput &&
      other.reason == reason;

  @override
  int get hashCode => reason.hashCode;
}

final class SourceHeadlessWebViewSearchFailedOutput
    extends SourceHeadlessWebViewOutput {
  final String message;

  const SourceHeadlessWebViewSearchFailedOutput(this.message);

  @override
  bool operator ==(Object other) =>
      other is SourceHeadlessWebViewSearchFailedOutput &&
      other.message == message;

  @override
  int get hashCode => message.hashCode;
}

/// Execution backend that runs a [SourceHeadlessWebViewRequest] and returns its structured result.
abstract interface class SourceHeadlessWebViewExecutor {
  Future<SourceHeadlessWebViewOutput> execute(
    SourceHeadlessWebViewRequest request, {
    required SourcePersistentStore store,
  });
}

// MARK: - Serialized Authorization Coordinator

/// Coordinates per-module first-time user authorization prompts so only one prompt runs at a time.
class SourceHeadlessWebViewAuthorizationCoordinator {
  static final SourceHeadlessWebViewAuthorizationCoordinator shared =
      SourceHeadlessWebViewAuthorizationCoordinator();

  Future<void> _queue = Future<void>.value();

  Future<({bool approved, String status})> requestAuthorization({
    required SourceHeadlessWebViewAuthorizationPrompt prompt,
    required SourcePersistentStore store,
    SourceHeadlessWebViewAuthorizationHandler? customHandler,
  }) => _enqueue(() async {
    // Re-check persisted state under serialization in case a previous queued prompt already resolved it.
    switch (store.headlessWebViewAuthorization()) {
      case SourceHeadlessWebViewAuthorization.allowed:
        return (approved: true, status: 'allowed');
      case SourceHeadlessWebViewAuthorization.denied:
        return (approved: false, status: 'denied');
      case SourceHeadlessWebViewAuthorization.notDetermined:
        break;
    }

    final decision = customHandler != null
        ? await customHandler(prompt)
        : await _presentDefaultPrompt(prompt);

    switch (decision) {
      case SourceHeadlessWebViewAuthorizationDecision.allow:
        try {
          await store.setHeadlessWebViewAuthorization(
            SourceHeadlessWebViewAuthorization.allowed,
          );
        } catch (error) {
          BgmSourceParser.logger.e(
            '[${prompt.packageName}] Failed to persist headless WebView allow decision',
            error: error,
          );
        }
        BgmSourceParser.logger.i(
          '[${prompt.packageName}] User allowed headless WebView (stage=${prompt.stage.rawValue})',
        );
        return (approved: true, status: 'allowed');

      case SourceHeadlessWebViewAuthorizationDecision.deny:
        try {
          await store.setHeadlessWebViewAuthorization(
            SourceHeadlessWebViewAuthorization.denied,
          );
        } catch (error) {
          BgmSourceParser.logger.e(
            '[${prompt.packageName}] Failed to persist headless WebView deny decision',
            error: error,
          );
        }
        BgmSourceParser.logger.i(
          '[${prompt.packageName}] User denied headless WebView (stage=${prompt.stage.rawValue})',
        );
        return (approved: false, status: 'denied');

      case SourceHeadlessWebViewAuthorizationDecision.unavailable:
        BgmSourceParser.logger.w(
          '[${prompt.packageName}] No active presenter available for headless WebView authorization prompt (stage=${prompt.stage.rawValue})',
        );
        return (approved: false, status: 'unavailable');
    }
  });

  static Future<SourceHeadlessWebViewAuthorizationDecision>
  _presentDefaultPrompt(SourceHeadlessWebViewAuthorizationPrompt prompt) async {
    final navState = SourceHeadlessWebViewHost.navigatorKey?.currentState;
    final overlayContext = navState?.overlay?.context;
    if (navState == null || overlayContext == null || !overlayContext.mounted) {
      return SourceHeadlessWebViewAuthorizationDecision.unavailable;
    }

    final decision =
        await GlassDialog.show<SourceHeadlessWebViewAuthorizationDecision>(
          context: overlayContext,
          title: '“${prompt.sourceName}”想使用“浏览器”',
          message: '使用“浏览器”可解析更多搜索结果和视频，但可能会增加耗电。',
          barrierDismissible: false,
          actions: <GlassDialogAction>[
            GlassDialogAction(
              label: '拒绝',
              onPressed: () =>
                  navState.pop(SourceHeadlessWebViewAuthorizationDecision.deny),
            ),
            GlassDialogAction(
              label: '允许',
              isPrimary: true,
              onPressed: () => navState.pop(
                SourceHeadlessWebViewAuthorizationDecision.allow,
              ),
            ),
          ],
        );
    return decision ?? SourceHeadlessWebViewAuthorizationDecision.deny;
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

// MARK: - Default InAppWebView Executor

/// Default headless browser runner backed by `flutter_inappwebview`'s
/// [HeadlessInAppWebView] with serialized Android cookie snapshotting, seeding,
/// sync-back, restoration, and nested `<iframe>` support.
///
/// NOTE: On Android, `incognito: true` is intentionally NOT used because
/// `flutter_inappwebview` clears the process-wide `CookieManager` singleton.
class InAppSourceHeadlessWebViewExecutor
    implements SourceHeadlessWebViewExecutor {
  static Future<void> _runQueue = Future<void>.value();

  const InAppSourceHeadlessWebViewExecutor();

  @override
  Future<SourceHeadlessWebViewOutput> execute(
    SourceHeadlessWebViewRequest request, {
    required SourcePersistentStore store,
  }) => _enqueue(() {
    final controller = _InAppHeadlessRunController(
      request: request,
      store: store,
    );
    return controller.run();
  });

  static Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _runQueue = _runQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

class _InAppHeadlessRunController {
  static const String _messageHandlerName = 'bgmHeadlessBridge';
  static const Size _viewportSize = Size(390, 844);
  static const Set<String> _allowedSchemes = {
    'http',
    'https',
    'about',
    'blob',
    'data',
  };

  final SourceHeadlessWebViewRequest request;
  final SourcePersistentStore store;
  final String _callbackToken = _generateToken();
  final CookieManager _cookieManager = CookieManager.instance();
  final List<Cookie> _preExistingCookies = <Cookie>[];
  final Map<String, Uri> _snapshotOrigins = <String, Uri>{};
  final Set<Uri> _visitedUrls = <Uri>{};
  final Completer<SourceHeadlessWebViewOutput> _completer =
      Completer<SourceHeadlessWebViewOutput>();

  HeadlessInAppWebView? _headlessWebView;
  InAppWebViewController? _webViewController;
  Timer? _timeoutTimer;
  bool _isFinished = false;
  bool _pluginCookiesAvailable = true;
  String? _lastUncaughtScriptError;

  _InAppHeadlessRunController({required this.request, required this.store}) {
    _recordUrl(request.url);
  }

  static String _generateToken() {
    final rng = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  Future<SourceHeadlessWebViewOutput> run() async {
    BgmSourceParser.logger.i(
      '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
      'Starting headless WebView (url=${request.url}, forMainFrameOnly=${request.forMainFrameOnly}, '
      'timeout=${_clampedTimeoutSeconds()}s)',
    );

    _scheduleTimeout();
    await _snapshotAndSeedCookies();
    if (_isFinished) return _completer.future;

    // On Android, UserScriptInjectionTime.AT_DOCUMENT_END only executes in the
    // main frame (onPageFinished) and AT_DOCUMENT_START ignores forMainFrameOnly.
    // Both scripts are injected at AT_DOCUMENT_START with forMainFrameOnly: false;
    // the module wrapper enforces forMainFrameOnly and documentEnd deferral in JS.
    final userScripts = UnmodifiableListView<UserScript>(<UserScript>[
      UserScript(
        groupName: 'bgmHeadlessBootstrap',
        source: _makeBootstrapJavaScript(request, _callbackToken),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
        allowedOriginRules: const <String>{'*'},
      ),
      UserScript(
        groupName: 'bgmHeadlessModule',
        source: _makeModuleJavaScript(request, _callbackToken),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
        allowedOriginRules: const <String>{'*'},
      ),
    ]);

    final headless = HeadlessInAppWebView(
      initialSize: _viewportSize,
      initialUserScripts: userScripts,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        userAgent: request.userAgent,
        allowsInlineMediaPlayback: true,
        mediaPlaybackRequiresUserGesture: true,
        javaScriptCanOpenWindowsAutomatically: false,
        supportMultipleWindows: true,
        useShouldOverrideUrlLoading: true,
        thirdPartyCookiesEnabled: true,
      ),
      // Do NOT pass initialUrlRequest or initialData here: on Android,
      // makeInitialLoad fires before Dart completes onWebViewCreated.
      onWebViewCreated: (controller) {
        _webViewController = controller;
        controller.addJavaScriptHandler(
          handlerName: _messageHandlerName,
          callback: (args) {
            _handleBridgeMessage(args);
            return null;
          },
        );
        unawaited(_loadTarget(controller));
      },
      onLoadStart: (_, url) => _recordWebUri(url),
      onLoadStop: (_, url) => _recordWebUri(url),
      onUpdateVisitedHistory: (_, url, _) => _recordWebUri(url),
      shouldOverrideUrlLoading: (_, navigationAction) async {
        final scheme = navigationAction.request.url?.scheme.toLowerCase() ?? '';
        return _allowedSchemes.contains(scheme)
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
      onCreateWindow: (_, _) async => false,
      onJsAlert: (_, _) async => JsAlertResponse(handledByClient: true),
      onJsConfirm: (_, _) async => JsConfirmResponse(
        handledByClient: true,
        action: JsConfirmResponseAction.CANCEL,
      ),
      onJsPrompt: (_, _) async => JsPromptResponse(
        handledByClient: true,
        action: JsPromptResponseAction.CANCEL,
      ),
      onReceivedError: (_, webRequest, error) {
        if (_isFinished || webRequest.isForMainFrame == false) return;
        if (_isCancelledError(error)) return;
        final err = SourceParserError.headlessWebViewExecutionFailed(
          stage: request.stage,
          message: error.description,
        );
        BgmSourceParser.logger.e(
          '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] Main frame navigation failed',
          error: err,
        );
        unawaited(
          _completeWithError(err, syncCookies: false, clearCookiesFirst: false),
        );
      },
      onRenderProcessGone: (_, detail) {
        if (_isFinished) return;
        final err = SourceParserError.headlessWebViewExecutionFailed(
          stage: request.stage,
          message: 'WebView 渲染进程已退出（didCrash=${detail.didCrash}）。',
        );
        unawaited(
          _completeWithError(err, syncCookies: false, clearCookiesFirst: false),
        );
      },
    );
    _headlessWebView = headless;

    try {
      await headless.run();
    } on MissingPluginException {
      await _completeWithError(
        SourceParserError.headlessWebViewExecutionFailed(
          stage: request.stage,
          message: '当前运行环境不支持 WebView。',
        ),
        syncCookies: false,
        clearCookiesFirst: false,
      );
    } catch (error) {
      await _completeWithError(
        SourceParserError.headlessWebViewExecutionFailed(
          stage: request.stage,
          message: error.toString(),
        ),
        syncCookies: false,
        clearCookiesFirst: false,
      );
    }

    return _completer.future;
  }

  int _clampedTimeoutSeconds() {
    final seconds = request.timeoutInterval.inMilliseconds / 1000.0;
    return (seconds < 1.0 ? 1.0 : seconds).round();
  }

  void _scheduleTimeout() {
    final duration = request.timeoutInterval < const Duration(seconds: 1)
        ? const Duration(seconds: 1)
        : request.timeoutInterval;
    final seconds = _clampedTimeoutSeconds();
    _timeoutTimer = Timer(duration, () {
      if (_isFinished) return;
      final lastError = _lastUncaughtScriptError;
      final error = (lastError != null && lastError.isNotEmpty)
          ? SourceParserError.headlessWebViewExecutionFailed(
              stage: request.stage,
              message: '执行超时（最后脚本异常：$lastError）',
            )
          : SourceParserError.headlessWebViewTimedOut(
              stage: request.stage,
              seconds: seconds,
            );
      BgmSourceParser.logger.e(
        '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] Timed out after ${seconds}s',
        error: error,
      );
      unawaited(
        _completeWithError(error, syncCookies: false, clearCookiesFirst: false),
      );
    });
  }

  void _recordWebUri(WebUri? webUri) {
    if (webUri == null) return;
    _recordUrl(webUri.uriValue);
  }

  void _recordUrl(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return;
    _visitedUrls.add(uri);
    final key = '$scheme://${uri.host.toLowerCase()}';
    _snapshotOrigins.putIfAbsent(key, () => uri);
  }

  Future<void> _snapshotAndSeedCookies() async {
    final storedCookies = store.cookies();
    for (final stored in storedCookies) {
      if (stored.domain.isNotEmpty) {
        final fallbackScheme = request.url.scheme.toLowerCase();
        final scheme = stored.isSecure
            ? 'https'
            : (fallbackScheme == 'http' || fallbackScheme == 'https'
                  ? fallbackScheme
                  : 'https');
        final seedOrigin = Uri(scheme: scheme, host: stored.domain, path: '/');
        _recordUrl(seedOrigin);
      }
    }

    try {
      for (final origin in _snapshotOrigins.values) {
        final existing = await _cookieManager.getCookies(
          url: WebUri.uri(origin),
        );
        _preExistingCookies.addAll(existing);
        await _cookieManager.deleteCookies(url: WebUri.uri(origin));
      }

      for (final stored in storedCookies) {
        final seedUrl = stored.domain.isNotEmpty
            ? Uri(
                scheme: stored.isSecure
                    ? 'https'
                    : (request.url.scheme.isNotEmpty
                          ? request.url.scheme
                          : 'https'),
                host: stored.domain,
                path: stored.path,
              )
            : request.url;
        await _cookieManager.setCookie(
          url: WebUri.uri(seedUrl),
          name: stored.name,
          value: stored.value,
          domain: stored.domain.isNotEmpty ? stored.domain : null,
          path: stored.path,
          expiresDate: stored.expiresAt?.millisecondsSinceEpoch,
          isSecure: stored.isSecure,
          isHttpOnly: stored.isHTTPOnly,
        );
      }
    } on MissingPluginException {
      _pluginCookiesAvailable = false;
    } catch (error) {
      BgmSourceParser.logger.w(
        '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
        'Failed to snapshot/seed cookies: $error',
      );
    }
  }

  Future<void> _syncCookiesToStore() async {
    if (!_pluginCookiesAvailable) return;
    try {
      final deduped = <String, SourceStoredCookie>{};
      for (final url in _visitedUrls) {
        final fetched = await _cookieManager.getCookies(url: WebUri.uri(url));
        for (final cookie in fetched) {
          final rawDomain = cookie.domain?.trim() ?? '';
          final resolvedDomain = rawDomain.isNotEmpty ? rawDomain : url.host;
          final rawPath = cookie.path ?? '';
          final resolvedPath = rawPath.isNotEmpty ? rawPath : '/';
          final expiresAt = cookie.expiresDate != null
              ? DateTime.fromMillisecondsSinceEpoch(
                  cookie.expiresDate!,
                  isUtc: true,
                )
              : null;
          final stored = SourceStoredCookie(
            name: cookie.name,
            value: cookie.value?.toString() ?? '',
            domain: resolvedDomain,
            path: resolvedPath,
            expiresAt: expiresAt,
            isSecure: cookie.isSecure ?? false,
            isHTTPOnly: cookie.isHttpOnly ?? false,
          );
          deduped['${stored.name}|${stored.domain}|${stored.path}'] = stored;
        }
      }
      if (deduped.isNotEmpty) {
        await store.upsertCookies(deduped.values.toList(growable: false));
      }
    } on MissingPluginException {
      _pluginCookiesAvailable = false;
    } catch (error) {
      BgmSourceParser.logger.w(
        '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
        'Failed to sync cookies back to store: $error',
      );
    }
  }

  Future<void> _restorePreExistingCookies() async {
    if (!_pluginCookiesAvailable) return;
    try {
      final clearedHosts = <String>{};
      for (final url in _visitedUrls) {
        final key = '${url.scheme.toLowerCase()}://${url.host.toLowerCase()}';
        if (clearedHosts.add(key)) {
          await _cookieManager.deleteCookies(url: WebUri.uri(url));
        }
      }
      for (final cookie in _preExistingCookies) {
        final domain = cookie.domain?.trim() ?? '';
        final cleanDomain = domain.startsWith('.')
            ? domain.substring(1)
            : domain;
        final seedUrl = cleanDomain.isNotEmpty
            ? Uri(scheme: 'https', host: cleanDomain, path: cookie.path ?? '/')
            : request.url;
        await _cookieManager.setCookie(
          url: WebUri.uri(seedUrl),
          name: cookie.name,
          value: cookie.value?.toString() ?? '',
          domain: domain.isNotEmpty ? domain : null,
          path: cookie.path ?? '/',
          expiresDate: cookie.expiresDate,
          isSecure: cookie.isSecure,
          isHttpOnly: cookie.isHttpOnly,
        );
      }
    } on MissingPluginException {
      _pluginCookiesAvailable = false;
    } catch (error) {
      BgmSourceParser.logger.w(
        '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
        'Failed to restore pre-existing WebView cookies: $error',
      );
    }
  }

  Future<void> _loadTarget(InAppWebViewController controller) async {
    if (_isFinished) return;
    try {
      final htmlString = request.htmlString;
      if (htmlString != null) {
        final baseUri = WebUri.uri(request.url);
        await controller.loadData(
          data: htmlString,
          baseUrl: baseUri,
          historyUrl: baseUri,
        );
        return;
      }

      if (request.method == SourceHTTPMethod.post) {
        await controller.loadUrl(
          urlRequest: URLRequest(
            url: WebUri.uri(request.url),
            method: 'POST',
            headers: request.headers.isEmpty ? null : request.headers,
            body: request.body ?? Uint8List(0),
          ),
        );
        return;
      }

      await controller.loadUrl(
        urlRequest: URLRequest(
          url: WebUri.uri(request.url),
          method: request.method.rawValue,
          headers: request.headers.isEmpty ? null : request.headers,
        ),
      );
    } catch (error) {
      await _completeWithError(
        SourceParserError.headlessWebViewExecutionFailed(
          stage: request.stage,
          message: error.toString(),
        ),
        syncCookies: false,
        clearCookiesFirst: false,
      );
    }
  }

  // MARK: - Bridge Message Handling

  void _handleBridgeMessage(List<dynamic> args) {
    if (_isFinished || args.isEmpty) return;
    final raw = args.first;
    Map<Object?, Object?>? body;
    if (raw is Map) {
      body = raw;
    } else if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        body = decoded is Map ? decoded : null;
      } catch (_) {
        body = null;
      }
    } else {
      body = null;
    }
    if (body == null) return;

    final token = body['token'];
    final action = body['action'];
    if (token is! String || token != _callbackToken || action is! String) {
      return;
    }

    switch (action) {
      case 'log':
        final level = (body['level'] as String? ?? 'log').toLowerCase();
        final text = body['message'] as String? ?? '';
        final formatted =
            '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] $text';
        switch (level) {
          case 'error':
            BgmSourceParser.logger.e(formatted);
          case 'warn':
          case 'warning':
            BgmSourceParser.logger.w(formatted);
          case 'info':
            BgmSourceParser.logger.i(formatted);
          default:
            BgmSourceParser.logger.v(formatted);
        }

      case 'uncaughtError':
        final text = body['message'] as String? ?? 'Unknown script error';
        _lastUncaughtScriptError = text;
        BgmSourceParser.logger.e(
          '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
          'Uncaught script error: $text',
        );

      case 'resolve':
        final payloadJSON = body['payloadJSON'] as String? ?? 'null';
        final rawFrameURL = body['frameURL'] as String?;
        final resolvedFrameURL = rawFrameURL != null
            ? SourceURLResolver.resolve(rawFrameURL, baseURL: request.url)
            : null;
        if (resolvedFrameURL != null) {
          _recordUrl(resolvedFrameURL);
        }
        final finalURL = resolvedFrameURL ?? request.url;
        try {
          final value = SourceValue.fromJSONString(payloadJSON);
          BgmSourceParser.logger.i(
            '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
            'Resolved result from frame=$finalURL',
          );
          unawaited(
            _completeWithValue(
              SourceHeadlessWebViewOutput.resolved(
                value: value,
                finalURL: finalURL,
              ),
              syncCookies: true,
              clearCookiesFirst: false,
            ),
          );
        } catch (error) {
          unawaited(
            _completeWithError(
              SourceParserError.invalidScriptOutput(
                function: 'headlessWebView(${request.stage.rawValue})',
                message: 'Unable to decode callback JSON: $error',
              ),
              syncCookies: false,
              clearCookiesFirst: false,
            ),
          );
        }

      case 'reject':
        final rawMessage = (body['message'] as String?)?.trim() ?? '';
        final detail = rawMessage.isEmpty ? '无头浏览器脚本主动拒绝了本次解析。' : rawMessage;
        final err = SourceParserError.headlessWebViewExecutionFailed(
          stage: request.stage,
          message: detail,
        );
        BgmSourceParser.logger.w(
          '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] Rejected: $detail',
        );
        unawaited(
          _completeWithError(err, syncCookies: false, clearCookiesFirst: false),
        );

      case 'failSearch':
        final rawMessage = (body['message'] as String?)?.trim() ?? '';
        final detail = rawMessage.isEmpty ? '搜索失败，请重试。' : rawMessage;
        BgmSourceParser.logger.w(
          '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
          'Custom search failure: $detail',
        );
        unawaited(
          _completeWithValue(
            SourceHeadlessWebViewOutput.searchFailed(detail),
            syncCookies: true,
            clearCookiesFirst: false,
          ),
        );

      case 'requireCookieVerification':
        final rawReason = (body['reason'] as String?)?.trim() ?? '';
        final reason = rawReason.isEmpty ? null : rawReason;
        final invalidate = body['invalidate'] == true;
        BgmSourceParser.logger.w(
          '[${request.packageName}][HeadlessWebView][${request.stage.rawValue}] '
          'Requested cookie verification (invalidate=$invalidate)',
        );
        unawaited(
          _completeWithValue(
            SourceHeadlessWebViewOutput.cookieVerificationRequested(
              reason: reason,
            ),
            syncCookies: !invalidate,
            clearCookiesFirst: invalidate,
          ),
        );
    }
  }

  bool _isCancelledError(WebResourceError error) {
    if (error.type == WebResourceErrorType.CANCELLED) return true;
    final desc = error.description.toUpperCase();
    return desc.contains('ERR_ABORTED') || desc.contains('-999');
  }

  // MARK: - Completion & Cleanup

  Future<void> _completeWithValue(
    SourceHeadlessWebViewOutput output, {
    required bool syncCookies,
    required bool clearCookiesFirst,
  }) => _finish(
    output: output,
    syncCookies: syncCookies,
    clearCookiesFirst: clearCookiesFirst,
  );

  Future<void> _completeWithError(
    Object error, {
    required bool syncCookies,
    required bool clearCookiesFirst,
  }) => _finish(
    error: error,
    syncCookies: syncCookies,
    clearCookiesFirst: clearCookiesFirst,
  );

  Future<void> _finish({
    SourceHeadlessWebViewOutput? output,
    Object? error,
    required bool syncCookies,
    required bool clearCookiesFirst,
  }) async {
    if (_isFinished) return;
    _isFinished = true;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;

    if (clearCookiesFirst) {
      try {
        await store.clearCookies();
      } catch (_) {}
    }

    if (syncCookies) {
      await _syncCookiesToStore();
    }

    await _restorePreExistingCookies();
    await _teardownWebView();

    if (!_completer.isCompleted) {
      if (error != null) {
        _completer.completeError(error);
      } else {
        _completer.complete(output!);
      }
    }
  }

  Future<void> _teardownWebView() async {
    final controller = _webViewController;
    final headless = _headlessWebView;
    _webViewController = null;
    _headlessWebView = null;

    if (controller != null) {
      try {
        await controller.stopLoading();
      } catch (_) {}
      try {
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri('about:blank')),
        );
      } catch (_) {}
    }
    if (headless != null) {
      try {
        await headless.dispose();
      } catch (_) {}
    }
  }

  // MARK: - Injected JavaScript Builders

  static String _makeBootstrapJavaScript(
    SourceHeadlessWebViewRequest request,
    String callbackToken,
  ) {
    final tokenJSON = jsonEncode(callbackToken);
    final versionJSON = jsonEncode(BgmSourceParser.version);
    final stageJSON = jsonEncode(request.stage.rawValue);
    final argsJSON = jsonEncode(request.arguments.toJSONString());
    final contractJSON = jsonEncode(
      request.contract.toSourceValue().toJSONString(),
    );
    const handlerName = _messageHandlerName;

    return '''
(function() {
    if (window.__bgmParser) {
        return;
    }
    var __bgmToken = $tokenJSON;
    var __bgmStage = $stageJSON;
    var __bgmVersion = $versionJSON;
    var __bgmArgsRaw = $argsJSON;
    var __bgmContractRaw = $contractJSON;

    function __bgmSendRaw(payload) {
        try {
            var bridge = window.flutter_inappwebview;
            if (bridge && typeof bridge.callHandler === 'function') {
                bridge.callHandler('$handlerName', payload);
                return;
            }
            if (bridge && typeof bridge._callHandler === 'function') {
                bridge._callHandler('$handlerName', '-1', JSON.stringify([payload]));
                return;
            }
            if (window.top && window.top !== window && window.top.flutter_inappwebview) {
                var topBridge = window.top.flutter_inappwebview;
                if (typeof topBridge._callHandler === 'function') {
                    topBridge._callHandler('$handlerName', '-1', JSON.stringify([payload]));
                }
            }
        } catch (_) {}
    }

    function send(payload) {
        try {
            payload.token = __bgmToken;
            __bgmSendRaw(payload);
        } catch (_) {}
    }

    // Silence programmatic media playback inside headless WebView sessions.
    try {
        if (typeof HTMLMediaElement !== 'undefined' && HTMLMediaElement.prototype && HTMLMediaElement.prototype.play) {
            var __origPlay = HTMLMediaElement.prototype.play;
            HTMLMediaElement.prototype.play = function() {
                try { this.muted = true; this.volume = 0; } catch (_) {}
                return __origPlay.apply(this, arguments);
            };
        }
    } catch (_) {}

    function formatError(error) {
        var msg = String(error);
        var stack = error && error.stack;
        return stack ? msg + '\\n' + String(stack) : msg;
    }

    function formatValue(item) {
        try {
            if (typeof item === 'string') return item;
            if (item instanceof Error) return formatError(item);
            var seen = [];
            var json = JSON.stringify(item, function(k, v) {
                if (typeof v === 'bigint') return String(v) + 'n';
                if (v instanceof Error) return formatError(v);
                if (v === null || typeof v !== 'object') return v;
                while (seen.length && seen[seen.length - 1] !== this) seen.pop();
                if (seen.indexOf(v) >= 0) return '[Circular]';
                seen.push(v);
                return v;
            });
            return json === undefined ? String(item) : json;
        } catch (_) {
            try { return String(item); } catch (_) { return '[Unprintable]'; }
        }
    }

    function formatArgs(list) {
        var out = [];
        for (var i = 0; i < list.length; i++) {
            out.push(formatValue(list[i]));
        }
        return out.join(' ');
    }

    function currentFrameUrl() {
        try {
            return String((window.location && window.location.href) || '');
        } catch (_) {
            return '';
        }
    }

    var __isMainFrame = true;
    try {
        __isMainFrame = (window === window.top);
    } catch (_) {
        __isMainFrame = false;
    }

    var __parsedArgs = null;
    try { __parsedArgs = JSON.parse(__bgmArgsRaw); } catch (_) {}
    var __parsedContract = {};
    try { __parsedContract = JSON.parse(__bgmContractRaw); } catch (_) {}

    function safeResolve(value) {
        var json = 'null';
        try {
            json = (value === undefined) ? 'null' : JSON.stringify(value);
            if (json === undefined) json = 'null';
        } catch (e) {
            send({ action: 'reject', message: 'Failed to serialize headless WebView result: ' + formatError(e) });
            return;
        }
        send({
            action: 'resolve',
            payloadJSON: json,
            frameURL: currentFrameUrl()
        });
    }

    function ensureStage(expected) {
        if (__bgmStage !== expected) {
            var msg = 'Contract stage mismatch: expected ' + expected + ', current stage is ' + __bgmStage;
            send({ action: 'reject', message: msg });
            throw new Error(msg);
        }
    }

    function broadcastToChildFrames(win, envelope) {
        try {
            win.postMessage(envelope, '*');
        } catch (_) {}
        try {
            var frames = win.frames;
            if (!frames) return;
            for (var i = 0; i < frames.length; i++) {
                broadcastToChildFrames(frames[i], envelope);
            }
        } catch (_) {}
    }

    var bridge = {
        version: __bgmVersion,
        stage: __bgmStage,
        isMainFrame: __isMainFrame,
        args: __parsedArgs,
        contract: Object.freeze(__parsedContract),
        resolve: function(result) {
            safeResolve(result);
        },
        resolveSearch: function(result) {
            ensureStage('search');
            safeResolve(result);
        },
        resolveEpisodes: function(result) {
            ensureStage('episodes');
            safeResolve(result);
        },
        resolveVideo: function(result) {
            ensureStage('video');
            safeResolve(result);
        },
        reject: function(errorOrMessage) {
            var msg = (errorOrMessage instanceof Error) ? formatError(errorOrMessage) : String(errorOrMessage === undefined ? '' : errorOrMessage);
            send({ action: 'reject', message: msg });
        },
        failSearch: function(message) {
            send({ action: 'failSearch', message: String(message === undefined ? '' : message) });
        },
        requireCookieVerification: function(reason) {
            send({ action: 'requireCookieVerification', reason: String(reason === undefined ? '' : reason), invalidate: false });
        },
        invalidateCookiesAndRequireVerification: function(reason) {
            send({ action: 'requireCookieVerification', reason: String(reason === undefined ? '' : reason), invalidate: true });
        },
        log: function(level) {
            var rest = Array.prototype.slice.call(arguments, 1);
            send({ action: 'log', level: String(level || 'log'), message: formatArgs(rest) });
        },
        broadcastToFrames: function(data) {
            var envelope = { __bgmFrameBroadcast: true, fromMainFrame: __isMainFrame, data: data };
            var root = window;
            try { if (window.top) root = window.top; } catch (_) {}
            broadcastToChildFrames(root, envelope);
        },
        onFrameMessage: function(callback) {
            if (typeof callback !== 'function') return function() {};
            var listener = function(event) {
                var payload = event && event.data;
                if (payload && payload.__bgmFrameBroadcast === true) {
                    try { callback(payload.data, event); } catch (_) {}
                }
            };
            window.addEventListener('message', listener, false);
            return function() { window.removeEventListener('message', listener, false); };
        }
    };
    Object.defineProperty(bridge, 'frameUrl', {
        enumerable: true,
        configurable: false,
        get: currentFrameUrl
    });
    Object.freeze(bridge);

    Object.defineProperty(window, '__bgmParser', {
        value: bridge,
        writable: false,
        configurable: false,
        enumerable: true
    });
    if (typeof window.bgmParser === 'undefined') {
        Object.defineProperty(window, 'bgmParser', {
            value: bridge,
            writable: false,
            configurable: false,
            enumerable: true
        });
    }

    // Tee console output into the parser logger while preserving original console behavior.
    try {
        if (window.console) {
            ['log', 'debug', 'info', 'warn', 'error'].forEach(function(level) {
                var orig = window.console[level];
                window.console[level] = function() {
                    send({ action: 'log', level: level, message: formatArgs(arguments) });
                    if (typeof orig === 'function') {
                        return orig.apply(window.console, arguments);
                    }
                };
            });
        }
    } catch (_) {}

    window.addEventListener('error', function(event) {
        var detail = (event && event.error) ? formatError(event.error) : String((event && event.message) || 'Unknown error');
        send({ action: 'uncaughtError', message: detail });
    }, true);
    window.addEventListener('unhandledrejection', function(event) {
        var reason = event && event.reason;
        var detail = (reason instanceof Error) ? formatError(reason) : formatValue(reason);
        send({ action: 'uncaughtError', message: 'UnhandledPromiseRejection: ' + detail });
    }, true);
})();
''';
  }

  static String _makeModuleJavaScript(
    SourceHeadlessWebViewRequest request,
    String callbackToken,
  ) {
    final tokenJSON = jsonEncode(callbackToken);
    const handlerName = _messageHandlerName;
    final sourceTag =
        '//# sourceURL=bgm-headless://${request.packageName}/${request.scriptLabel}';
    final mainFrameGuard = request.forMainFrameOnly
        ? '''
    var __bgmIsMain = true;
    try { __bgmIsMain = (window === window.top); } catch (_) { __bgmIsMain = false; }
    if (!__bgmIsMain) return;
'''
        : '';
    final scheduleExecution =
        request.injectionTime == SourceWebViewScriptInjectionTime.documentStart
        ? '    __bgmRunModule();'
        : '''
    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', __bgmRunModule, { once: true });
    } else {
        __bgmRunModule();
    }''';

    return '''
(function() {
$mainFrameGuard    function __bgmPostError(msg) {
        var payload = { token: $tokenJSON, action: 'uncaughtError', message: msg };
        try {
            var bridge = window.flutter_inappwebview;
            if (bridge && typeof bridge.callHandler === 'function') {
                bridge.callHandler('$handlerName', payload);
                return;
            }
            if (bridge && typeof bridge._callHandler === 'function') {
                bridge._callHandler('$handlerName', '-1', JSON.stringify([payload]));
                return;
            }
            if (window.top && window.top !== window && window.top.flutter_inappwebview) {
                var topBridge = window.top.flutter_inappwebview;
                if (typeof topBridge._callHandler === 'function') {
                    topBridge._callHandler('$handlerName', '-1', JSON.stringify([payload]));
                }
            }
        } catch (_) {}
    }
    function __bgmRunModule() {
        try {
            (function() {
${request.scriptSource}
            })();
        } catch (__bgmErr) {
            var __msg = String(__bgmErr) + ((__bgmErr && __bgmErr.stack) ? ('\\n' + String(__bgmErr.stack)) : '');
            __bgmPostError(__msg);
        }
    }
$scheduleExecution
})();
$sourceTag
''';
  }
}
