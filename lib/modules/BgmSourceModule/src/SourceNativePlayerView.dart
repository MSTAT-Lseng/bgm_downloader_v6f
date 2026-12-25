// BgmSourceModule
// Native video player surface built on `video_player` + `chewie`.

import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:video_player/video_player.dart';

import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';

/// Orientation constants exposed for fullscreen playback coordination.
abstract final class SourceNativePlayerOrientation {
  static const List<DeviceOrientation> portraitOrientations =
      <DeviceOrientation>[DeviceOrientation.portraitUp];

  static const List<DeviceOrientation> fullScreenOrientations =
      <DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ];
}

/// Controller owning the active `VideoPlayerController` and `ChewieController`
/// lifecycle, playback rate persistence, header sanitization, and status overlay.
class SourceNativePlayerController extends ChangeNotifier {
  static const List<double> supportedPlaybackSpeeds = <double>[
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    2.0,
  ];

  static final RegExp _httpTokenPattern = RegExp(
    r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$",
  );
  static final RegExp _controlCharPattern = RegExp(r'[\x00-\x1F\x7F]');

  void Function(String message, String? errorCode)? onFailure;
  VoidCallback? onRetry;
  VoidCallback? onOpenInBrowser;

  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  int _playbackGeneration = 0;
  double _selectedPlaybackRate = 1.0;
  bool _isDisposed = false;

  String? _statusMessage;
  String? _statusAssetPath;
  bool _statusLoading = false;
  bool _statusCanRetry = false;
  bool _statusCanOpenInBrowser = false;

  ChewieController? get chewieController => _chewieController;
  double get selectedPlaybackRate => _selectedPlaybackRate;

  String? get statusMessage => _statusMessage;
  String? get statusAssetPath => _statusAssetPath;
  bool get statusLoading => _statusLoading;
  bool get statusCanRetry => _statusCanRetry;
  bool get statusCanOpenInBrowser => _statusCanOpenInBrowser;
  bool get hasStatusOverlay =>
      _statusMessage != null ||
      _statusAssetPath != null ||
      _statusLoading ||
      _statusCanRetry ||
      _statusCanOpenInBrowser;

  /// Validates HTTP headers, rejects control characters or duplicate
  /// case-insensitive names, and assembles per-source cookies into `Cookie`
  /// when no explicit `Cookie` header is supplied.
  static Map<String, String> sanitizeHeaders(
    Map<String, String> headers, {
    required Uri url,
    List<SourceStoredCookie> cookies = const <SourceStoredCookie>[],
  }) {
    final sanitized = <String, String>{};
    final seenLower = <String>{};

    for (final entry in headers.entries) {
      final name = entry.key.trim();
      final value = entry.value;
      if (name.isEmpty || !_httpTokenPattern.hasMatch(name)) continue;
      if (_controlCharPattern.hasMatch(value)) continue;
      final lower = name.toLowerCase();
      if (!seenLower.add(lower)) continue;
      sanitized[name] = value;
    }

    if (!seenLower.contains('cookie') && cookies.isNotEmpty) {
      final cookieParts = <String>[];
      final now = DateTime.now();
      for (final cookie in cookies) {
        if (!cookie.matches(url: url, now: now)) continue;
        if (!_httpTokenPattern.hasMatch(cookie.name) ||
            _controlCharPattern.hasMatch(cookie.value)) {
          continue;
        }
        cookieParts.add('${cookie.name}=${cookie.value}');
      }
      if (cookieParts.isNotEmpty) {
        sanitized['Cookie'] = cookieParts.join('; ');
      }
    }

    return sanitized;
  }

