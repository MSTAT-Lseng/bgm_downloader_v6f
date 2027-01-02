// BgmSourceModule
// Native video player surface built on `video_player` + `chewie`, with a
// custom FSPlayer-inspired playback bar, title bar, fullscreen layout,
// configurable long-press speed and double-tap seek.

import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:chewie/chewie.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart'
    show DeviceOrientation, SystemChrome, SystemUiMode, SystemUiOverlay;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassMenu, GlassMenuController, GlassMenuItem;
import 'package:material_ui/material_ui.dart' show Scaffold;
import 'package:video_player/video_player.dart';

import '../../BgmCore/BgmCore.dart';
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

typedef _RetiredPlayerPair = ({
  ChewieController chewie,
  VideoPlayerController? video,
});

/// Controller owning the active `VideoPlayerController` and `ChewieController`
/// lifecycle, playback rate persistence, header sanitization, gesture actions,
/// and status overlay.
class SourceNativePlayerController extends ChangeNotifier {
  static const List<double> supportedPlaybackSpeeds = <double>[
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    2.0,
  ];

  final PlaybackPreferences _playbackPreferences;

  SourceNativePlayerController({PlaybackPreferences? playbackPreferences})
    : _playbackPreferences = playbackPreferences ?? PlaybackPreferences.shared {
    _playbackPreferences.addListener(_onPlaybackPreferencesChanged);
  }

  static final RegExp _httpTokenPattern = RegExp(
    r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$",
  );
  static final RegExp _controlCharPattern = RegExp(r'[\x00-\x1F\x7F]');

  void Function(String message, String? errorCode)? onFailure;
  VoidCallback? onRetry;
  VoidCallback? onOpenInBrowser;

  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  VoidCallback? _videoListener;
  int _playbackGeneration = 0;
  String _currentTitle = '';
  double _selectedPlaybackRate = 1.0;
  bool _temporaryDoubleSpeed = false;
  bool _wantsPlayback = false;
  bool _isInitializing = false;
  bool _wasCompleted = false;
  bool _hasReportedFailure = false;
  bool _isFullScreenRouteActive = false;
  Duration? _inFlightSeekTarget;
  int _seekSequence = 0;
  bool _isDisposed = false;

  final List<_RetiredPlayerPair> _retiredControllers = <_RetiredPlayerPair>[];
  Timer? _retiredDisposeTimer;

  String? _statusMessage;
  String? _statusAssetPath;
  bool _statusLoading = false;
  bool _statusCanRetry = false;
  bool _statusCanOpenInBrowser = false;

  VideoPlayerController? get videoController => _videoController;
  ChewieController? get chewieController => _chewieController;
  String get currentTitle => _currentTitle;
  double get selectedPlaybackRate => _selectedPlaybackRate;
  double get longPressPlaybackRate =>
      _playbackPreferences.longPressPlaybackRate.rate;
  Duration get doubleTapSeekInterval =>
      Duration(seconds: _playbackPreferences.doubleTapSeekDuration.seconds);
  bool get isTemporaryDoubleSpeed => _temporaryDoubleSpeed;
  double get effectivePlaybackRate =>
      _temporaryDoubleSpeed ? longPressPlaybackRate : _selectedPlaybackRate;
  bool get wantsPlayback => _wantsPlayback;
  bool get isInitializing => _isInitializing;
  bool get isFullScreenRouteActive => _isFullScreenRouteActive;
  bool get hasActivePlayback => _videoController != null || _isInitializing;
  bool get isSeekable {
    final controller = _videoController;
    return controller != null &&
        controller.value.isInitialized &&
        controller.value.duration > Duration.zero;
  }

  bool get canEnterFullScreen => _chewieController != null;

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

