# Player Integration

`BgmSourceModule` is expected to use `video_player` for playback with `chewie`
as the control layer. This replaces the iOS project's FSPlayer (FFmpeg) kernel.

## Status

Implemented in `lib/modules/BgmSourceModule/src/SourceNativePlayerView.dart` and
`lib/modules/BgmSourceModule/src/SourcePlaybackPage.dart` using `video_player`
with `chewie` controls.

## Approved libraries

- `video_player` — platform playback surface (Android: ExoPlayer / Media3 via
  `video_player_android`).
- `chewie` — player controls, fullscreen handling, playback speed, and theming
  on top of `video_player`.

No other playback dependency is approved.

## Differences from FSPlayer

| Concern | iOS FSPlayer | Android `video_player` + `chewie` |
| --- | --- | --- |
| Playback kernel | FFmpeg, statically linked | Platform player (ExoPlayer / Media3 on Android) |
| Codec coverage | Broad, including formats the platform player may not support | Limited to what the platform player supports |
| Custom HTTP headers | Full control per request | Supported through the `httpHeaders` option of the controller's data source |
| Cookies | Filtered per source and passed as a `Cookie` header | Must be assembled into the `Cookie` request header for the resolved stream |
| Picture in Picture | Built into the bridge | Not provided by `chewie`; needs a separate approved plugin |
| Speed menu | Custom menu in the bridge | `chewie` playback speed control |
| Gestures (brightness / volume / seek) | Implemented in the bridge | Not provided; would need custom gesture handling on top of `chewie` |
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
