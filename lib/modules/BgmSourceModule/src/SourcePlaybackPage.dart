// BgmSourceModule
// Fixed native player with a dark ambient layout, inline line menu, and episode list.

import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../BgmCore/BgmCore.dart';
import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';
import 'PlaybackAmbientProcessor.dart';
import 'PlaybackNavigationBarView.dart';
import 'SourceBrowserPage.dart';
import 'SourceModuleError.dart';
import 'SourceNativePlayerView.dart';

/// A single line/group entry passed when requesting a download from playback.
class SourcePlaybackDownloadLine {
  final String title;
  final List<SourceEpisode> episodes;

  const SourcePlaybackDownloadLine({
    required this.title,
    required this.episodes,
  });
}

/// Snapshot of loaded lines, active line, and current episode passed when
/// requesting a download from [SourcePlaybackPage].
class SourcePlaybackDownloadContext {
  final SourceParserSession session;
  final SourceSearchItem item;
  final List<SourcePlaybackDownloadLine> lines;
  final int currentLineIndex;
  final ({int section, int item})? activeEpisode;

  const SourcePlaybackDownloadContext({
    required this.session,
    required this.item,
    required this.lines,
    required this.currentLineIndex,
    required this.activeEpisode,
  });
}

/// Callback invoked when the user taps the download button on playback.
typedef SourcePlaybackDownloadCallback = void Function(
  BuildContext context,
  SourcePlaybackDownloadContext downloadContext,
  VoidCallback pausePlayback,
);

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

typedef _ActiveEpisode = ({_PlaybackOp op, bool pending});

/// Standalone playback page with a fixed 16:9 player and episode selection.
class SourcePlaybackPage extends StatefulWidget {
  static const String selectEpisodeAsset =
      'lib/modules/BgmSourceModule/resources/player_select_episode.png';
  static const String loadFailedAsset =
      'lib/modules/BgmSourceModule/resources/player_load_failed.png';

  final SourceParserSession session;
  final SourceSearchItem item;
  final SourcePlaybackDownloadCallback? onRequestDownload;

  const SourcePlaybackPage({
    super.key,
    required this.session,
    required this.item,
    this.onRequestDownload,
  });

  /// Routes directly to [SourceBrowserPage] when native episode parsing is
  /// disabled or omitted, skipping the empty native player screen.
  static Widget makeDestination({
    required SourceParserSession session,
    required SourceSearchItem item,
    SourcePlaybackDownloadCallback? onRequestDownload,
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
    return SourcePlaybackPage(
      session: session,
      item: item,
      onRequestDownload: onRequestDownload,
    );
  }

  @override
  State<SourcePlaybackPage> createState() => _SourcePlaybackPageState();
}

class _SourcePlaybackPageState extends State<SourcePlaybackPage> {
  static const double _appBarToolbarHeight = 60.0;

  final SourceNativePlayerController _playerController =
      SourceNativePlayerController();
  final _activeEpisode = ValueNotifier<_ActiveEpisode?>(null);

  List<_EpisodeSection> _sections = const <_EpisodeSection>[];
  int _displayedSection = 0;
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
    _activeEpisode.dispose();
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
    // Keep the original operation for retry and browser fallback.
    _activeEpisode.value = null;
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