  /// Clamps a seek target into `[0, duration - 100ms]`, matching the iOS
  /// bridge behavior so seeking to the end does not stall on the last frame.
  static Duration clampSeekTarget(Duration target, Duration duration) {
    final maxMs = math.max(0, duration.inMilliseconds - 100);
    final clampedMs = target.inMilliseconds.clamp(0, maxMs);
    return Duration(milliseconds: clampedMs);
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
    _inFlightSeekTarget = null;
    _seekSequence += 1;
    _wasCompleted = false;
    _hasReportedFailure = false;
    endTemporaryDoubleSpeed(notify: false);
    _disposeActiveControllers();

    _currentTitle = title;
    _wantsPlayback = true;
    _isInitializing = true;
    _clearStatusFields();
    notifyListeners();

    final VideoPlayerController videoController;
    if (url.isScheme('file')) {
      videoController = VideoPlayerController.file(File.fromUri(url));
    } else {
      final sanitized = sanitizeHeaders(headers, url: url, cookies: cookies);
      videoController = VideoPlayerController.networkUrl(
        url,
        httpHeaders: sanitized,
      );
    }
    _videoController = videoController;

    void handleVideoEvent() {
      if (_isDisposed ||
          generation != _playbackGeneration ||
          !identical(_videoController, videoController)) {
        return;
      }
      final value = videoController.value;
      if (value.isCompleted && !_wasCompleted) {
        _wasCompleted = true;
        _wantsPlayback = false;
        endTemporaryDoubleSpeed(notify: false);
        notifyListeners();
      } else if (!value.isCompleted && _wasCompleted) {
        _wasCompleted = false;
      }
      if (value.hasError && !_hasReportedFailure) {
        _hasReportedFailure = true;
        _wantsPlayback = false;
        _isInitializing = false;
        endTemporaryDoubleSpeed(notify: false);
        final err = value.errorDescription ?? '播放失败';
        onFailure?.call(err, 'PLAYER_ERROR');
      }
    }

    _videoListener = handleVideoEvent;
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

      _isInitializing = false;
      final duration = videoController.value.duration;
      final canSeek = duration > Duration.zero;
      final initialRate = effectivePlaybackRate;
      if (initialRate != 1.0) {
        await videoController.setPlaybackSpeed(initialRate);
      }

      if (_isDisposed ||
          generation != _playbackGeneration ||
          !identical(_videoController, videoController)) {
        videoController.removeListener(handleVideoEvent);
        unawaited(videoController.dispose());
        return;
      }

      final chewieController = ChewieController(
        videoPlayerController: videoController,
        autoPlay: false,
        autoInitialize: false,
        looping: false,
        showControls: false,
        allowedScreenSleep: false,
        swipeToExitFullscreen: false,
        allowMuting: false,
        allowFullScreen: true,
        allowPlaybackSpeedChanging: true,
        playbackSpeeds: supportedPlaybackSpeeds,
        draggableProgressBar: canSeek,
        useRootNavigator: true,
        deviceOrientationsOnEnterFullScreen:
            SourceNativePlayerOrientation.fullScreenOrientations,
        deviceOrientationsAfterFullScreen:
            SourceNativePlayerOrientation.portraitOrientations,
        systemOverlaysAfterFullScreen: SystemUiOverlay.values,
        routePageBuilder: _buildFullScreenRoutePage,
      );
      _chewieController = chewieController;

      if (_wantsPlayback) {
        await videoController.play();
      }
      if (!_isDisposed && generation == _playbackGeneration) {
        notifyListeners();
      }
      BgmSourceModule.logger.i('Started native playback: $url');
    } catch (error) {
      if (_isDisposed || generation != _playbackGeneration) return;
      _isInitializing = false;
      _wantsPlayback = false;
      _disposeActiveControllers();
      onFailure?.call(error.toString(), 'INIT_ERROR');
    }
  }

  /// Pauses playback if active and clears any temporary long-press speed-up.
  void pause() {
    _wantsPlayback = false;
    endTemporaryDoubleSpeed(notify: false);
    final controller = _videoController;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.pause());
    }
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  /// Toggles play/pause, or replays from the start when completed.
  void togglePlayback() {
    final controller = _videoController;
    if (controller == null) return;
    if (!controller.value.isInitialized) {
      _wantsPlayback = !_wantsPlayback;
      if (!_isDisposed) notifyListeners();
      return;
    }
    if (controller.value.isCompleted) {
      _wantsPlayback = true;
      _wasCompleted = false;
      final rate = effectivePlaybackRate;
      unawaited(() async {
        try {
          await controller.seekTo(Duration.zero);
          await controller.setPlaybackSpeed(rate);
          if (_wantsPlayback &&
              !_isDisposed &&
              identical(_videoController, controller)) {
            await controller.play();
          }
        } catch (_) {}
      }());
      if (!_isDisposed) notifyListeners();
      return;
    }
    if (_wantsPlayback || controller.value.isPlaying) {
      pause();
      return;
    }
    _wantsPlayback = true;
    _applyPlaybackRate();
    unawaited(controller.play());
    if (!_isDisposed) notifyListeners();
  }

  /// Seeks to [target], clamped to the playable range.
  Future<bool> seekTo(Duration target) async {
    final controller = _videoController;
    if (!isSeekable || controller == null) return false;
    final clamped = clampSeekTarget(target, controller.value.duration);
    final generation = _playbackGeneration;
    _wasCompleted = false;
    try {
      await controller.seekTo(clamped);
      return !_isDisposed &&
          generation == _playbackGeneration &&
          identical(_videoController, controller);
    } catch (_) {
      return false;
    }
  }

  /// Seeks relative to the current position (or active in-flight seek target
  /// so rapid repeated double-taps accumulate smoothly).
  Future<bool> seekBy(Duration delta) async {
    final controller = _videoController;
    if (!isSeekable || controller == null) return false;
    final duration = controller.value.duration;
    final base = _inFlightSeekTarget ?? controller.value.position;
    final clamped = clampSeekTarget(base + delta, duration);
    final seq = ++_seekSequence;
    final generation = _playbackGeneration;
    _inFlightSeekTarget = clamped;
    _wasCompleted = false;
    try {
      await controller.seekTo(clamped);
      return !_isDisposed &&
          generation == _playbackGeneration &&
          identical(_videoController, controller);
    } catch (_) {
      return false;
    } finally {
      if (_seekSequence == seq && _playbackGeneration == generation) {
        _inFlightSeekTarget = null;
      }
    }
  }

  /// Persists the user's selected playback rate across episodes and fullscreen.
  void setSelectedPlaybackRate(double rate) {
    if (!rate.isFinite || rate <= 0) return;
    if (_selectedPlaybackRate == rate) return;
    _selectedPlaybackRate = rate;
    _applyPlaybackRate();
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  void _onPlaybackPreferencesChanged() {
    if (_temporaryDoubleSpeed) _applyPlaybackRate();
    notifyListeners();
  }

  /// Temporarily overrides the normal playback speed with [longPressPlaybackRate].
  bool beginTemporaryDoubleSpeed() {
    final controller = _videoController;
    if (controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isPlaying ||
        !_wantsPlayback ||
        controller.value.isCompleted ||
        hasStatusOverlay) {
      return false;
    }
    if (_temporaryDoubleSpeed) return true;
    _temporaryDoubleSpeed = true;
    _applyPlaybackRate();
    if (!_isDisposed) {
      notifyListeners();
    }
    return true;
  }

  /// Restores [selectedPlaybackRate] after a temporary long-press speed-up.
  void endTemporaryDoubleSpeed({bool notify = true}) {
    if (!_temporaryDoubleSpeed) return;
    _temporaryDoubleSpeed = false;
    _applyPlaybackRate();
    if (notify && !_isDisposed) {
      notifyListeners();
    }
  }

  /// Enters landscape fullscreen playback.
  void enterFullScreen() {
    endTemporaryDoubleSpeed();
    final chewie = _chewieController;
    if (chewie != null && !chewie.isFullScreen) {
      chewie.enterFullScreen();
    }
  }

  /// Exits fullscreen playback.
  void exitFullScreen() {
    endTemporaryDoubleSpeed();
    final chewie = _chewieController;
    if (chewie != null && chewie.isFullScreen) {
      chewie.exitFullScreen();
    }
  }

  /// Toggles fullscreen playback.
  void toggleFullScreen() {
    endTemporaryDoubleSpeed();
    final chewie = _chewieController;
    if (chewie != null) {
      chewie.toggleFullScreen();
    }
  }

  /// Stops playback and disposes (or safely retires if fullscreen) the active
  /// player controllers.
  void stop() {
    _wantsPlayback = false;
    _isInitializing = false;
    _wasCompleted = false;
    _playbackGeneration += 1;
    _inFlightSeekTarget = null;
    _seekSequence += 1;
    endTemporaryDoubleSpeed(notify: false);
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
    if (hasStatusOverlay) {
      endTemporaryDoubleSpeed(notify: false);
    }
    notifyListeners();
  }

  void _clearStatusFields() {
    _statusMessage = null;
    _statusAssetPath = null;
    _statusLoading = false;
    _statusCanRetry = false;
    _statusCanOpenInBrowser = false;
  }

  void _applyPlaybackRate() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    final rate = effectivePlaybackRate;
    unawaited(controller.setPlaybackSpeed(rate).catchError((Object _) {}));
  }

  void _setFullScreenRouteActive(bool active) {
    if (_isFullScreenRouteActive == active) return;
    _isFullScreenRouteActive = active;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!active) {
        _flushRetiredControllers();
      }
      if (!_isDisposed) {
        notifyListeners();
      }
    });
  }

  Widget _buildFullScreenRoutePage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    ChewieControllerProvider controllerProvider,
  ) {
    return _SourceFullScreenRouteHost(
      controller: this,
      animation: animation,
      videoLayer: controllerProvider,
    );
  }

  void _disposeActiveControllers() {
    final chewie = _chewieController;
    _chewieController = null;

    final video = _videoController;
    _videoController = null;

    final listener = _videoListener;
    _videoListener = null;
    if (video != null) {
      if (listener != null) {
        video.removeListener(listener);
      }
      if (video.value.isInitialized) {
        unawaited(video.pause().catchError((Object _) {}));
      }
    }

    if (chewie != null && (chewie.isFullScreen || _isFullScreenRouteActive)) {
      if (chewie.isFullScreen) {
        chewie.exitFullScreen();
      }
      _retiredControllers.add((chewie: chewie, video: video));
      _retiredDisposeTimer?.cancel();
      _retiredDisposeTimer = Timer(
        const Duration(milliseconds: 1200),
        _flushRetiredControllers,
      );
      return;
    }

    chewie?.dispose();
    if (video != null) {
      unawaited(video.dispose());
    }
  }

  void _flushRetiredControllers() {
    _retiredDisposeTimer?.cancel();
    _retiredDisposeTimer = null;
    if (_retiredControllers.isEmpty) return;
    final pending = List<_RetiredPlayerPair>.of(_retiredControllers);
    _retiredControllers.clear();
    for (final pair in pending) {
      pair.chewie.dispose();
      final video = pair.video;
      if (video != null) {
        unawaited(video.dispose());
      }
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _playbackPreferences.removeListener(_onPlaybackPreferencesChanged);
    _wantsPlayback = false;
    _isInitializing = false;
    _playbackGeneration += 1;
    endTemporaryDoubleSpeed(notify: false);
    final wasInFullScreen =
        _isFullScreenRouteActive ||
        (_chewieController?.isFullScreen ?? false) ||
        _retiredControllers.isNotEmpty;
    _disposeActiveControllers();
    if (wasInFullScreen && _retiredControllers.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _flushRetiredControllers();
      });
    } else {
      _flushRetiredControllers();
    }
    super.dispose();
  }
}

