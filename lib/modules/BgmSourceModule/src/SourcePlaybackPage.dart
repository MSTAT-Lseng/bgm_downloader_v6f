// BgmSourceModule
// Standalone playback screen with a fixed native player and wrapping episode grid.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../BgmCore/BgmCore.dart';
import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';
import 'SourceBrowserPage.dart';
import 'SourceModuleError.dart';
import 'SourceNativePlayerView.dart';

class _EpisodeSection {
  final String title;
  final List<SourceEpisode> episodes;

  const _EpisodeSection({required this.title, required this.episodes});
}

enum _PlaybackOpKind { catalog, episode }

class _PlaybackOp {
  final _PlaybackOpKind kind;
  final int section;
  final int item;

  const _PlaybackOp.catalog()
    : kind = _PlaybackOpKind.catalog,
      section = -1,
      item = -1;
  const _PlaybackOp.episode(this.section, this.item)
    : kind = _PlaybackOpKind.episode;
}

/// Standalone playback page combining a fixed 16:9 native player above line
/// headers and a left-aligned wrapping collection of single-line episodes.
class SourcePlaybackPage extends StatefulWidget {
  static const String selectEpisodeAsset =
      'lib/modules/BgmSourceModule/resources/player_select_episode.png';
  static const String loadFailedAsset =
      'lib/modules/BgmSourceModule/resources/player_load_failed.png';

  final SourceParserSession session;
  final SourceSearchItem item;

  const SourcePlaybackPage({
    super.key,
    required this.session,
    required this.item,
  });

  /// Routes directly to [SourceBrowserPage] when native episode parsing is
  /// disabled or omitted, skipping the empty native player screen.
  static Widget makeDestination({
    required SourceParserSession session,
    required SourceSearchItem item,
  }) {
    if (!session.supportsNativeEpisodes) {
      final action = session.makeEpisodesWebViewAction(item.detailURL);
      return SourceBrowserPage(
        action: action,
        session: session,
        stage: SourceWebViewFallbackStage.episodes,
        title: item.title,
      );
    }
    return SourcePlaybackPage(session: session, item: item);
  }

  @override
  State<SourcePlaybackPage> createState() => _SourcePlaybackPageState();
}

class _SourcePlaybackPageState extends State<SourcePlaybackPage> {
  static const double _appBarToolbarHeight = 60.0;

  final SourceNativePlayerController _playerController =
      SourceNativePlayerController();
  final ScrollController _scrollController = ScrollController();

  List<_EpisodeSection> _sections = const <_EpisodeSection>[];
  (int, int)? _selectedEpisode;
  (int, int)? _pendingEpisode;
  _PlaybackOp _retryOperation = const _PlaybackOp.catalog();
  int _operationID = 0;
  bool _hasLeft = false;

  @override
  void initState() {
    super.initState();
    _playerController.onRetry = () => unawaited(_run(_retryOperation));
    _playerController.onOpenInBrowser = _openFailedEpisodeInBrowser;
    _playerController.onFailure = (message, errorCode) {
      if (_hasLeft || !mounted) return;
      _playerController.stop();
      final selected = _selectedEpisode;
      if (selected != null) {
        _retryOperation = _PlaybackOp.episode(selected.$1, selected.$2);
      }
      setState(() => _selectedEpisode = null);
      final code = (errorCode != null && errorCode.isNotEmpty)
          ? errorCode
          : 'UNKNOWN';
      _showFailure(code);
      BgmSourceModule.logger.e('Native playback failed [$code]: $message');
    };
    unawaited(_run(const _PlaybackOp.catalog()));
  }

