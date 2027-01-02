// BgmSourceModule
// Dark title-bar backdrop and forced-dark theme for playback screens.

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'PlaybackAmbientProcessor.dart';
import 'SourceNativePlayerView.dart';

/// Forces dark glass and Cupertino themes for a playback screen subtree.
/// Sheets presented with a context below this (GlassModalSheet captures themes) are dark too.
class PlaybackDarkTheme extends StatelessWidget {
  final Widget child;

  const PlaybackDarkTheme({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return GlassTheme(
      data: GlassThemeData.of(context).copyWith(brightness: Brightness.dark),
      child: CupertinoTheme(
        data: CupertinoTheme.of(context).copyWith(brightness: Brightness.dark),
        child: child,
      ),
    );
  }
}

/// Solid black title-bar area (status bar + toolbar) that fades in a dark frosted
/// layer sampled live from the upper band of the playing video.
class PlaybackNavigationBarBackdrop extends StatelessWidget {
  final SourceNativePlayerController controller;
  final double height;

  const PlaybackNavigationBarBackdrop({
    super.key,
    required this.controller,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ColoredBox(
        color: CupertinoColors.black,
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
                      buildPlaybackAmbientStrip(
                        video: video,
                        fromTop: true,
                        fraction: 0.42,
                        sigmaX: 24,
                        sigmaY: 18,
                        saturation: 1.25,
                        brightness: 0,
                        contrast: 1.05,
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: <Color>[
                              Color(0xD6000000),
                              Color(0xC2000000),
                            ], // black 0.84 -> 0.76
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
