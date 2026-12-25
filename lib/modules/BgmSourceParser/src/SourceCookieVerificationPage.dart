// BgmSourceParser
// Interactive WebView page for completing captcha / anti-bot cookie verification.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmSourceParser.dart';
import 'SourceModels.dart';
import 'SourceParserSession.dart';
import 'SourcePersistentStore.dart';

/// Presents [SourceCookieVerificationPage] as a fullscreen modal route and
/// resolves to `true` when the user completes verification, or `false` if cancelled.
Future<bool> showSourceCookieVerificationPage(
  BuildContext context, {
  required SourceParserSession session,
  required SourceCookieChallenge challenge,
}) async {
  final result = await Navigator.of(context).push<bool>(
    GlassPageRoute<bool>(
      fullscreenDialog: true,
      builder: (_) =>
          SourceCookieVerificationPage(session: session, challenge: challenge),
    ),
  );
  return result ?? false;
}

/// Interactive `flutter_inappwebview` page that lets the user complete captcha
/// or anti-bot verification for a search source and saves the resulting cookies
/// into the source's [SourcePersistentStore] when tapping "完成验证".
///
/// NOTE: On Android, `incognito: true` is intentionally NOT used because
/// `flutter_inappwebview` can clear the global WebView cookie singleton.
/// Instead, existing cookies for the verification URL are snapshotted before
/// seeding and restored when verification finishes or is cancelled.
class SourceCookieVerificationPage extends StatefulWidget {
  final SourceParserSession session;
  final SourceCookieChallenge challenge;
  final ValueChanged<bool>? onCompletion;

  const SourceCookieVerificationPage({
    super.key,
    required this.session,
    required this.challenge,
    this.onCompletion,
  });

  @override
  State<SourceCookieVerificationPage> createState() =>
      _SourceCookieVerificationPageState();
}