  @override
  void dispose() {
    _hasLeft = true;
    _operationID += 1;
    _playerController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  SourceEpisode? _failedEpisode() {
    if (_retryOperation.kind != _PlaybackOpKind.episode) return null;
    final s = _retryOperation.section;
    final i = _retryOperation.item;
    if (s < 0 || s >= _sections.length) return null;
    final eps = _sections[s].episodes;
    if (i < 0 || i >= eps.length) return null;
    return eps[i];
  }

  void _openFailedEpisodeInBrowser() {
    if (_hasLeft) return;
    final episode = _failedEpisode();
    if (episode == null) return;
    _operationID += 1;
    _playerController.stop();
    final action = widget.session.makeVideoWebViewAction(episode.playPageURL);
    _showBrowser(
      action,
      title: episode.title,
      stage: SourceWebViewFallbackStage.video,
      statusMessage: null,
    );
  }

  void _showFailure(String code) {
    final failed = _failedEpisode();
    final canOpen =
        failed != null &&
        (failed.playPageURL.scheme.toLowerCase() == 'http' ||
            failed.playPageURL.scheme.toLowerCase() == 'https');
    _playerController.showStatus(
      '加载失败了 ($code)',
      assetPath: SourcePlaybackPage.loadFailedAsset,
      canRetry: true,
      canOpenInBrowser: canOpen,
    );
  }

  void _playLine(int sectionIndex) {
    if (sectionIndex < 0 || sectionIndex >= _sections.length) return;
    final episodes = _sections[sectionIndex].episodes;
    if (episodes.isEmpty) return;

    final current = _selectedEpisode ?? _pendingEpisode;
    final currentTitle = current != null
        ? _sections[current.$1].episodes[current.$2].title
        : null;
    final matchedIdx = currentTitle == null
        ? -1
        : episodes.indexWhere((e) => e.title == currentTitle);
    unawaited(
      _run(_PlaybackOp.episode(sectionIndex, matchedIdx >= 0 ? matchedIdx : 0)),
    );
  }

  Future<void> _run(_PlaybackOp op, {bool allowsVerification = true}) async {
    if (_hasLeft) return;
    final id = ++_operationID;
    _retryOperation = op;

    if (op.kind == _PlaybackOpKind.catalog) {
      _playerController.showStatus('正在加载线路与选集…', loading: true);
    } else {
      final ep = _sections[op.section].episodes[op.item];
      _playerController.stop();
      setState(() {
        _selectedEpisode = null;
        _pendingEpisode = (op.section, op.item);
      });
      _playerController.showStatus('正在解析：${ep.title}…', loading: true);
    }

    try {
      if (op.kind == _PlaybackOpKind.catalog) {
        final outcome = await widget.session.fetchEpisodes(
          widget.item.detailURL,
        );
        if (!mounted || id != _operationID || _hasLeft) return;
        switch (outcome) {
          case SourceEpisodesCatalog(:final catalog):
            final built = <_EpisodeSection>[];
            for (var lineIdx = 0; lineIdx < catalog.lines.length; lineIdx++) {
              final line = catalog.lines[lineIdx];
              for (final group in line.groups) {
                if (group.episodes.isEmpty) continue;
                final lineName = (line.name != null && line.name!.isNotEmpty)
                    ? line.name!
                    : '线路 ${lineIdx + 1}';
                final headingParts = <String>[
                  lineName,
                  if (group.name != null && group.name!.isNotEmpty) group.name!,
                ];
                built.add(
                  _EpisodeSection(
                    title: headingParts.join(' · '),
                    episodes: group.episodes,
                  ),
                );
              }
            }
            setState(() => _sections = built);
            if (built.isEmpty) {
              _playerController.showStatus('该搜索源未返回剧集，请返回选择其他结果或搜索源。');
            } else {
              _playerController.showStatus(
                '播放器将在用户选集后进行加载',
                assetPath: SourcePlaybackPage.selectEpisodeAsset,
              );
            }

          case SourceEpisodesOpenInBrowser(:final action):
            _showBrowser(
              action,
              title: widget.item.title,
              stage: SourceWebViewFallbackStage.episodes,
            );

          case SourceEpisodesRequiresCookieVerification(:final challenge):
            await _verify(challenge, retrying: op, allowed: allowsVerification);
        }
      } else {
        final episode = _sections[op.section].episodes[op.item];
        final outcome = await widget.session.resolveVideo(episode.playPageURL);
        if (!mounted || id != _operationID || _hasLeft) return;
        switch (outcome) {
          case SourceVideoStreamOutcome(:final stream):
            final scheme = stream.url.scheme.toLowerCase();
            if (scheme != 'http' && scheme != 'https') {
              BgmSourceModule.logger.w(
                'Unsupported video URL scheme: ${stream.url}',
              );
              _showFailure('UNSUPPORTED_URL');
              return;
            }
            final headers = Map<String, String>.from(stream.headers);
            if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
              headers['User-Agent'] =
                  widget.session.package.manifest.features.video?.userAgent ??
                  widget.session.package.manifest.userAgent ??
                  BgmSourceParser.defaultUserAgent;
            }
            final hasCookieHeader = headers.keys.any(
              (k) => k.toLowerCase() == 'cookie',
            );
            final cookies = hasCookieHeader
                ? const <SourceStoredCookie>[]
                : widget.session.store.cookies(url: stream.url);
            setState(() {
              _selectedEpisode = (op.section, op.item);
              _pendingEpisode = null;
            });
            final rewritten = URLRewriteCenter.rewrite(stream.url);
            await _playerController.play(
              url: rewritten,
              headers: headers,
              cookies: cookies,
              title: '${widget.item.title} · ${episode.title}',
            );

          case SourceVideoOpenInBrowser(:final action):
            _showBrowser(
              action,
              title: episode.title,
              stage: SourceWebViewFallbackStage.video,
            );

          case SourceVideoRequiresCookieVerification(:final challenge):
            await _verify(challenge, retrying: op, allowed: allowsVerification);
        }
      }
    } catch (error) {
      if (!mounted || id != _operationID || _hasLeft) return;
      BgmSourceModule.logger.e(
        'Playback source operation failed',
        error: error,
      );
      _showFailure(_failureCode(error));
    } finally {
      if (mounted && id == _operationID && _pendingEpisode != null) {
        setState(() => _pendingEpisode = null);
      }
    }
  }