  /// Starts playing [url] with sanitized [headers] and per-source [cookies].
  Future<void> play({
    required Uri url,
    required Map<String, String> headers,
    List<SourceStoredCookie> cookies = const <SourceStoredCookie>[],
    required String title,
  }) async {
    if (_isDisposed) return;
    final generation = ++_playbackGeneration;
    _disposeActiveControllers();
    showStatus('正在加载：$title…', loading: true);

    final sanitized = sanitizeHeaders(headers, url: url, cookies: cookies);
    final videoController = VideoPlayerController.networkUrl(
      url,
      httpHeaders: sanitized,
    );
    _videoController = videoController;

    void handleVideoEvent() {
      if (_isDisposed ||
          generation != _playbackGeneration ||
          !identical(_videoController, videoController)) {
        return;
      }
      final value = videoController.value;
      if (value.isInitialized) {
        final rate = value.playbackSpeed;
        if (rate > 0 && rate.isFinite && rate != _selectedPlaybackRate) {
          _selectedPlaybackRate = rate;
        }
      }
      if (value.hasError) {
        final err = value.errorDescription ?? '播放失败';
        onFailure?.call(err, 'PLAYER_ERROR');
      }
    }

    videoController.addListener(handleVideoEvent);

    try {
      await videoController.initialize();
      if (_isDisposed ||
          generation != _playbackGeneration ||
          !identical(_videoController, videoController)) {
        videoController.removeListener(handleVideoEvent);
        unawaited(videoController.dispose());
        return;
      }

      final duration = videoController.value.duration;
      final canSeek =
          duration > Duration.zero && duration.inMilliseconds.isFinite;
      if (_selectedPlaybackRate != 1.0) {
        await videoController.setPlaybackSpeed(_selectedPlaybackRate);
      }

      final chewieController = ChewieController(
        videoPlayerController: videoController,
        autoPlay: true,
        looping: false,
        allowMuting: true,
        allowFullScreen: true,
        allowPlaybackSpeedChanging: true,
        playbackSpeeds: supportedPlaybackSpeeds,
        showControlsOnInitialize: true,
        draggableProgressBar: canSeek,
        deviceOrientationsOnEnterFullScreen:
            SourceNativePlayerOrientation.fullScreenOrientations,
        deviceOrientationsAfterFullScreen:
            SourceNativePlayerOrientation.portraitOrientations,
      );
      _chewieController = chewieController;
      showStatus(null);
      BgmSourceModule.logger.i('Started native playback: $url');
    } catch (error) {
      if (_isDisposed || generation != _playbackGeneration) return;
      videoController.removeListener(handleVideoEvent);
      _disposeActiveControllers();
      onFailure?.call(error.toString(), 'INIT_ERROR');
    }
  }

  /// Pauses playback if active.
  void pause() {
    final controller = _videoController;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.pause());
    }
  }

  /// Stops playback and disposes the active player controllers.
  void stop() {
    _playbackGeneration += 1;
    _disposeActiveControllers();
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  /// Updates the status overlay displayed on top of the player surface.
  void showStatus(
    String? message, {
    String? assetPath,
    bool loading = false,
    bool canRetry = false,
    bool canOpenInBrowser = false,
  }) {
    if (_isDisposed) return;
    _statusMessage = message;
    _statusAssetPath = assetPath;
    _statusLoading = loading;
    _statusCanRetry = canRetry;
    _statusCanOpenInBrowser = canOpenInBrowser;
    notifyListeners();
  }

  void _disposeActiveControllers() {
    final chewie = _chewieController;
    _chewieController = null;
    chewie?.dispose();

    final video = _videoController;
    _videoController = null;
    if (video != null) {
      unawaited(video.dispose());
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _playbackGeneration += 1;
    _disposeActiveControllers();
    super.dispose();
  }
}

/// Embedded native player view backed by [SourceNativePlayerController].
class SourceNativePlayerView extends StatelessWidget {
  final SourceNativePlayerController controller;

  const SourceNativePlayerView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: CupertinoColors.black,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final chewie = controller.chewieController;
          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (chewie != null) Chewie(controller: chewie),
              if (controller.hasStatusOverlay)
                ColoredBox(
                  color: const Color.fromRGBO(0, 0, 0, 0.65),
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (controller.statusAssetPath != null) ...<Widget>[
                            Image.asset(
                              controller.statusAssetPath!,
                              width: 124,
                              height: 124,
                              fit: BoxFit.contain,
                            ),
                            const SizedBox(height: 6),
                          ],
                          if (controller.statusLoading) ...<Widget>[
                            const CupertinoActivityIndicator(
                              color: CupertinoColors.white,
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (controller.statusMessage != null)
                            Text(
                              controller.statusMessage!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 14.5,
                                color: CupertinoColors.white,
                              ),
                            ),
                          if (controller.statusCanRetry ||
                              controller.statusCanOpenInBrowser) ...<Widget>[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 10,
                              alignment: WrapAlignment.center,
                              children: <Widget>[
                                if (controller.statusCanRetry)
                                  CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    onPressed: controller.onRetry,
                                    child: const Text(
                                      '重试',
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        color: CupertinoColors.white,
                                      ),
                                    ),
                                  ),
                                if (controller.statusCanOpenInBrowser)
                                  CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    onPressed: controller.onOpenInBrowser,
                                    child: const Text(
                                      '使用浏览器',
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        color: CupertinoColors.white,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