class _SourceCookieVerificationPageState
    extends State<SourceCookieVerificationPage> {
  static const double _appBarToolbarHeight = 60.0;

  final CookieManager _cookieManager = CookieManager.instance();
  final List<Cookie> _preExistingCookies = <Cookie>[];
  late final Set<Uri> _visitedUrls;

  bool _cookiesPrepared = false;
  bool _isSavingCookies = false;
  bool _hasFinished = false;
  double _progress = 0.0;

  @override
  void initState() {
    super.initState();
    _visitedUrls = <Uri>{widget.challenge.verificationURL};
    BgmSourceParser.logger.i(
      '[${widget.challenge.packageName}] Opened cookie verification page: ${widget.challenge.verificationURL}',
    );
    unawaited(_prepareAndSeedCookies());
  }

  Future<void> _prepareAndSeedCookies() async {
    final target = widget.challenge.verificationURL;
    final webTarget = WebUri.uri(target);
    try {
      final existing = await _cookieManager.getCookies(url: webTarget);
      _preExistingCookies.addAll(existing);
      await _cookieManager.deleteCookies(url: webTarget);

      for (final stored in widget.session.store.cookies()) {
        final seedUrl = stored.domain.isNotEmpty
            ? Uri(scheme: 'https', host: stored.domain, path: stored.path)
            : target;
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
      // Headless / test environment without platform WebView implementation.
    } catch (error) {
      BgmSourceParser.logger.w(
        '[${widget.challenge.packageName}] Failed to pre-seed verification cookies: $error',
      );
    }

    if (mounted) {
      setState(() => _cookiesPrepared = true);
    }
  }

  void _recordVisitedUrl(WebUri? webUri) {
    if (webUri == null) return;
    final scheme = webUri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return;
    _visitedUrls.add(webUri.uriValue);
  }

  Future<void> _restorePreExistingCookies() async {
    try {
      final clearedDomains = <String>{};
      for (final url in _visitedUrls) {
        final key = '${url.scheme}://${url.host}';
        if (clearedDomains.add(key)) {
          await _cookieManager.deleteCookies(url: WebUri.uri(url));
        }
      }
      final fallbackUrl = widget.challenge.verificationURL;
      for (final cookie in _preExistingCookies) {
        final domain = cookie.domain?.trim() ?? '';
        final cleanDomain = domain.startsWith('.')
            ? domain.substring(1)
            : domain;
        final seedUrl = cleanDomain.isNotEmpty
            ? Uri(scheme: 'https', host: cleanDomain, path: cookie.path ?? '/')
            : fallbackUrl;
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
      // Ignore in non-platform environments.
    } catch (error) {
      BgmSourceParser.logger.w(
        '[${widget.challenge.packageName}] Failed to restore pre-existing WebView cookies: $error',
      );
    }
  }

  Future<void> _handleVerifyTapped() async {
    if (_isSavingCookies || _hasFinished || !_cookiesPrepared) return;
    setState(() => _isSavingCookies = true);

    try {
      final deduped = <String, SourceStoredCookie>{};
      for (final url in _visitedUrls) {
        final fetched = await _cookieManager.getCookies(url: WebUri.uri(url));
        for (final cookie in fetched) {
          final resolvedDomain = cookie.domain?.trim().isNotEmpty == true
              ? cookie.domain!.trim()
              : url.host;
          final resolvedPath = cookie.path?.isNotEmpty == true
              ? cookie.path!
              : '/';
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
          final dedupeKey = '${stored.name}|${stored.domain}|${stored.path}';
          deduped[dedupeKey] = stored;
        }
      }

      final cookies = deduped.values.toList(growable: false);
      await widget.session.store.upsertCookies(cookies);
      BgmSourceParser.logger.i(
        '[${widget.challenge.packageName}] Cookie verification completed by user (${cookies.length} cookies saved)',
      );
      await _restorePreExistingCookies();
      if (mounted) {
        _finish(succeeded: true);
      }
    } catch (error) {
      BgmSourceParser.logger.e(
        '[${widget.challenge.packageName}] Failed to save cookies after verification',
        error: error,
      );
      if (mounted) {
        setState(() => _isSavingCookies = false);
        await _presentAlert(title: '保存失败', message: error.toString());
      }
    }
  }

  Future<void> _handleCancelTapped() async {
    if (_hasFinished || _isSavingCookies) return;
    setState(() => _isSavingCookies = true);
    await _restorePreExistingCookies();
    if (mounted) {
      _finish(succeeded: false);
    }
  }

  void _finish({required bool succeeded}) {
    if (_hasFinished) return;
    _hasFinished = true;
    widget.onCompletion?.call(succeeded);
    Navigator.of(context).pop(succeeded);
  }

  Future<void> _presentAlert({
    required String title,
    required String message,
  }) async {
    if (!mounted) return;
    await GlassDialog.show<void>(
      context: context,
      title: title,
      message: message,
      actions: <GlassDialogAction>[
        GlassDialogAction(
          label: '好',
          isPrimary: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  bool _isCancelledError(WebResourceError error) {
    if (error.type == WebResourceErrorType.CANCELLED) return true;
    final desc = error.description.toUpperCase();
    return desc.contains('ERR_ABORTED') || desc.contains('-999');
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemBackground.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final accentColor = CupertinoColors.systemBlue.resolveFrom(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final topInset = mediaPadding.top + _appBarToolbarHeight;
    final canAct = _cookiesPrepared && !_isSavingCookies;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleCancelTapped());
        }
      },
      child: GlassScaffold(
        backgroundColor: backgroundColor,
        appBar: GlassAppBar(
          toolbarHeight: _appBarToolbarHeight,
          title: const Text('安全验证'),
          leading: GlassButton.custom(
            surfaceStyle: GlassSurfaceStyle.glass,
            useOwnLayer: true,
            quality: GlassQuality.premium,
            style: GlassButtonStyle.filled,
            height: 40.0,
            shape: const LiquidRoundedSuperellipse(borderRadius: 20),
            stretch: 0.12,
            enabled: !_isSavingCookies,
            onTap: () => unawaited(_handleCancelTapped()),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                '取消',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                  color: labelColor,
                ),
              ),
            ),
          ),
          actions: <Widget>[
            GlassButton.custom(
              surfaceStyle: GlassSurfaceStyle.glass,
              useOwnLayer: true,
              quality: GlassQuality.premium,
              style: GlassButtonStyle.prominent,
              height: 40.0,
              shape: const LiquidRoundedSuperellipse(borderRadius: 20),
              stretch: 0.12,
              enabled: canAct,
              onTap: () => unawaited(_handleVerifyTapped()),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14),
                child: Text(
                  '完成验证',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
        body: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.only(top: topInset),
            child: Stack(
              children: <Widget>[
                if (!_cookiesPrepared)
                  const Center(child: CupertinoActivityIndicator())
                else
                  InAppWebView(
                    initialUrlRequest: URLRequest(
                      url: WebUri.uri(widget.challenge.verificationURL),
                    ),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      userAgent: widget.challenge.userAgent,
                      mediaPlaybackRequiresUserGesture: true,
                      allowsInlineMediaPlayback: false,
                      useShouldOverrideUrlLoading: false,
                      thirdPartyCookiesEnabled: true,
                    ),
                    onProgressChanged: (_, progress) {
                      if (!mounted) return;
                      setState(() => _progress = progress / 100.0);
                    },
                    onLoadStart: (_, url) => _recordVisitedUrl(url),
                    onLoadStop: (_, url) {
                      _recordVisitedUrl(url);
                      if (mounted) {
                        setState(() => _progress = 1.0);
                      }
                    },
                    onUpdateVisitedHistory: (_, url, _) =>
                        _recordVisitedUrl(url),
                    onReceivedError: (_, request, error) {
                      if (request.isForMainFrame == false) return;
                      if (_isCancelledError(error)) return;
                      BgmSourceParser.logger.e(
                        '[${widget.challenge.packageName}] Cookie verification page failed to load: ${error.description}',
                      );
                      unawaited(
                        _presentAlert(
                          title: '加载验证页面失败',
                          message: error.description,
                        ),
                      );
                    },
                  ),
                if (_cookiesPrepared && _progress < 1.0)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SizedBox(
                      height: 2.5,
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: _progress.clamp(0.05, 1.0),
                        child: ColoredBox(color: accentColor),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