class _SourceFullScreenRouteHost extends StatefulWidget {
  final SourceNativePlayerController controller;
  final Animation<double> animation;
  final Widget videoLayer;

  const _SourceFullScreenRouteHost({
    required this.controller,
    required this.animation,
    required this.videoLayer,
  });

  @override
  State<_SourceFullScreenRouteHost> createState() =>
      _SourceFullScreenRouteHostState();
}

class _SourceFullScreenRouteHostState
    extends State<_SourceFullScreenRouteHost> {
  late CurvedAnimation _curvedAnimation;

  @override
  void initState() {
    super.initState();
    _curvedAnimation = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.easeInOut,
    );
    widget.controller._setFullScreenRouteActive(true);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }

  @override
  void didUpdateWidget(covariant _SourceFullScreenRouteHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _curvedAnimation.dispose();
      _curvedAnimation = CurvedAnimation(
        parent: widget.animation,
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  void dispose() {
    _curvedAnimation.dispose();
    widget.controller._setFullScreenRouteActive(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: CupertinoColors.black,
      body: FadeTransition(
        opacity: _curvedAnimation,
        child: _SourcePlayerSurface(
          controller: widget.controller,
          isFullScreen: true,
          videoLayer: widget.videoLayer,
        ),
      ),
    );
  }
}

/// Embedded native player view backed by [SourceNativePlayerController].
class SourceNativePlayerView extends StatelessWidget {
  final SourceNativePlayerController controller;

  const SourceNativePlayerView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final chewie = controller.chewieController;
        final videoLayer = chewie != null
            ? Chewie(
                key: ValueKey<ChewieController>(chewie),
                controller: chewie,
              )
            : null;
        return _SourcePlayerSurface(
          controller: controller,
          isFullScreen: false,
          videoLayer: videoLayer,
        );
      },
    );
  }
}

enum _DoubleTapFeedbackSide { backward, forward }

class _SourcePlayerSurface extends StatefulWidget {
  final SourceNativePlayerController controller;
  final bool isFullScreen;
  final Widget? videoLayer;

  const _SourcePlayerSurface({
    required this.controller,
    required this.isFullScreen,
    required this.videoLayer,
  });

  @override
  State<_SourcePlayerSurface> createState() => _SourcePlayerSurfaceState();
}

