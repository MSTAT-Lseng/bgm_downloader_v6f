// BgmSourceModule
// Frame-eased progress bar for WebView loading.

import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/scheduler.dart';

/// Controller that eases displayed WebView progress smoothly forward instead of
/// snapping to coarse platform steps, never moving backwards within a load.
class WebViewProgressController extends ChangeNotifier {
  double _displayedProgress = 0.0;
  double _targetProgress = 0.0;
  bool _isVisible = false;
  double _opacity = 1.0;
  int _generation = 0;

  Ticker? _ticker;
  Duration? _lastTickElapsed;
  Timer? _fadeTimer;

  double get displayedProgress => _displayedProgress;
  double get targetProgress => _targetProgress;
  bool get isVisible => _isVisible;
  double get opacity => _opacity;

  /// Attaches a [TickerProvider] (typically the widget's `State`) so stepping
  /// runs on display frames. Safe to omit in unit tests.
  void attachTickerProvider(TickerProvider vsync) {
    if (_ticker != null) return;
    _ticker = vsync.createTicker(_onTick);
  }

  /// Resets to zero and shows the bar for a new navigation.
  void start() {
    _generation += 1;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _stopTicker();
    _displayedProgress = 0.0;
    _targetProgress = 0.0;
    _opacity = 1.0;
    _isVisible = true;
    notifyListeners();
  }

  /// Moves the target forward; values below the current target are ignored.
  void update(double progress) {
    final clamped = progress.clamp(0.0, 1.0);
    if (clamped <= _targetProgress) return;
    _targetProgress = clamped;
    if (!_isVisible) {
      _isVisible = true;
      _opacity = 1.0;
    }
    _startTickerIfNeeded();
    notifyListeners();
  }

  /// Fills the bar to completion and schedules a fade-out.
  void finish() {
    _targetProgress = 1.0;
    if (!_isVisible) {
      _isVisible = true;
      _opacity = 1.0;
    }
    _startTickerIfNeeded();
    if (_ticker == null) {
      _displayedProgress = 1.0;
      _scheduleFadeOut();
    }
    notifyListeners();
  }

  /// Hides the bar immediately (for example, when loading fails).
  void hide() {
    _generation += 1;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _stopTicker();
    _isVisible = false;
    _opacity = 1.0;
    notifyListeners();
  }

  void _startTickerIfNeeded() {
    final ticker = _ticker;
    if (ticker == null || ticker.isActive) return;
    _lastTickElapsed = null;
    ticker.start();
  }

  void _stopTicker() {
    _lastTickElapsed = null;
    final ticker = _ticker;
    if (ticker != null && ticker.isActive) {
      ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final previous = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    final dtSeconds = previous == null
        ? 1 / 60.0
        : math.max(0.0, (elapsed - previous).inMicroseconds / 1000000.0);

    final remaining = _targetProgress - _displayedProgress;
    if (remaining <= 0.001) {
      _displayedProgress = _targetProgress;
      notifyListeners();
      _stopTicker();
      if (_targetProgress >= 1.0) {
        _scheduleFadeOut();
      }
      return;
    }

    // Exponential ease, plus a minimum speed so the bar never stalls near target.
    final eased = remaining * (1.0 - math.exp(-dtSeconds * 5.0));
    final minimumStep = dtSeconds * 0.12;
    _displayedProgress = math.min(
      _displayedProgress + math.max(eased, minimumStep),
      _targetProgress,
    );
    notifyListeners();
  }

  void _scheduleFadeOut() {
    final fadeGeneration = _generation;
    _fadeTimer?.cancel();
    _fadeTimer = Timer(const Duration(milliseconds: 100), () {
      if (_generation != fadeGeneration) return;
      _opacity = 0.0;
      notifyListeners();
      _fadeTimer = Timer(const Duration(milliseconds: 250), () {
        if (_generation != fadeGeneration) return;
        _isVisible = false;
        _opacity = 1.0;
        notifyListeners();
      });
    });
  }

  @override
  void dispose() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _ticker?.dispose();
    _ticker = null;
    super.dispose();
  }
}

/// Thin horizontal progress bar driven by [WebViewProgressController].
class WebViewProgressBar extends StatefulWidget {
  final WebViewProgressController controller;
  final double height;
  final Color? color;

  const WebViewProgressBar({
    super.key,
    required this.controller,
    this.height = 2.5,
    this.color,
  });

  @override
  State<WebViewProgressBar> createState() => _WebViewProgressBarState();
}

class _WebViewProgressBarState extends State<WebViewProgressBar>
    with SingleTickerProviderStateMixin {
  @override
  void initState() {
    super.initState();
    widget.controller.attachTickerProvider(this);
  }

  @override
  void didUpdateWidget(WebViewProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      widget.controller.attachTickerProvider(this);
    }
  }

  @override
  Widget build(BuildContext context) {
    final barColor =
        widget.color ?? CupertinoColors.systemBlue.resolveFrom(context);
    final trackColor = CupertinoColors.separator
        .resolveFrom(context)
        .withValues(alpha: 0.25);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (!widget.controller.isVisible) {
          return const SizedBox.shrink();
        }
        return AnimatedOpacity(
          opacity: widget.controller.opacity,
          duration: const Duration(milliseconds: 250),
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: ColoredBox(
              color: trackColor,
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: widget.controller.displayedProgress.clamp(
                  0.0,
                  1.0,
                ),
                child: ColoredBox(color: barColor),
              ),
            ),
          ),
        );
      },
    );
  }
}