  void _showBrowser(
    SourceBrowserNavigationAction action, {
    required String title,
    required SourceWebViewFallbackStage stage,
    String? statusMessage = '此搜索源需要网页观看，可返回后选择其他线路。',
  }) {
    final scheme = action.url.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      _playerController.showStatus('该搜索源返回了不支持的网页链接。', canRetry: true);
      return;
    }
    if (statusMessage != null) {
      _playerController.showStatus(statusMessage, canRetry: true);
    }
    unawaited(
      Navigator.of(context).push(
        GlassPageRoute<void>(
          builder: (_) => SourceBrowserPage(
            action: action,
            session: widget.session,
            stage: stage,
            title: title,
          ),
        ),
      ),
    );
  }

  Future<void> _verify(
    SourceCookieChallenge challenge, {
    required _PlaybackOp retrying,
    required bool allowed,
  }) async {
    _playerController.showStatus(
      allowed ? '需要完成安全验证后才能继续。' : '搜索源仍要求安全验证，请点击重试继续验证。',
      canRetry: true,
    );
    if (!allowed) return;
    final verificationID = _operationID;
    final succeeded = await showSourceCookieVerificationPage(
      context,
      session: widget.session,
      challenge: challenge,
    );
    if (!mounted || !succeeded || _hasLeft || _operationID != verificationID) {
      return;
    }
    await _run(retrying, allowsVerification: false);
  }

  static String _failureCode(Object error) {
    if (error is SourceParserError) {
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
        SourceParserErrorKind.headlessWebViewExecutionFailed =>
          'HEADLESS_ERROR',
        SourceParserErrorKind.headlessWebViewTimedOut => 'HEADLESS_TIMEOUT',
        _ => 'PARSER_ERROR',
      };
    }
    if (error is SourceModuleError) {
      if (error.underlyingParserError != null) {
        return _failureCode(error.underlyingParserError!);
      }
      return switch (error.kind) {
        SourceModuleErrorKind.networkFailure => 'NETWORK_ERROR',
        SourceModuleErrorKind.invalidURL => 'INVALID_URL',
        _ => 'SOURCE_ERROR',
      };
    }
    return 'ERROR';
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = CupertinoColors.systemGroupedBackground.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final accentColor = CupertinoColors.systemBlue.resolveFrom(context);
    final cellBg = CupertinoColors.secondarySystemGroupedBackground.resolveFrom(
      context,
    );
    final selectedBg = CupertinoColors.tertiarySystemGroupedBackground
        .resolveFrom(context);
    final separatorColor = CupertinoColors.separator.resolveFrom(context);
    final media = MediaQuery.of(context);
    final topInset = media.padding.top + _appBarToolbarHeight;
    final availableSafeHeight =
        media.size.height - topInset - media.padding.bottom;
    final maxPlayerHeight = (availableSafeHeight * 0.45).clamp(160.0, 420.0);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _hasLeft = true;
          _operationID += 1;
          _playerController.stop();
        }
      },
      child: GlassScaffold(
        backgroundColor: bgColor,
        // Only the list below the fixed player scrolls.
        topEdgeFade: false,
        appBar: GlassAppBar(
          toolbarHeight: _appBarToolbarHeight,
          surfaceStyle: GlassAppBarSurfaceStyle.transparent,
          leading: GlassIconButton(
            icon: const Icon(CupertinoIcons.back),
            semanticLabel: '返回',
            onPressed: () {
              _hasLeft = true;
              _operationID += 1;
              _playerController.stop();
              Navigator.of(context).maybePop();
            },
          ),
          title: Text(
            widget.item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.only(top: topInset),
            child: Column(
              children: <Widget>[
                // Fixed 16:9 player surface capped at 45% of safe area height.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxPlayerHeight),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: SourceNativePlayerView(
                      controller: _playerController,
                    ),
                  ),
                ),

                // Scrollable line headers + wrapping episode chips.
                Expanded(
                  child: ListView.builder(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      14,
                      6,
                      14,
                      media.padding.bottom + 20,
                    ),
                    itemCount: _sections.length,
                    itemBuilder: (context, sectionIndex) {
                      final section = _sections[sectionIndex];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _playLine(sectionIndex),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Row(
                                children: <Widget>[
                                  Icon(
                                    CupertinoIcons.play_circle,
                                    size: 20,
                                    color: accentColor,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      section.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w600,
                                        color: labelColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Wrap(
                            alignment: WrapAlignment.start,
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (
                                var epIdx = 0;
                                epIdx < section.episodes.length;
                                epIdx++
                              )
                                _EpisodeChip(
                                  title: section.episodes[epIdx].title,
                                  isSelected:
                                      _selectedEpisode ==
                                          (sectionIndex, epIdx) ||
                                      _pendingEpisode == (sectionIndex, epIdx),
                                  isPending:
                                      _pendingEpisode == (sectionIndex, epIdx),
                                  backgroundColor:
                                      (_selectedEpisode ==
                                              (sectionIndex, epIdx) ||
                                          _pendingEpisode ==
                                              (sectionIndex, epIdx))
                                      ? selectedBg
                                      : cellBg,
                                  borderColor:
                                      (_selectedEpisode ==
                                              (sectionIndex, epIdx) ||
                                          _pendingEpisode ==
                                              (sectionIndex, epIdx))
                                      ? accentColor
                                      : separatorColor,
                                  textColor: labelColor,
                                  onTap: () => unawaited(
                                    _run(
                                      _PlaybackOp.episode(sectionIndex, epIdx),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                        ],
                      );
                    },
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

class _EpisodeChip extends StatelessWidget {
  final String title;
  final bool isSelected;
  final bool isPending;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final VoidCallback onTap;

  const _EpisodeChip({
    required this.title,
    required this.isSelected,
    required this.isPending,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: title,
      value: isPending ? '正在解析' : (isSelected ? '当前播放' : null),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 56, minHeight: 44),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Center(
                widthFactor: 1.0,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14.5, color: textColor),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
