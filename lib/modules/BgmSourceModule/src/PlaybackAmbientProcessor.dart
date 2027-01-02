// BgmSourceModule
// Live ambient effects mirrored from the playing video texture: shared helpers
// and the backlit glow shown below the player.

import 'dart:ui' show ImageFilter;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:video_player/video_player.dart';

import 'SourceNativePlayerView.dart';

/// Fixed colors of the dark playback screens.
abstract final class PlaybackAmbientColors {
  static const Color bottomCanvas = Color(0xFF161618);
  static const Color episodeCard = Color(0x11FFFFFF); // white, 6.5% alpha
  static const Color metadataCard = Color(
    0xAD29292E,
  ); // rgb(41,41,46), 68% alpha
}

typedef PlaybackAmbientWidgetBuilder = Widget Function(
  BuildContext context,
  VideoPlayerController? video,
  bool active,
);

/// Rebuilds with the current video controller and whether ambient effects
/// should show (initialized, not failed/completed, no status overlay, not fullscreen).
class PlaybackAmbientVideoBuilder extends StatelessWidget {
  final SourceNativePlayerController controller;
  final PlaybackAmbientWidgetBuilder builder;

  const PlaybackAmbientVideoBuilder({
    super.key,
    required this.controller,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final video = controller.videoController;
        if (video == null) return builder(context, null, false);
        return ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: video,
          builder: (context, value, _) {
            if (!value.isInitialized) return builder(context, null, false);
            final active =
                !value.hasError &&
                !value.isCompleted &&
                value.size.width > 0 &&
                value.size.height > 0 &&
                !controller.isFullScreenRouteActive &&
                !controller.hasStatusOverlay;
            return builder(context, video, active);
          },
        );
      },
    );
  }
}

/// Stretches the video so the sampled band fills this box, then mirrors it
/// vertically so the frame edge meets the adjacent surface seamlessly.
class PlaybackMirroredVideoStrip extends StatelessWidget {
  final VideoPlayerController video;
  final bool fromTop;
  final double fraction;

  const PlaybackMirroredVideoStrip({
    super.key,
    required this.video,
    required this.fromTop,
    required this.fraction,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
          return const SizedBox.shrink();
        }
        final frameHeight = h / fraction;
        return ClipRect(
          child: Transform.flip(
            flipY: true,
            child: OverflowBox(
              alignment: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
              minWidth: w,
              maxWidth: w,
              minHeight: frameHeight,
              maxHeight: frameHeight,
              child: VideoPlayer(video),
            ),
          ),
        );
      },
    );
  }
}

/// Blurred, color-adjusted mirrored band of the live video.
Widget buildPlaybackAmbientStrip({
  required VideoPlayerController video,
  required bool fromTop,
  required double fraction,
  required double sigmaX,
  required double sigmaY,
  required double saturation,
  required double brightness,
  required double contrast,
}) {
  return RepaintBoundary(
    child: ClipRect(
      child: ColorFiltered(
        colorFilter: ColorFilter.matrix(
          _colorMatrix(
            saturation: saturation,
            brightness: brightness,
            contrast: contrast,
          ),
        ),
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: sigmaX,
            sigmaY: sigmaY,
            tileMode: TileMode.clamp,
          ),
          child: PlaybackMirroredVideoStrip(
            video: video,
            fromTop: fromTop,
            fraction: fraction,
          ),
        ),
      ),
    ),
  );
}

List<double> _colorMatrix({
  required double saturation,
  required double brightness,
  required double contrast,
}) {
  const lr = 0.2126;
  const lg = 0.7152;
  const lb = 0.0722;
  final s = saturation;
  final c = contrast;
  final sr = (1 - s) * lr;
  final sg = (1 - s) * lg;
  final sb = (1 - s) * lb;
  final offset = (0.5 * (1 - c) + brightness) * 255;
  return <double>[
    c * (sr + s),
    c * sg,
    c * sb,
    0,
    offset,
    c * sr,
    c * (sg + s),
    c * sb,
    0,
    offset,
    c * sr,
    c * sg,
    c * (sb + s),
    0,
    offset,
    0,
    0,
    0,
    1,
    0,
  ];
}

/// Soft backlit glow sampled from the bottom edge of the playing video,
/// drawn behind the list below the player. Never intercepts touches.
class PlaybackAmbientLightView extends StatelessWidget {
  static const double height = 180;

  final SourceNativePlayerController controller;

  const PlaybackAmbientLightView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: PlaybackAmbientVideoBuilder(
          controller: controller,
          builder: (context, video, active) => AnimatedOpacity(
            opacity: active ? 1 : 0,
            duration: Duration(milliseconds: active ? 450 : 350),
            curve: Curves.easeOut,
            child: video == null
                ? const SizedBox.expand()
                : Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      Opacity(
                        opacity: 0.48,
                        child: ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (rect) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: <Color>[
                              Color(0xEBFFFFFF),
                              Color(0xB8FFFFFF),
                              Color(0x57FFFFFF),
                              Color(0x1AFFFFFF),
                              Color(0x00FFFFFF),
                            ],
                            stops: <double>[0.0, 0.2, 0.5, 0.8, 1.0],
                          ).createShader(rect),
                          child: buildPlaybackAmbientStrip(
                            video: video,
                            fromTop: false,
                            fraction: 0.45,
                            sigmaX: 32,
                            sigmaY: 26,
                            saturation: 1.35,
                            brightness: 0.04,
                            contrast: 1.08,
                          ),
                        ),
                      ),
                      const Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 56,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: <Color>[
                                Color(0x0FFFFFFF),
                                Color(0x00FFFFFF),
                              ],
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
