# BgmCore

## Status

`PlaybackPreferences`, `URLRewriting` and `URLRewriteCenter` are implemented.

## Responsibility

Shared foundation types and utilities used by feature modules. It contains no
feature-specific business logic. The generic URL rewrite hook that feature
modules call before outgoing non-WebView requests belongs here.

## Structure

- `lib/modules/BgmCore/BgmCore.dart` — module barrel file.
- `lib/modules/BgmCore/src/PlaybackPreferences.dart` — shared player gesture options and persistence.
- `lib/modules/BgmCore/src/URLRewriting.dart` — generic URL rewrite hook.
- `test/modules/BgmCore/` — playback preference tests.

## Dependencies

Flutter foundation and `shared_preferences`.

## Public API

- `PlaybackPreferences.shared` loads before the first frame. `update` saves
  the three options together under `BgmCore.playback` and notifies listeners
  once on change. Invalid local values fall back to the default for each option.
- `LongPressPlaybackRate` supports 1.5×, 2× (default) and 3×.
  `DoubleTapSeekDuration` supports 10 (default), 20, 30, 45 and 90 seconds.
  `ConcurrentDownloadLimit` supports 1, 3 (default) and 5 concurrent downloads.
- `URLRewriting` — interface with `rewrittenURL(Uri url) -> Uri`.
- `URLRewriteCenter` — process-wide hook (`install(...)` and `rewrite(...)`)
  returning the original URL when no rewriter is installed.

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
