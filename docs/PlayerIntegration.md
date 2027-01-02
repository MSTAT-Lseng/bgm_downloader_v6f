# Player Integration

`BgmSourceModule` is expected to use `video_player` for playback with `chewie`
as the control layer. This replaces the iOS project's FSPlayer (FFmpeg) kernel.

## Status

Implemented in `lib/modules/BgmSourceModule/src/SourceNativePlayerView.dart` and
`lib/modules/BgmSourceModule/src/SourcePlaybackPage.dart` using `video_player`
with `chewie` (`showControls: false`) and a custom FSPlayer-inspired control
panel matching `bgm_downloader_v6i`'s `BGMSourcePlayerHost`.

## Custom Player Panel

- **Title bar**: edge-to-edge translucent bar (`rgba(0,0,0,0.65)`) shown only in
  landscape/fullscreen layout (hidden in portrait embedded layout), with
  safe-area padded text, `15px` landscape font size, and a 44×44 back button in
  fullscreen.
- **Playback control bar**: edge-to-edge translucent single-row bar
  (`rgba(0,0,0,0.7)`) with play/pause (44×44), flexible custom slim scrubber
  (44px touch height, drag/tap/semantics support, RTL-aware, pending-seek guard),
  tabular timestamps (`mm:ss` / `h:mm:ss`), fullscreen-only / tablet-landscape
  speed menu (`0.5×`–`2×` via `GlassMenu`, persisted across episodes and
  fullscreen transitions), and fullscreen toggle (44×44). Controls auto-hide
  after 4 seconds while playing and stay visible while paused, scrubbing,
  browsing the speed menu, or using accessible navigation.
- **Fullscreen layout**: landscape presentation using Chewie's
  `routePageBuilder` with `SystemUiMode.immersiveSticky`, safe-area inset bar
  content, screen wake lock (`allowedScreenSleep: false`), responsive status
  overlay (`124px` portrait / `172px` landscape), and deferred controller
  disposal when stopping from fullscreen.
- **Gestures** — A single tap toggles the bars. Holding the video for 0.5 seconds
  applies the configured temporary rate. Release, cancellation, pause, completion,
  backgrounding or fullscreen transitions restore the selected speed. Double-tapping
  the left or right half seeks backward or forward by the configured interval.
  Both player layouts and their feedback badges follow [PlaybackPreferences](BgmCore.md)
  as Settings or imports change them. Brightness, volume and horizontal-pan seek
  gestures are not implemented.

## Approved libraries

- `video_player` — platform playback surface (Android: ExoPlayer / Media3 via
  `video_player_android`).
- `chewie` — playback surface hosting, fullscreen route/orientation handling,
  and wake lock underneath the custom control panel.

No other playback dependency is approved.

## Differences from FSPlayer

| Concern | iOS FSPlayer | Android `video_player` + `chewie` |
| --- | --- | --- |
| Playback kernel | FFmpeg, statically linked | Platform player (ExoPlayer / Media3 on Android) |
| Codec coverage | Broad, including formats the platform player may not support | Limited to what the platform player supports |
| Custom HTTP headers | Full control per request | Supported through the `httpHeaders` option of the controller's data source |
| Cookies | Filtered per source and passed as a `Cookie` header | Must be assembled into the `Cookie` request header for the resolved stream |
| Picture in Picture | Built into the bridge | Not provided by `chewie`; needs a separate approved plugin |
| Speed menu | Custom menu in the bridge | Custom `GlassMenu` speed button shown in landscape/fullscreen |
| Long-press / double-tap | Configurable via Settings | Configurable via Settings, defaulting to 2× and 10 seconds |
| Pan gestures (brightness / volume / seek) | Implemented in the bridge | Not implemented |
| Licensing | LGPL-2.1-or-later (FFmpeg) | Permissive (BSD/MIT); no relinking obligation from the player itself |

Because the playback kernel changes, stream URLs that FSPlayer could play may
fail on Android. Source module authors should expect stricter codec and
container requirements; see the source module developer guide for the video
stage contract.

## Integration contract (planned)

- The player stays fixed while the line menu and episode list scroll together.
  Only an episode tap starts a new selection. Browsing another group leaves the
  current player and any pending stream resolution intact.
- The player view owns the `VideoPlayerController` and the `ChewieController`.
  Public playback API is called on the main isolate.
- Creation takes a stream URL (or local file path) plus the resolved headers,
  effective `User-Agent`, and per-source cookies.
- Header names must be HTTP tokens; values containing control characters are
  rejected. Duplicate case-insensitive names are rejected.
- Duration must be positive and finite before seeking is enabled.
- Player notifications and delayed callbacks are checked against both player
  identity and generation so a disposed controller never updates the UI.
- The selected playback rate stays with the host across episode changes and
  fullscreen transitions (initially 1).

## Validation Policy

Only syntax/file-format checks are performed by default. Building and running
tests require explicit user approval.
