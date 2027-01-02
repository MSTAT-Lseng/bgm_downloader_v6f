// BgmSourceModule
// Offline video playback page backed by SourceNativePlayerView.

import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmSourceModule.dart';
import 'PlaybackAmbientProcessor.dart';
import 'PlaybackNavigationBarView.dart';
import 'SourceNativePlayerView.dart';

class _OfflineMetadataRow {
  final String title;
  final String value;

  const _OfflineMetadataRow({required this.title, required this.value});
}

/// Plays a locally downloaded video file using the shared native player view.
class SourceOfflinePlayerPage extends StatefulWidget {
  final File file;
  final String seriesTitle;
  final String episodeTitle;
  final String? sourceInfo;
  final int? fileSizeBytes;

  const SourceOfflinePlayerPage({
    super.key,
    required this.file,
    required this.seriesTitle,
    required this.episodeTitle,
    this.sourceInfo,
    this.fileSizeBytes,
  });

  @override
  State<SourceOfflinePlayerPage> createState() =>
      _SourceOfflinePlayerPageState();
}

class _SourceOfflinePlayerPageState extends State<SourceOfflinePlayerPage> {
  static const double _appBarToolbarHeight = 60.0;

  final SourceNativePlayerController _playerController =
      SourceNativePlayerController();
  late List<_OfflineMetadataRow> _metadataRows;
  late String _displayTitle;

  @override
  void initState() {
    super.initState();
    _rebuildMetadata();
    _playerController.onFailure = (message, errorCode) {
      if (!mounted) return;
      final code = (errorCode != null && errorCode.isNotEmpty)
          ? errorCode
          : 'LOCAL_PLAY_ERROR';
      _playerController.stop();
      _playerController.showStatus('离线播放失败 ($code)', canRetry: true);
      BgmSourceModule.logger.e('Offline playback failed [$code]: $message');
    };
    _playerController.onRetry = _startPlayback;
    _startPlayback();
  }

  @override
  void didUpdateWidget(SourceOfflinePlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path ||
        oldWidget.seriesTitle != widget.seriesTitle ||
        oldWidget.episodeTitle != widget.episodeTitle ||
        oldWidget.sourceInfo != widget.sourceInfo ||
        oldWidget.fileSizeBytes != widget.fileSizeBytes) {
      _rebuildMetadata();
      if (oldWidget.file.path != widget.file.path) {
        _startPlayback();
      }
    }
  }

  @override
  void dispose() {
    _playerController.dispose();
    super.dispose();
  }

  void _rebuildMetadata() {
    final trimmedSeries = widget.seriesTitle.trim();
    final trimmedEpisode = widget.episodeTitle.trim();
    final trimmedSource = widget.sourceInfo?.trim() ?? '';
    final sizeBytes = widget.fileSizeBytes;

    final rows = <_OfflineMetadataRow>[];
    if (trimmedSeries.isNotEmpty) {
      rows.add(_OfflineMetadataRow(title: '番剧名称', value: trimmedSeries));
    }
    if (trimmedEpisode.isNotEmpty) {
      rows.add(_OfflineMetadataRow(title: '集数', value: trimmedEpisode));
    }
    if (trimmedSource.isNotEmpty) {
      rows.add(_OfflineMetadataRow(title: '来源与线路', value: trimmedSource));
    }
    if (sizeBytes != null && sizeBytes > 0) {
      rows.add(
        _OfflineMetadataRow(title: '文件大小', value: _formatFileBytes(sizeBytes)),
      );
    }
    _metadataRows = rows;

    if (trimmedSeries.isNotEmpty && trimmedEpisode.isNotEmpty) {
      _displayTitle = '$trimmedSeries · $trimmedEpisode';
    } else {
      _displayTitle = trimmedEpisode.isEmpty ? trimmedSeries : trimmedEpisode;
    }
  }

  void _startPlayback() {
    if (!widget.file.existsSync()) {
      _playerController.showStatus('本地视频文件不存在');
      return;
    }
    _playerController.showStatus(null);
    final playerTitle = _displayTitle.isEmpty
        ? widget.episodeTitle
        : _displayTitle;
    unawaited(
      _playerController.play(
        url: Uri.file(widget.file.path),
        headers: const <String, String>{},
        cookies: const [],
        title: playerTitle,
      ),
    );
  }

  static String _formatFileBytes(int bytes) {
    final safe = bytes < 0 ? 0 : bytes;
    if (safe < 1000) return '$safe B';
    if (safe < 1000 * 1000) return '${(safe / 1000).round()} KB';
    if (safe < 1000 * 1000 * 1000) {
      return '${(safe / (1000 * 1000)).toStringAsFixed(1)} MB';
    }
    return '${(safe / (1000 * 1000 * 1000)).toStringAsFixed(2)} GB';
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
          _playerController.stop();
        }
      },
      child: PlaybackDarkTheme(
        child: Builder(
          builder: (themedContext) {
            final labelColor = CupertinoColors.label.resolveFrom(themedContext);
            final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(
              themedContext,
            );
            return GlassScaffold(
              backgroundColor: PlaybackAmbientColors.bottomCanvas,
              statusBarStyle: GlassStatusBarStyle.light,
              topEdgeFade: false,
              appBar: GlassAppBar(
                toolbarHeight: _appBarToolbarHeight,
                surfaceStyle: GlassAppBarSurfaceStyle.transparent,
                leading: GlassIconButton(
                  icon: const Icon(CupertinoIcons.back),
                  semanticLabel: '返回',
                  onPressed: () {
                    _playerController.stop();
                    Navigator.of(context).maybePop();
                  },
                ),
                title: Text(
                  _displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              body: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: <Widget>[
                    PlaybackNavigationBarBackdrop(
                      controller: _playerController,
                      height: topInset,
                    ),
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
                          if (_metadataRows.isNotEmpty)
                            Positioned.fill(
                              child: ListView(
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                padding: EdgeInsets.fromLTRB(
                                  16,
                                  16,
                                  16,
                                  media.padding.bottom + 24,
                                ),
                                children: <Widget>[
                                  GlassGroupedSection(
                                    surfaceStyle: GlassSurfaceStyle.solid,
                                    color: PlaybackAmbientColors.metadataCard,
                                    margin: EdgeInsets.zero,
                                    header: const Text('视频信息'),
                                    children: <Widget>[
                                      for (final row in _metadataRows)
                                        GlassListTile(
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                horizontal: 16,
                                                vertical: 12,
                                              ),
                                          title: Text(
                                            row.title,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              color: secondaryLabel,
                                            ),
                                          ),
                                          subtitle: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                            ),
                                            child: Text(
                                              row.value,
                                              style: TextStyle(
                                                fontSize: 16,
                                                color: labelColor,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