class _SourcePlayerSurfaceState extends State<_SourcePlayerSurface>
    with WidgetsBindingObserver {
  static const Duration _controlsAutoHideDelay = Duration(seconds: 4);
  static const Duration _doubleTapFeedbackDuration = Duration(
    milliseconds: 600,
  );
  static const Duration _barsFadeDuration = Duration(milliseconds: 150);

  final GlassMenuController _speedMenuController = GlassMenuController();

  bool _controlsVisible = true;
  Timer? _controlsHideTimer;
  bool _isScrubbing = false;
  double? _scrubFraction;
  Duration? _pendingSeekPosition;
  int _pendingSeekSeq = 0;
  bool _speedMenuVisible = false;
  _DoubleTapFeedbackSide? _doubleTapFeedback;
  Timer? _doubleTapFeedbackTimer;
  Offset? _lastDoubleTapDownPosition;
  bool _wasFullScreenRouteActive = false;
  bool _accessibleNavigation = false;
  VideoPlayerController? _observedVideoController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasFullScreenRouteActive = widget.controller.isFullScreenRouteActive;
    widget.controller.addListener(_onPlayerControllerChanged);
    _syncVideoControllerListener();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = MediaQuery.accessibleNavigationOf(context);
    final changed = next != _accessibleNavigation;
    _accessibleNavigation = next;
    if (changed || _controlsHideTimer == null) {
      _syncControlsTimerWithPlaybackState();
    }
  }

  @override
  void didUpdateWidget(covariant _SourcePlayerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onPlayerControllerChanged);
      _detachVideoControllerListener();
      _wasFullScreenRouteActive = widget.controller.isFullScreenRouteActive;
      widget.controller.addListener(_onPlayerControllerChanged);
      _syncVideoControllerListener();
      _resetInteractionState();
      _showControls();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      widget.controller.endTemporaryDoubleSpeed();
      _closeSpeedMenu();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onPlayerControllerChanged);
    _detachVideoControllerListener();
    _controlsHideTimer?.cancel();
    _doubleTapFeedbackTimer?.cancel();
    _closeSpeedMenu();
    if (widget.controller.isTemporaryDoubleSpeed &&
        (widget.isFullScreen || !widget.controller.isFullScreenRouteActive)) {
      widget.controller.endTemporaryDoubleSpeed(notify: false);
    }
    super.dispose();
  }

  void _syncVideoControllerListener() {
    final next = widget.controller.videoController;
    if (identical(_observedVideoController, next)) return;
    _detachVideoControllerListener();
    _observedVideoController = next;
    next?.addListener(_onVideoValueChanged);
  }

  void _detachVideoControllerListener() {
    _observedVideoController?.removeListener(_onVideoValueChanged);
    _observedVideoController = null;
  }

  void _resetInteractionState() {
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    _doubleTapFeedbackTimer?.cancel();
    _doubleTapFeedbackTimer = null;
    _isScrubbing = false;
    _scrubFraction = null;
    _pendingSeekPosition = null;
    _pendingSeekSeq += 1;
    _doubleTapFeedback = null;
    _closeSpeedMenu();
  }

  void _closeSpeedMenu() {
    if (_speedMenuController.isOpen) {
      _speedMenuController.close();
    }
    _speedMenuVisible = false;
  }

  void _onPlayerControllerChanged() {
    if (!mounted) return;
    final previousVideo = _observedVideoController;
    _syncVideoControllerListener();
    final videoChanged = !identical(previousVideo, _observedVideoController);

    final fullScreenNow = widget.controller.isFullScreenRouteActive;
    final enteredFullScreen = !_wasFullScreenRouteActive && fullScreenNow;
    final exitedFullScreen = _wasFullScreenRouteActive && !fullScreenNow;
    _wasFullScreenRouteActive = fullScreenNow;

    if (!widget.isFullScreen && enteredFullScreen) {
      _controlsHideTimer?.cancel();
      _controlsHideTimer = null;
      _hideDoubleTapFeedback(notify: false);
      _closeSpeedMenu();
    } else if (!widget.isFullScreen && exitedFullScreen) {
      _showControls();
    }

    if (videoChanged) {
      _resetInteractionState();
      _showControls();
      return;
    }

    if (widget.controller.hasStatusOverlay) {
      _controlsHideTimer?.cancel();
      _controlsHideTimer = null;
      _hideDoubleTapFeedback(notify: false);
      _closeSpeedMenu();
    }

    setState(() {});
    _syncControlsTimerWithPlaybackState();
  }

  void _onVideoValueChanged() {
    if (!mounted) return;
    setState(() {});
    _syncControlsTimerWithPlaybackState();
  }

  bool _shouldForceShowBars(VideoPlayerValue? videoValue) {
    return !widget.controller.wantsPlayback ||
        widget.controller.isInitializing ||
        !(videoValue?.isPlaying ?? false) ||
        (videoValue?.isCompleted ?? false) ||
        _isScrubbing ||
        _speedMenuVisible ||
        _accessibleNavigation;
  }

  void _syncControlsTimerWithPlaybackState() {
    if (!mounted) return;
    final videoValue = widget.controller.videoController?.value;
    if (_shouldForceShowBars(videoValue)) {
      _controlsHideTimer?.cancel();
      _controlsHideTimer = null;
      _controlsVisible = true;
    } else if (_controlsVisible && _controlsHideTimer == null) {
      _scheduleControlsHide();
    }
  }

  void _showControls() {
    if (!mounted) return;
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _scheduleControlsHide();
  }

  void _hideControls() {
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    if (_controlsVisible && mounted) {
      setState(() => _controlsVisible = false);
    }
  }

  void _toggleControls() {
    if (widget.controller.isTemporaryDoubleSpeed ||
        widget.controller.hasStatusOverlay) {
      return;
    }
    final videoValue = widget.controller.videoController?.value;
    if (!_controlsVisible || _shouldForceShowBars(videoValue)) {
      _showControls();
    } else {
      _hideControls();
    }
  }

  void _scheduleControlsHide() {
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    if (!mounted) return;
    final videoValue = widget.controller.videoController?.value;
    final suppressBars =
        widget.controller.hasStatusOverlay ||
        widget.controller.isTemporaryDoubleSpeed ||
        (!widget.isFullScreen && widget.controller.isFullScreenRouteActive);
    if (suppressBars ||
        !_controlsVisible ||
        _shouldForceShowBars(videoValue) ||
        !(videoValue?.isPlaying ?? false) ||
        !widget.controller.wantsPlayback) {
      return;
    }
    _controlsHideTimer = Timer(_controlsAutoHideDelay, () {
      _controlsHideTimer = null;
      if (!mounted) return;
      final latestValue = widget.controller.videoController?.value;
      final shouldSuppress =
          widget.controller.hasStatusOverlay ||
          widget.controller.isTemporaryDoubleSpeed ||
          (!widget.isFullScreen && widget.controller.isFullScreenRouteActive);
      if (shouldSuppress ||
          !_controlsVisible ||
          _shouldForceShowBars(latestValue) ||
          !(latestValue?.isPlaying ?? false) ||
          !widget.controller.wantsPlayback) {
        return;
      }
      setState(() => _controlsVisible = false);
    });
  }

  void _beginLongPressSpeed() {
    if (widget.controller.beginTemporaryDoubleSpeed()) {
      _hideDoubleTapFeedback(notify: false);
      _hideControls();
    }
  }

  void _endLongPressSpeed() {
    if (!widget.controller.isTemporaryDoubleSpeed) return;
    widget.controller.endTemporaryDoubleSpeed();
    if (mounted && _accessibleNavigation) {
      _showControls();
    }
  }

  void _hideDoubleTapFeedback({bool notify = true}) {
    _doubleTapFeedbackTimer?.cancel();
    _doubleTapFeedbackTimer = null;
    if (_doubleTapFeedback == null) return;
    if (notify && mounted) {
      setState(() => _doubleTapFeedback = null);
    } else {
      _doubleTapFeedback = null;
    }
  }

  void _handleDoubleTap(double width) {
    if (!widget.controller.isSeekable ||
        widget.controller.isTemporaryDoubleSpeed ||
        _speedMenuVisible ||
        _isScrubbing ||
        widget.controller.hasStatusOverlay) {
      return;
    }
    final tapX = _lastDoubleTapDownPosition?.dx ?? width;
    final forward = tapX >= width / 2;
    final interval = widget.controller.doubleTapSeekInterval;
    unawaited(widget.controller.seekBy(forward ? interval : -interval));
    _doubleTapFeedbackTimer?.cancel();
    setState(() {
      _doubleTapFeedback = forward
          ? _DoubleTapFeedbackSide.forward
          : _DoubleTapFeedbackSide.backward;
    });
    _doubleTapFeedbackTimer = Timer(_doubleTapFeedbackDuration, () {
      _doubleTapFeedbackTimer = null;
      if (mounted) {
        setState(() => _doubleTapFeedback = null);
      }
    });
  }

  void _handleScrubStart(double fraction) {
    _hideDoubleTapFeedback(notify: false);
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    setState(() {
      _controlsVisible = true;
      _isScrubbing = true;
      _scrubFraction = fraction.clamp(0.0, 1.0);
    });
  }

  void _handleScrubUpdate(double fraction) {
    setState(() {
      _isScrubbing = true;
      _scrubFraction = fraction.clamp(0.0, 1.0);
    });
  }

  void _handleScrubEnd(double fraction) {
    final vc = widget.controller.videoController;
    if (!widget.controller.isSeekable || vc == null) {
      setState(() {
        _isScrubbing = false;
        _scrubFraction = null;
      });
      _scheduleControlsHide();
      return;
    }
    final clampedFraction = fraction.clamp(0.0, 1.0);
    final duration = vc.value.duration;
    final target = SourceNativePlayerController.clampSeekTarget(
      Duration(
        milliseconds: (duration.inMilliseconds * clampedFraction).round(),
      ),
      duration,
    );
    final seq = ++_pendingSeekSeq;
    setState(() {
      _isScrubbing = false;
      _scrubFraction = null;
      _pendingSeekPosition = target;
    });
    _scheduleControlsHide();
    unawaited(
      widget.controller.seekTo(target).whenComplete(() {
        if (!mounted || seq != _pendingSeekSeq) return;
        setState(() => _pendingSeekPosition = null);
      }),
    );
  }

  void _handleScrubCancel() {
    setState(() {
      _isScrubbing = false;
      _scrubFraction = null;
    });
    _scheduleControlsHide();
  }

  void _handleScrubAdjust(double deltaFraction) {
    final vc = widget.controller.videoController;
    if (!widget.controller.isSeekable || vc == null) return;
    final duration = vc.value.duration;
    final current = _pendingSeekPosition ?? vc.value.position;
    final currentFraction = duration.inMilliseconds > 0
        ? (current.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final nextFraction = (currentFraction + deltaFraction).clamp(0.0, 1.0);
    _handleScrubEnd(nextFraction);
  }

  void _toggleSpeedMenu() {
    if (!widget.controller.hasActivePlayback) return;
    if (_speedMenuController.isOpen) {
      _speedMenuController.close();
      return;
    }
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    setState(() {
      _controlsVisible = true;
      _speedMenuVisible = true;
    });
    _speedMenuController.open();
  }

  void _handleSpeedMenuClose() {
    if (!mounted) return;
    if (_speedMenuVisible) {
      setState(() => _speedMenuVisible = false);
    }
    _showControls();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final videoValue = controller.videoController?.value;
    final media = MediaQuery.of(context);
    final isTablet = media.size.shortestSide >= 600;
    final isLandscapeLayout =
        widget.isFullScreen ||
        (isTablet && media.orientation == Orientation.landscape);

    if (!isLandscapeLayout && _speedMenuController.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _speedMenuController.isOpen) {
          _speedMenuController.close();
        }
      });
    }

    final safePadding = widget.isFullScreen
        ? media.padding
        : EdgeInsets.only(left: media.padding.left, right: media.padding.right);

    final suppressBars =
        controller.hasStatusOverlay ||
        controller.isTemporaryDoubleSpeed ||
        (!widget.isFullScreen && controller.isFullScreenRouteActive);
    final forceShowBars = _shouldForceShowBars(videoValue);
    final showBars = !suppressBars && (_controlsVisible || forceShowBars);

    final isSeekable = controller.isSeekable;
    final duration = videoValue?.duration ?? Duration.zero;
    final rawPosition =
        _pendingSeekPosition ?? videoValue?.position ?? Duration.zero;
    final displayFraction = _isScrubbing && _scrubFraction != null
        ? _scrubFraction!
        : (isSeekable && duration.inMilliseconds > 0
              ? (rawPosition.inMilliseconds / duration.inMilliseconds).clamp(
                  0.0,
                  1.0,
                )
              : 0.0);
    final displayPosition = _isScrubbing && _scrubFraction != null && isSeekable
        ? Duration(
            milliseconds: (duration.inMilliseconds * _scrubFraction!).round(),
          )
        : rawPosition;
    final timeText =
        '${_formatDuration(displayPosition)} / ${isSeekable ? _formatDuration(duration) : '--:--'}';

    final isCompleted = videoValue?.isCompleted ?? false;
    final isPlaying = videoValue?.isPlaying ?? false;
    final showBufferingSpinner =
        controller.wantsPlayback &&
        !isCompleted &&
        !controller.hasStatusOverlay &&
        (controller.isInitializing || (videoValue?.isBuffering ?? false));

    final canDoubleTap =
        isSeekable &&
        !controller.isTemporaryDoubleSpeed &&
        !_speedMenuVisible &&
        !_isScrubbing &&
        !controller.hasStatusOverlay;
    final canLongPress =
        !controller.hasStatusOverlay &&
        !_speedMenuVisible &&
        !_isScrubbing &&
        (videoValue?.isInitialized ?? false) &&
        isPlaying &&
        controller.wantsPlayback &&
        !isCompleted;

    return ColoredBox(
      color: CupertinoColors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // 1. Video rendering layer.
              Positioned.fill(
                child: IgnorePointer(
                  child: widget.videoLayer ?? const SizedBox.shrink(),
                ),
              ),

              // 2. Video surface gestures (single tap, double-tap and hold).
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerCancel: (_) => _endLongPressSpeed(),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: controller.hasStatusOverlay ? null : _toggleControls,
                    onDoubleTapDown: canDoubleTap
                        ? (details) =>
                              _lastDoubleTapDownPosition = details.localPosition
                        : null,
                    onDoubleTap: canDoubleTap
                        ? () => _handleDoubleTap(constraints.maxWidth)
                        : null,
                    onLongPressStart: canLongPress
                        ? (_) => _beginLongPressSpeed()
                        : null,
                    onLongPressEnd: (_) => _endLongPressSpeed(),
                    onLongPressCancel: _endLongPressSpeed,
                  ),
                ),
              ),

              // 3. Center buffering spinner.
              if (showBufferingSpinner)
                Center(
                  child: IgnorePointer(
                    child: Semantics(
                      label: '正在缓冲',
                      child: const CupertinoActivityIndicator(
                        radius: 16,
                        color: CupertinoColors.white,
                      ),
                    ),
                  ),
                ),

              // 4. Edge-to-edge title bar (landscape/fullscreen only).
              if (isLandscapeLayout)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    ignoring: !showBars,
                    child: ExcludeSemantics(
                      excluding: !showBars,
                      child: AnimatedOpacity(
                        opacity: showBars ? 1.0 : 0.0,
                        duration: _barsFadeDuration,
                        child: _SourceTitleBar(
                          title: controller.currentTitle,
                          isFullScreen: widget.isFullScreen,
                          isLandscapeLayout: isLandscapeLayout,
                          safePadding: safePadding,
                          onTap: _toggleControls,
                          onExitFullScreen: controller.exitFullScreen,
                        ),
                      ),
                    ),
                  ),
                ),

              // 5. Edge-to-edge playback control bar.
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !showBars,
                  child: ExcludeSemantics(
                    excluding: !showBars,
                    child: AnimatedOpacity(
                      opacity: showBars ? 1.0 : 0.0,
                      duration: _barsFadeDuration,
                      child: _SourceControlBar(
                        isFullScreen: widget.isFullScreen,
                        isLandscapeLayout: isLandscapeLayout,
                        safePadding: safePadding,
                        hasActivePlayback: controller.hasActivePlayback,
                        wantsPlayback: controller.wantsPlayback,
                        isCompleted: isCompleted,
                        isSeekable: isSeekable,
                        isScrubbing: _isScrubbing,
                        progress: displayFraction,
                        timeText: timeText,
                        selectedSpeed: controller.selectedPlaybackRate,
                        canEnterFullScreen: controller.canEnterFullScreen,
                        speedMenuController: _speedMenuController,
                        onTogglePlayback: () {
                          controller.togglePlayback();
                          _showControls();
                        },
                        onScrubStart: _handleScrubStart,
                        onScrubUpdate: _handleScrubUpdate,
                        onScrubEnd: _handleScrubEnd,
                        onScrubCancel: _handleScrubCancel,
                        onScrubAdjust: _handleScrubAdjust,
                        onToggleSpeedMenu: _toggleSpeedMenu,
                        onSelectSpeed: (rate) {
                          controller.setSelectedPlaybackRate(rate);
                          _showControls();
                        },
                        onSpeedMenuClose: _handleSpeedMenuClose,
                        onToggleFullScreen: widget.isFullScreen
                            ? controller.exitFullScreen
                            : controller.enterFullScreen,
                      ),
                    ),
                  ),
                ),
              ),

              // 6. Long-press speed badge.
              if (controller.isTemporaryDoubleSpeed &&
                  !controller.hasStatusOverlay)
                Positioned(
                  top: safePadding.top + 10,
                  left: safePadding.left + 12,
                  right: safePadding.right + 12,
                  child: IgnorePointer(
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(0, 0, 0, 0.7),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Text(
                            '正在 ${_formatPlaybackRate(controller.effectivePlaybackRate)} 倍速快进',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // 7. Double-tap seek feedback.
              if (_doubleTapFeedback != null && !controller.hasStatusOverlay)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(
                        children: <Widget>[
                          for (final side in _DoubleTapFeedbackSide.values)
                            Expanded(
                              child: Center(
                                child: _doubleTapFeedback == side
                                    ? _DoubleTapFeedbackBox(
                                        forward:
                                            side ==
                                            _DoubleTapFeedbackSide.forward,
                                        interval:
                                            controller.doubleTapSeekInterval,
                                      )
                                    : null,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),

              // 8. Status overlay (loading / prompt / failure / retry / browser).
              if (controller.hasStatusOverlay)
                Positioned.fill(
                  child: _SourcePlayerStatusOverlay(
                    controller: controller,
                    isLandscapeLayout: isLandscapeLayout,
                    safePadding: safePadding,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SourceTitleBar extends StatelessWidget {
  final String title;
  final bool isFullScreen;
  final bool isLandscapeLayout;
  final EdgeInsets safePadding;
  final VoidCallback onTap;
  final VoidCallback onExitFullScreen;

  const _SourceTitleBar({
    required this.title,
    required this.isFullScreen,
    required this.isLandscapeLayout,
    required this.safePadding,
    required this.onTap,
    required this.onExitFullScreen,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ColoredBox(
        color: const Color.fromRGBO(0, 0, 0, 0.65),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            safePadding.left + 12,
            safePadding.top,
            safePadding.right + 12,
            0,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: <Widget>[
                if (isFullScreen)
                  Semantics(
                    label: '退出全屏',
                    button: true,
                    excludeSemantics: true,
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 44),
                      onPressed: onExitFullScreen,
                      child: const Icon(
                        CupertinoIcons.back,
                        color: CupertinoColors.white,
                        size: 22,
                      ),
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: CupertinoColors.white,
                        fontSize: isLandscapeLayout ? 15.0 : 13.0,
                        height: 1.25,
                      ),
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

class _SourceControlBar extends StatelessWidget {
  final bool isFullScreen;
  final bool isLandscapeLayout;
  final EdgeInsets safePadding;
  final bool hasActivePlayback;
  final bool wantsPlayback;
  final bool isCompleted;
  final bool isSeekable;
  final bool isScrubbing;
  final double progress;
  final String timeText;
  final double selectedSpeed;
  final bool canEnterFullScreen;
  final GlassMenuController speedMenuController;
  final VoidCallback onTogglePlayback;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double> onScrubEnd;
  final VoidCallback onScrubCancel;
  final ValueChanged<double> onScrubAdjust;
  final VoidCallback onToggleSpeedMenu;
  final ValueChanged<double> onSelectSpeed;
  final VoidCallback onSpeedMenuClose;
  final VoidCallback onToggleFullScreen;

  const _SourceControlBar({
    required this.isFullScreen,
    required this.isLandscapeLayout,
    required this.safePadding,
    required this.hasActivePlayback,
    required this.wantsPlayback,
    required this.isCompleted,
    required this.isSeekable,
    required this.isScrubbing,
    required this.progress,
    required this.timeText,
    required this.selectedSpeed,
    required this.canEnterFullScreen,
    required this.speedMenuController,
    required this.onTogglePlayback,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
    required this.onScrubCancel,
    required this.onScrubAdjust,
    required this.onToggleSpeedMenu,
    required this.onSelectSpeed,
    required this.onSpeedMenuClose,
    required this.onToggleFullScreen,
  });

  @override
  Widget build(BuildContext context) {
    final requested = hasActivePlayback && wantsPlayback && !isCompleted;
    final playLabel = requested ? '暂停' : (isCompleted ? '重新播放' : '播放');
    final playColor = hasActivePlayback
        ? CupertinoColors.white
        : CupertinoColors.white.withValues(alpha: 0.4);
    final canToggleFullScreen = isFullScreen || canEnterFullScreen;
    final fullScreenColor = canToggleFullScreen
        ? CupertinoColors.white
        : CupertinoColors.white.withValues(alpha: 0.4);
    final speedLabel = '${_formatPlaybackRate(selectedSpeed)} 倍';
    final accent = CupertinoColors.systemBlue.resolveFrom(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: ColoredBox(
        color: const Color.fromRGBO(0, 0, 0, 0.7),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            safePadding.left + 4,
            isFullScreen ? 4 : 0,
            safePadding.right + 4,
            safePadding.bottom + (isFullScreen ? 4 : 0),
          ),
          child: Row(
            children: <Widget>[
              // Play / Pause button (44x44).
              Semantics(
                label: playLabel,
                button: true,
                enabled: hasActivePlayback,
                excludeSemantics: true,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                  onPressed: hasActivePlayback ? onTogglePlayback : null,
                  child: Icon(
                    requested
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    color: playColor,
                    size: isFullScreen ? 20.0 : 17.0,
                  ),
                ),
              ),

              // Flexible custom slim scrubber (0px gap after play button).
              Expanded(
                child: _SourceSeekBar(
                  value: progress,
                  enabled: isSeekable,
                  scrubbing: isScrubbing,
                  semanticValue: timeText,
                  onScrubStart: onScrubStart,
                  onScrubUpdate: onScrubUpdate,
                  onScrubEnd: onScrubEnd,
                  onScrubCancel: onScrubCancel,
                  onAdjust: onScrubAdjust,
                ),
              ),

              const SizedBox(width: 6),

              // Intrinsic-width tabular timestamps.
              ExcludeSemantics(
                child: Text(
                  timeText,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),

              // Landscape/fullscreen-only speed menu (zero space in portrait).
              if (isLandscapeLayout)
                GlassMenu(
                  controller: speedMenuController,
                  useRootOverlay: true,
                  autoAdjustToScreen: true,
                  menuWidth: 160,
                  menuPadding: const EdgeInsets.all(12),
                  menuSemanticLabel: '播放倍速',
                  onClose: onSpeedMenuClose,
                  items: <Widget>[
                    for (final rate
                        in SourceNativePlayerController.supportedPlaybackSpeeds)
                      GlassMenuItem(
                        key: ValueKey<double>(rate),
                        title: '${_formatPlaybackRate(rate)} 倍',
                        height: 40,
                        semanticsSelected: rate == selectedSpeed,
                        trailing: rate == selectedSpeed
                            ? Icon(
                                CupertinoIcons.checkmark,
                                size: 16,
                                color: accent,
                              )
                            : null,
                        onTap: () => onSelectSpeed(rate),
                      ),
                  ],
                  triggerBuilder: (context, _) => Semantics(
                    label: '播放倍速',
                    value: speedLabel,
                    button: true,
                    enabled: hasActivePlayback,
                    excludeSemantics: true,
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      minimumSize: const Size(44, 44),
                      onPressed: hasActivePlayback ? onToggleSpeedMenu : null,
                      child: Text(
                        speedLabel,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          color: hasActivePlayback
                              ? CupertinoColors.white
                              : CupertinoColors.white.withValues(alpha: 0.4),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),

              // Fullscreen toggle button (44x44, 0px gap after timestamp/speed).
              Semantics(
                label: isFullScreen ? '退出全屏' : '全屏播放',
                button: true,
                enabled: canToggleFullScreen,
                excludeSemantics: true,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                  onPressed: canToggleFullScreen ? onToggleFullScreen : null,
                  child: Icon(
                    isFullScreen
                        ? CupertinoIcons.arrow_down_right_arrow_up_left
                        : CupertinoIcons.arrow_up_left_arrow_down_right,
                    color: fullScreenColor,
                    size: isFullScreen ? 19.0 : 16.0,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceSeekBar extends StatelessWidget {
  static const double _horizontalInset = 7.0;
  static const double _hitHeight = 44.0;

  final double value;
  final bool enabled;
  final bool scrubbing;
  final String semanticValue;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double> onScrubEnd;
  final VoidCallback onScrubCancel;
  final ValueChanged<double> onAdjust;

  const _SourceSeekBar({
    required this.value,
    required this.enabled,
    required this.scrubbing,
    required this.semanticValue,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
    required this.onScrubCancel,
    required this.onAdjust,
  });

  double _fractionForLocalX(double localX, double width, TextDirection dir) {
    final trackWidth = width - _horizontalInset * 2;
    if (trackWidth <= 0) return 0.0;
    final raw = ((localX - _horizontalInset) / trackWidth).clamp(0.0, 1.0);
    return dir == TextDirection.rtl ? 1.0 - raw : raw;
  }

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final clampedValue = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;

    return Semantics(
      slider: true,
      enabled: enabled,
      label: '播放进度',
      value: semanticValue,
      onIncrease: enabled ? () => onAdjust(0.05) : null,
      onDecrease: enabled ? () => onAdjust(-0.05) : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: enabled
                ? (details) => onScrubEnd(
                    _fractionForLocalX(
                      details.localPosition.dx,
                      width,
                      textDirection,
                    ),
                  )
                : null,
            onHorizontalDragStart: enabled
                ? (details) => onScrubStart(
                    _fractionForLocalX(
                      details.localPosition.dx,
                      width,
                      textDirection,
                    ),
                  )
                : null,
            onHorizontalDragUpdate: enabled
                ? (details) => onScrubUpdate(
                    _fractionForLocalX(
                      details.localPosition.dx,
                      width,
                      textDirection,
                    ),
                  )
                : null,
            onHorizontalDragEnd: enabled
                ? (_) => onScrubEnd(clampedValue)
                : null,
            onHorizontalDragCancel: enabled ? onScrubCancel : null,
            child: SizedBox(
              height: _hitHeight,
              width: double.infinity,
              child: CustomPaint(
                painter: _SourceSeekBarPainter(
                  value: clampedValue,
                  enabled: enabled,
                  scrubbing: scrubbing,
                  textDirection: textDirection,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SourceSeekBarPainter extends CustomPainter {
  final double value;
  final bool enabled;
  final bool scrubbing;
  final TextDirection textDirection;

  const _SourceSeekBarPainter({
    required this.value,
    required this.enabled,
    required this.scrubbing,
    required this.textDirection,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _SourceSeekBar._horizontalInset;
    final trackWidth = math.max(0.0, size.width - inset * 2);
    final trackHeight = scrubbing ? 5.0 : 3.0;
    final centerY = size.height / 2;
    final radius = Radius.circular(trackHeight / 2);

    final trackRect = Rect.fromLTWH(
      inset,
      centerY - trackHeight / 2,
      trackWidth,
      trackHeight,
    );
    final trackPaint = Paint()
      ..color = CupertinoColors.white.withValues(alpha: enabled ? 0.3 : 0.15);
    canvas.drawRRect(RRect.fromRectAndRadius(trackRect, radius), trackPaint);

    final isRtl = textDirection == TextDirection.rtl;
    final fillWidth = trackWidth * value;
    final fillLeft = isRtl ? inset + trackWidth - fillWidth : inset;
    final thumbX = isRtl ? fillLeft : inset + fillWidth;

    final fillRect = Rect.fromLTWH(
      fillLeft,
      centerY - trackHeight / 2,
      fillWidth,
      trackHeight,
    );
    final fillPaint = Paint()
      ..color = CupertinoColors.white.withValues(alpha: enabled ? 1.0 : 0.4);
    canvas.drawRRect(RRect.fromRectAndRadius(fillRect, radius), fillPaint);

    if (enabled) {
      final thumbRadius = scrubbing ? 7.0 : 4.0;
      canvas.drawCircle(Offset(thumbX, centerY), thumbRadius, fillPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SourceSeekBarPainter oldDelegate) {
    return oldDelegate.value != value ||
        oldDelegate.enabled != enabled ||
        oldDelegate.scrubbing != scrubbing ||
        oldDelegate.textDirection != textDirection;
  }
}

class _DoubleTapFeedbackBox extends StatelessWidget {
  final bool forward;
  final Duration interval;

  const _DoubleTapFeedbackBox({required this.forward, required this.interval});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color.fromRGBO(0, 0, 0, 0.7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              forward
                  ? CupertinoIcons.forward_fill
                  : CupertinoIcons.backward_fill,
              color: CupertinoColors.white,
              size: 36,
            ),
            const SizedBox(height: 4),
            Text(
              '${interval.inSeconds}s',
              style: const TextStyle(
                color: CupertinoColors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourcePlayerStatusOverlay extends StatelessWidget {
  final SourceNativePlayerController controller;
  final bool isLandscapeLayout;
  final EdgeInsets safePadding;

  const _SourcePlayerStatusOverlay({
    required this.controller,
    required this.isLandscapeLayout,
    required this.safePadding,
  });

  @override
  Widget build(BuildContext context) {
    final imageSize = isLandscapeLayout ? 172.0 : 124.0;
    return ColoredBox(
      color: const Color.fromRGBO(0, 0, 0, 0.65),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          safePadding.left + 16,
          safePadding.top + 4,
          safePadding.right + 16,
          safePadding.bottom + 4,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (controller.statusAssetPath != null) ...<Widget>[
                        Image.asset(
                          controller.statusAssetPath!,
                          width: imageSize,
                          height: imageSize,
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
                                minimumSize: const Size(60, 44),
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
                                minimumSize: const Size(60, 44),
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
            );
          },
        ),
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final totalSeconds = (duration.inMilliseconds / 1000).floor().clamp(
    0,
    359999999,
  );
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds ~/ 60) % 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

String _formatPlaybackRate(double rate) {
  if (rate == rate.roundToDouble()) {
    return rate.toInt().toString();
  }
  return rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}
