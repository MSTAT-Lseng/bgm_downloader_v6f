# BgmDownload

## Status

Implemented and wired into `MainTabShell` (entry buttons on the Favorites tab and native playback screen).

## Responsibility

Manages local video caching and downloaded media on Android:
- The batch selection sheet opens on the active line and preselects the playing episode if it belongs to that line and has not been downloaded. Completed episodes remain visible and cannot be selected, including through Select All. It listens to `DownloadManager` to refresh episode status badges live while open.
- Persistent download queue (`<applicationSupportDirectory>/BgmDownloader/Downloads/`) respecting `BgmCore.PlaybackPreferences.maxConcurrentDownloads` (`1`, `3`, or `5`; default `3`).
- Ephemeral `Dio` HTTP downloader supporting direct video files and HLS (`m3u8`) playlists (master variant selection by highest `BANDWIDTH`, AES-128 CBC decryption via `cryptography`, `#EXT-X-MAP` fMP4 passthrough, and lossless MPEG-TS-to-MP4 remuxing with fake-header stripping and `.ts` fallback).
- Three-section download management UI (`正在下载`, `待下载`, `已下载` including failed items) with top pill filter bar (reserving semibold widths to prevent neighbor shifts), throttled 150ms progress updates, retry/cancel, swipe/context menus, and completed-video actions (save to gallery, save to system files, share, delete, and host-injected offline playback).

## Android Native Media Integration

Zero extra dependencies are added; all native media operations live in `android/app/src/main/kotlin/m20/bgm/downloader/v5/VideoMediaHelper.kt` and `MainActivity.kt`:
- **HLS / TS / M2TS remuxing** (`m20.bgm.downloader.v5/download_media`, method `remuxHLS`): uses `MediaExtractor` + `MediaMuxer` with an aligned `MediaDataSource` (stripping fake headers and 4-byte M2TS timestamps on the fly, with a stripped temp `.ts` fallback). Falls back to assembled fMP4 or stripped `.ts` if native remuxing fails.
- **Save to gallery** (`saveVideoToGallery`): inserts compatible MP4 files directly into `MediaStore.Video.Media` (`Movies/番剧下载`, no runtime permission on Android 10+; `WRITE_EXTERNAL_STORAGE` `maxSdkVersion="28"` + `MediaScannerConnection` on Android 9 and below). For transport streams, attempts lossless MP4 remuxing into a temporary file first; when remuxing fails or the audio/video track is incompatible with MP4, fails cleanly and suggests "保存到系统文件". Original downloads remain untouched.
- **Save to system files** (`m20.bgm.downloader.v5/file_picker`, method `saveFile`): streams the file in 64 KiB chunks into a user-selected SAF `ACTION_CREATE_DOCUMENT` URI with no 64 MiB cap.
- **Share** (`m20.bgm.downloader.v5/share`, method `shareFile`): copies the video to a friendly-named file under `cacheDir/BgmDownloadShare` and shares it via the existing `FileProvider`.

## Structure

- `lib/modules/BgmDownload/BgmDownload.dart` — module barrel file.
- `lib/modules/BgmDownload/src/`
  - `BgmDownload.dart` — module version and logger.
  - `DownloadError.dart` — localized Chinese error descriptions and cancellation sentinel.
  - `DownloadModels.dart` — catalog, resolution, filter, and persisted task models.
  - `HLSPlaylistParser.dart` — RFC 8216 master/media playlist parser (`#EXT-X-KEY`, `#EXT-X-MAP`, `#EXT-X-BYTERANGE`, `#EXT-X-DISCONTINUITY`, `#EXT-X-ENDLIST` check).
  - `HLSTSMuxer.dart` — transport stream probing, fake-header stripping, TS concatenation fallback, and native `MediaMuxer` bridge.
  - `VideoStreamDownloader.dart` — ephemeral `Dio` streaming direct/HLS downloader with `URLRewriteCenter` support and AES-128 decryption.
  - `DownloadManager.dart` — `ChangeNotifier` queue scheduler, persistence, startup recovery, deduplication, throttled progress broadcast stream, and `PlaybackPreferences` listener.
  - `PhotoVideoSaver.dart` — gallery save, SAF system file export, and `FileProvider` share staging.
  - `DownloadSelectionSheet.dart` — opaque grouped-background modal sheet with line menu and multi-select episode list.
  - `DownloadStatusFilterBar.dart` — top pill filter bar with live counts and reserved semibold widths.
  - `DownloadTaskTile.dart` — row rendering active progress, queued, completed menu, and failed retry/delete states with swipe and context menu actions.
  - `DownloadListPage.dart` — download management page with staged gallery save progress dialog and file actions.
- `test/modules/BgmDownload/BgmDownload_test.dart` — unit tests for playlist parsing, transport stream probing and missing-video rejection, and queue deduplication/recovery.

## Dependencies

- `BgmCore`
- `BgmLogger`
- Approved libraries: `dio`, `cryptography`, `path_provider`, `liquid_glass_widgets`, `cupertino_ui`, `material_ui`

## Public API

- `DownloadManager({rootDirectory, playbackPreferences, streamResolver, downloader})` — `tasks`, `progressStream`, `prepare()`, `setStreamResolver(...)`, `existingStatus(...)`, `enqueueBatch(...)`, `cancelTask(id)`, `retryTask(id)`, `removeTask(id)`, `localFile(task)`.
- `showDownloadSelectionSheet(...)` / `DownloadSelectionSheet`.
- `DownloadListPage(manager, onPlayVideo)`.
- `PhotoVideoSaver` — `save(...)`, `openAppSettings()`, `saveToSystemFiles(...)`, `shareVideo(...)`, `friendlyFileNameFor(...)`, `mimeTypeForExtension(...)`.
- Models: `DownloadCatalogEpisode`, `DownloadCatalogLine`, `DownloadExistingEpisodeStatus`, `DownloadResolvedStream`, `DownloadStreamResolution`, `DownloadStreamResolver`, `DownloadActivePhase`, `DownloadTaskState`, `DownloadStatusCategory`, `DownloadFilter`, `DownloadTaskRecord`, `DownloadTaskProgressEvent`, `DownloadError`, `DownloadCancelledException`, `formatDownloadBytes`.

## Validation Policy

Only syntax and static analysis checks (`dart format --output=none --set-exit-if-changed`, `flutter analyze`) are run by default. Building and running tests require explicit user approval.