  Future<void> _run(_PlaybackOp op, {bool allowsVerification = true}) async {
    if (_hasLeft) return;
    final id = ++_operationID;
    _retryOperation = op;

    if (op.kind == _PlaybackOpKind.catalog) {
      _playerController.showStatus('正在加载线路与选集…', loading: true);
    } else {
      final ep = _sections[op.section].episodes[op.item];
      _playerController.stop();
      _activeEpisode.value = (op: op, pending: true);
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
            setState(() {
              _sections = built;
              _displayedSection = 0;
            });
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
            final rewritten = URLRewriteCenter.rewrite(stream.url);
            _activeEpisode.value = (op: op, pending: false);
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
      if (mounted &&
          id == _operationID &&
          _activeEpisode.value?.pending == true) {
        _activeEpisode.value = null;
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

  void _handleDownloadTapped(BuildContext themedContext) {
    final callback = widget.onRequestDownload;
    if (callback == null || _sections.isEmpty) return;
    final active = _activeEpisode.value;
    final currentLine =
        (_displayedSection >= 0 && _displayedSection < _sections.length)
        ? _displayedSection
        : 0;
    final downloadContext = SourcePlaybackDownloadContext(
      session: widget.session,
      item: widget.item,
      lines: [
        for (final section in _sections)
          SourcePlaybackDownloadLine(
            title: section.title,
            episodes: section.episodes,
          ),
      ],
      currentLineIndex: currentLine,
      activeEpisode: active != null
          ? (section: active.op.section, item: active.op.item)
          : null,
    );
    callback(themedContext, downloadContext, _playerController.pause);
  }

  @override
  Widget build(BuildContext context) {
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
      child: PlaybackDarkTheme(
        child: Builder(
          builder: (themedContext) => GlassScaffold(
            backgroundColor: PlaybackAmbientColors.bottomCanvas,
            statusBarStyle: GlassStatusBarStyle.light,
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
              actions: widget.onRequestDownload != null
                  ? <Widget>[
                      GlassIconButton(
                        icon: const Icon(CupertinoIcons.arrow_down_circle),
                        semanticLabel: '缓存下载',
                        onPressed: _sections.isNotEmpty
                            ? () => _handleDownloadTapped(themedContext)
                            : null,
                      ),
                    ]
                  : null,
            ),
            body: Material(
              type: MaterialType.transparency,
              child: Column(
                children: <Widget>[
                  PlaybackNavigationBarBackdrop(
                    controller: _playerController,
                    height: topInset,
                  ),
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
                  Expanded(
                    child: Stack(
                      children: <Widget>[
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: PlaybackAmbientLightView(
                            controller: _playerController,
                          ),
                        ),
                        if (_sections.isNotEmpty)
                          Positioned.fill(
                            child: _EpisodeList(
                              key: ObjectKey(_sections),
                              sections: _sections,
                              displayedSection: _displayedSection,
                              onDisplayedSectionChanged: (index) {
                                setState(() => _displayedSection = index);
                              },
                              activeEpisode: _activeEpisode,
                              onPlay: (op) => unawaited(_run(op)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Browsing a group never changes the catalog indices used by playback or retry.
class _EpisodeList extends StatefulWidget {
  final List<_EpisodeSection> sections;
  final int displayedSection;
  final ValueChanged<int> onDisplayedSectionChanged;
  final ValueListenable<_ActiveEpisode?> activeEpisode;
  final ValueChanged<_PlaybackOp> onPlay;

  const _EpisodeList({
    super.key,
    required this.sections,
    required this.displayedSection,
    required this.onDisplayedSectionChanged,
    required this.activeEpisode,
    required this.onPlay,
  });

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  final _scrollController = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _displaySection(int index) {
    if (!mounted || index == widget.displayedSection) return;
    widget.onDisplayedSectionChanged(index);
    _scrollController.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.displayedSection;
    final episodes = widget.sections[section].episodes;
    final padding = MediaQuery.paddingOf(context);
    return CustomScrollView(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: _EpisodeHeader(
            sections: widget.sections,
            selected: section,
            onSelected: _displaySection,
          ),
        ),
        SliverGlassGroupedSection.builder(
          key: ValueKey(section),
          surfaceStyle: GlassSurfaceStyle.solid,
          color: PlaybackAmbientColors.episodeCard,
          margin: EdgeInsets.fromLTRB(16, 0, 16, padding.bottom + 20),
          itemCount: episodes.length,
          itemBuilder: (context, index) {
            final title = episodes[index].title;
            void play() => widget.onPlay(_PlaybackOp.episode(section, index));

            // Reuse idle rows when another episode changes state.
            return ValueListenableBuilder<_ActiveEpisode?>(
              valueListenable: widget.activeEpisode,
              child: _EpisodeRow(title: title, onTap: play),
              builder: (context, active, idleRow) {
                if (active == null ||
                    active.op.section != section ||
                    active.op.item != index) {
                  return idleRow!;
                }
                return _EpisodeRow(title: title, active: active, onTap: play);
              },
            );
          },
        ),
      ],
    );
  }
}

class _EpisodeHeader extends StatelessWidget {
  final List<_EpisodeSection> sections;
  final int selected;
  final ValueChanged<int> onSelected;

  const _EpisodeHeader({
    required this.sections,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(
              '选择集数',
              style: TextStyle(
                fontSize: 13,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: _LineMenu(
                sections: sections,
                selected: selected,
                onSelected: onSelected,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LineMenu extends StatelessWidget {
  final List<_EpisodeSection> sections;
  final int selected;
  final ValueChanged<int> onSelected;

  const _LineMenu({
    required this.sections,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final hasMultiple = sections.length > 1;
    final accent = CupertinoColors.systemBlue.resolveFrom(context);
    final color = hasMultiple ? accent : CupertinoColors.white;
    final title = sections[selected].title;
    return GlassMenu(
      menuSemanticLabel: '选择线路',
      menuWidth: math.min(MediaQuery.sizeOf(context).width - 32, 320.0),
      autoAdjustToScreen: true,
      menuPadding: const EdgeInsets.all(12),
      items: [
        for (final (index, section) in sections.indexed)
          GlassMenuItem(
            key: ValueKey(index),
            title: section.title,
            maxLines: 2,
            semanticsSelected: index == selected,
            trailing: index == selected
                ? Icon(CupertinoIcons.checkmark, size: 16, color: accent)
                : null,
            onTap: () => onSelected(index),
          ),
      ],
      triggerBuilder: (context, toggleMenu) => Semantics(
        button: true,
        label: '选择线路',
        value: title,
        hint: hasMultiple ? '显示可选线路和分组' : '当前仅有一条可用线路',
        excludeSemantics: true,
        child: CupertinoButton(
          padding: const EdgeInsets.only(left: 4),
          minimumSize: const Size(0, 28),
          pressedOpacity: 0.55,
          onPressed: toggleMenu,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Flexible(
                child: _LineTitle(title: title, color: color),
              ),
              const SizedBox(width: 5),
              Icon(CupertinoIcons.chevron_down, size: 13, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

class _LineTitle extends StatelessWidget {
  final String title;
  final Color color;

  const _LineTitle({required this.title, required this.color});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w400,
      color: color,
    );
    return LayoutBuilder(
      builder: (context, bounds) => Text(
        _abbreviate(context, style, bounds.maxWidth),
        style: style,
        textAlign: TextAlign.end,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  // Keep both the line prefix and the group suffix when a single line is too short.
  String _abbreviate(BuildContext context, TextStyle style, double width) {
    final textStyle = DefaultTextStyle.of(context).style.merge(style);
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
      ellipsis: '…',
    );
    bool fits(String text) {
      painter.text = TextSpan(text: text, style: textStyle);
      painter.layout(maxWidth: width);
      return !painter.didExceedMaxLines;
    }

    try {
      if (fits(title)) return title;
      final chars = title.characters.toList();
      var low = 0;
      var high = chars.length;
      var result = '…';
      while (low + 1 < high) {
        final keep = (low + high) ~/ 2;
        final prefix = chars.take((keep + 1) ~/ 2).join();
        final suffix = chars.skip(chars.length - keep ~/ 2).join();
        final candidate = '$prefix…$suffix';
        if (fits(candidate)) {
          result = candidate;
          low = keep;
        } else {
          high = keep;
        }
      }
      return result;
    } finally {
      painter.dispose();
    }
  }
}

class _EpisodeRow extends StatelessWidget {
  final String title;
  final _ActiveEpisode? active;
  final VoidCallback onTap;

  const _EpisodeRow({required this.title, this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final pending = active?.pending == true;
    final playing = active?.pending == false;
    final accent = CupertinoColors.systemBlue.resolveFrom(context);
    return GlassListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      title: Semantics(
        selected: active != null,
        value: pending ? '正在解析' : (playing ? '当前播放' : null),
        hint: '在上方播放器播放此集',
        child: Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: playing ? FontWeight.w600 : FontWeight.w400,
            color: active != null
                ? accent
                : CupertinoColors.label.resolveFrom(context),
          ),
        ),
      ),
      trailing: pending
          ? CupertinoActivityIndicator(color: accent)
          : Icon(
              playing ? CupertinoIcons.waveform : CupertinoIcons.play_circle,
              size: 20,
              color: playing
                  ? accent
                  : CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
      onTap: onTap,
    );
  }
}
