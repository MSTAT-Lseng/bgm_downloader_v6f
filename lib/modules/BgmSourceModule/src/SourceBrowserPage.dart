// BgmSourceModule
// In-app WebView fallback page for non-native search, episode, and video stages.

import 'dart:async';
import 'dart:collection';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show SystemChrome;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';
import 'SourceNativePlayerView.dart';
import 'SourceWebViewDataStore.dart';
import 'WebViewProgressBar.dart';

/// Loads source requests and playable URLs in an in-app WebView backed by
/// [SourceWebViewDataStore.shared] with custom headers and module-provided
/// WebView user scripts (ad-blocking, page beautification, etc.).
class SourceBrowserPage extends StatefulWidget {
  final SourceBrowserNavigationAction action;
  final SourceParserSession session;
  final SourceWebViewFallbackStage stage;
  final String? title;
  final SourceWebViewDataStore? dataStore;

  const SourceBrowserPage({
    super.key,
    required this.action,
    required this.session,
    required this.stage,
    this.title,
    this.dataStore,
  });

  @override
  State<SourceBrowserPage> createState() => _SourceBrowserPageState();
}

class _SourceBrowserPageState extends State<SourceBrowserPage>
    with WidgetsBindingObserver {
  static const double _appBarToolbarHeight = 60.0;

  late final SourceWebViewDataStore _dataStore;
  final WebViewProgressController _progressController =
      WebViewProgressController();
  final Set<String> _hydratedOrigins = <String>{};
  late final List<UserScript> _moduleUserScripts;

  InAppWebViewController? _webViewController;
  bool _prepared = false;
  bool _hasLeft = false;
  bool _isFullscreen = false;
  bool _errorDialogShowing = false;
  bool _invalidSchemeHandled = false;

  String get _effectiveUserAgent {
    for (final entry in widget.action.headers.entries) {
      if (entry.key.toLowerCase() == 'user-agent' && entry.value.isNotEmpty) {
        return entry.value;
      }
    }
    return widget.session.package.manifest.userAgent ??
        BgmSourceParser.defaultUserAgent;
  }

  bool get _hasSupportedInitialScheme {
    final scheme = widget.action.url.scheme.toLowerCase();
    return scheme == 'http' || scheme == 'https';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dataStore = widget.dataStore ?? SourceWebViewDataStore.shared;

    final userScripts = widget.session.webViewUserScripts(widget.stage);
    _moduleUserScripts = userScripts
        .map((script) {
          final injectionTime =
              script.config.injectionTime ==
                  SourceWebViewScriptInjectionTime.documentStart
              ? UserScriptInjectionTime.AT_DOCUMENT_START
              : UserScriptInjectionTime.AT_DOCUMENT_END;
          return UserScript(
            groupName: 'bgmModuleScript',
            source: script.executableSource(),
            injectionTime: injectionTime,
            forMainFrameOnly: script.config.forMainFrameOnly,
          );
        })
        .toList(growable: false);
    if (userScripts.isNotEmpty) {
      BgmSourceModule.logger.i(
        '[${widget.session.package.manifest.packageName}] Loaded ${userScripts.countLabel} WebView user script(s) for stage \'${widget.stage.name}\'',
      );
    }

    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    await _dataStore.prepare();
    if (!mounted) return;
    if (!_hasSupportedInitialScheme) {
      BgmSourceModule.logger.w(
        'Blocked unsupported URL scheme in source WebView: ${widget.action.url}',
      );
      _progressController.hide();
      setState(() => _prepared = true);
      if (!_invalidSchemeHandled) {
        _invalidSchemeHandled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(
              GlassDialog.show<void>(
                context: context,
                title: '无法打开链接',
                message: '该搜索源返回了不支持的网页链接。',
                actions: <GlassDialogAction>[
                  GlassDialogAction(
                    label: '好',
                    isPrimary: true,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            );
          }
        });
      }
      return;
    }
    BgmSourceModule.logger.v(
      'Loading source browser URL (stage=${widget.stage.name}): ${widget.action.url}',
    );
    setState(() => _prepared = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_captureMainFrameSessionStorage());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _leaveAndCleanup();
    _progressController.dispose();
    super.dispose();
  }

  void _setFullscreen(bool fullscreen) {
    if (_hasLeft || _isFullscreen == fullscreen) return;
    _isFullscreen = fullscreen;
    // The WebView plugin manages system bars for its native fullscreen view.
    unawaited(
      SystemChrome.setPreferredOrientations(
        fullscreen
            ? SourceNativePlayerOrientation.fullScreenOrientations
            : SourceNativePlayerOrientation.portraitOrientations,
      ),
    );
  }

  void _leaveAndCleanup() {
    if (_hasLeft) return;
    _setFullscreen(false);
    _hasLeft = true;
    final controller = _webViewController;
    _webViewController = null;
    if (controller == null) return;
    unawaited(() async {
      await _captureMainFrameSessionStorage(controller: controller);
      try {
        await controller.stopLoading();
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri('about:blank')),
        );
      } catch (_) {}
    }());
  }

  UnmodifiableListView<UserScript> _buildAllUserScripts() {
    final all = <UserScript>[
      ..._moduleUserScripts,
      _dataStore.makeSessionStorageUserScript(
        excludingHydratedOrigins: _hydratedOrigins,
      ),
    ];
    return UnmodifiableListView<UserScript>(all);
  }

  Future<void> _reinstallUserScripts() async {
    final controller = _webViewController;
    if (controller == null || _hasLeft) return;
    try {
      await controller.removeAllUserScripts();
      await controller.addUserScripts(userScripts: _buildAllUserScripts());
    } catch (_) {}
  }

  void _handleSessionStorageMessage(List<dynamic> args) {
    if (args.isEmpty) return;
    final body = args.first;
    if (body is! Map) return;
    final type = body['type'];
    final origin = body['origin'];
    if (type is! String ||
        origin is! String ||
        !SourceWebViewDataStore.isSupportedOrigin(origin)) {
      return;
    }

    switch (type) {
      case 'hydrated':
        if (_hydratedOrigins.add(origin)) {
          unawaited(_reinstallUserScripts());
        }
      case 'save':
        final rawEntries = body['entries'];
        if (rawEntries is! Map) return;
        final entries = <String, String>{
          for (final kv in rawEntries.entries)
            if (kv.key is String && kv.value != null)
              kv.key as String: kv.value.toString(),
        };
        if (entries.isNotEmpty || _hydratedOrigins.contains(origin)) {
          unawaited(_dataStore.saveSessionStorage(entries, forOrigin: origin));
        }
    }
  }

  Future<void> _captureMainFrameSessionStorage({
    InAppWebViewController? controller,
  }) async {
    final target = controller ?? _webViewController;
    if (target == null) return;
    try {
      final result = await target.evaluateJavascript(
        source: SourceWebViewDataStore.sessionStorageCaptureScript,
      );
      if (result is! Map) return;
      final origin = result['origin'];
      final rawEntries = result['entries'];
      if (origin is! String ||
          !SourceWebViewDataStore.isSupportedOrigin(origin) ||
          rawEntries is! Map) {
        return;
      }
      final entries = <String, String>{
        for (final kv in rawEntries.entries)
          if (kv.key is String && kv.value != null)
            kv.key as String: kv.value.toString(),
      };
      if (entries.isNotEmpty || _hydratedOrigins.contains(origin)) {
        await _dataStore.saveSessionStorage(entries, forOrigin: origin);
      }
    } catch (_) {}
  }

  URLRequest _buildInitialRequest() => URLRequest(
    url: WebUri.uri(widget.action.url),
    method: widget.action.method.rawValue,
    headers: widget.action.headers.isEmpty ? null : widget.action.headers,
    body: widget.action.body,
  );

  Future<void> _reload() async {
    final controller = _webViewController;
    if (controller == null) return;
    final current = await controller.getUrl();
    if (current != null && current.toString() != 'about:blank') {
      await controller.reload();
    } else if (_hasSupportedInitialScheme) {
      await controller.loadUrl(urlRequest: _buildInitialRequest());
    }
  }

  bool _isCancelledError(WebResourceError error) {
    if (error.type == WebResourceErrorType.CANCELLED) return true;
    final desc = error.description.toUpperCase();
    return desc.contains('ERR_ABORTED') || desc.contains('-999');
  }

  Future<void> _showError(WebResourceError error) async {
    if (_isCancelledError(error) || _hasLeft || _errorDialogShowing) return;
    BgmSourceModule.logger.e(
      'Source browser navigation failed (${widget.action.url}): ${error.description}',
    );
    _progressController.hide();
    if (!mounted) return;
    _errorDialogShowing = true;
    try {
      await GlassDialog.show<void>(
        context: context,
        title: '打开页面失败',
        message: error.description,
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(),
          ),
          GlassDialogAction(
            label: '重试',
            isPrimary: true,
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(_reload());
            },
          ),
        ],
      );
    } finally {
      _errorDialogShowing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final mediaPadding = MediaQuery.paddingOf(context);
    final topInset = mediaPadding.top + _appBarToolbarHeight;
    final pageTitle = widget.title ?? widget.session.package.manifest.name;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _leaveAndCleanup();
      },
      child: GlassScaffold(
        backgroundColor: backgroundColor,
        appBar: GlassAppBar(
          toolbarHeight: _appBarToolbarHeight,
          leading: GlassIconButton(
            icon: const Icon(CupertinoIcons.back),
            semanticLabel: '返回',
            onPressed: () {
              _leaveAndCleanup();
              Navigator.of(context).maybePop();
            },
          ),
          title: Text(pageTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: <Widget>[
            GlassIconButton(
              icon: const Icon(CupertinoIcons.refresh),
              semanticLabel: '刷新',
              onPressed: _hasSupportedInitialScheme
                  ? () => unawaited(_reload())
                  : null,
            ),
          ],
        ),
        body: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.only(top: topInset),
            child: Stack(
              children: <Widget>[
                if (!_prepared)
                  const Center(child: CupertinoActivityIndicator())
                else if (_hasSupportedInitialScheme)
                  InAppWebView(
                    initialUrlRequest: _buildInitialRequest(),
                    initialUserScripts: _buildAllUserScripts(),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      databaseEnabled: true,
                      userAgent: _effectiveUserAgent,
                      allowsInlineMediaPlayback: false,
                      mediaPlaybackRequiresUserGesture: false,
                      useShouldOverrideUrlLoading: true,
                      supportMultipleWindows: true,
                      javaScriptCanOpenWindowsAutomatically: false,
                      thirdPartyCookiesEnabled: true,
                    ),
                    onWebViewCreated: (controller) {
                      _webViewController = controller;
                      controller.addJavaScriptHandler(
                        handlerName: SourceWebViewDataStore
                            .sessionStorageMessageHandlerName,
                        callback: (args) {
                          _handleSessionStorageMessage(args);
                          return null;
                        },
                      );
                    },
                    onEnterFullscreen: (_) => _setFullscreen(true),
                    onExitFullscreen: (_) => _setFullscreen(false),
                    onLoadStart: (_, _) {
                      if (!_hasLeft) _progressController.start();
                    },
                    onProgressChanged: (_, progress) {
                      if (_hasLeft || progress >= 100) return;
                      _progressController.update(progress / 100.0);
                    },
                    onLoadStop: (_, _) {
                      if (_hasLeft) return;
                      _progressController.finish();
                      unawaited(_captureMainFrameSessionStorage());
                    },
                    shouldOverrideUrlLoading: (_, navigationAction) async {
                      final scheme =
                          navigationAction.request.url?.scheme.toLowerCase() ??
                          '';
                      const allowed = {'http', 'https', 'about', 'blob'};
                      return allowed.contains(scheme)
                          ? NavigationActionPolicy.ALLOW
                          : NavigationActionPolicy.CANCEL;
                    },
                    onCreateWindow: (controller, createWindowAction) async {
                      final url = createWindowAction.request.url;
                      final scheme = url?.scheme.toLowerCase() ?? '';
                      if (url != null &&
                          (scheme == 'http' || scheme == 'https')) {
                        await controller.loadUrl(
                          urlRequest: createWindowAction.request,
                        );
                      }
                      return false;
                    },
                    onReceivedError: (_, request, error) {
                      if (request.isForMainFrame == false) return;
                      unawaited(_showError(error));
                    },
                  ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: WebViewProgressBar(controller: _progressController),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

extension _ListCountLabel on List<Object> {
  String get countLabel => '$length';
}
