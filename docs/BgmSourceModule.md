# BgmSourceModule

## Status

Implemented (backend store/update client, WebView progress bar, global WebView data store with disk-backed `sessionStorage` bridge, in-app WebView fallback page, source icon loader, source tile, source management page, source detail page, watch sheet, native `video_player` + `chewie` player, and playback page). Local `.zip` picking uses an Android `ACTION_OPEN_DOCUMENT` `MethodChannel` (`m20.bgm.downloader.v5/file_picker`).

## Responsibility

Manages installed `.zip` search source modules on device:
- Importing `.zip` packages from local files or remote `http(s)://` URLs.
- Enabling/disabling sources and adjusting their priority sort order.
- Inspecting all 12 basic properties, capability flags, parser compatibility, and publisher signature status.
- Opening the module's official website and developer website.
- Launching cookie verification and clearing per-source persistent storage/cookies.
- Checking `updateUrl` YAML update manifests, verifying optional `sha256` checksums and publisher signatures (`SourceSignatureVerifier.verifyUpdate`), and upgrading installed modules while preserving `isEnabled`, sort order, and persistent storage.
- Uninstalling modules (removing the `.zip` archive, cached icon, and associated `SourcePersistentStore` data).
- Supporting source selection and search for the subject detail watch action in a bottom sheet. Source rows show an icon and name; tapping a source expands indented search results directly below it. The editable keyword stays pinned to the bottom above the safe area or keyboard. Tapping a source again collapses its results; changing the keyword clears previous results, and submitting searches the last selected source.
- Opening a selected search result on an independent screen in the subject detail navigation stack. With native episode parsing, the inline line menu (trailing opposite the `选择集数` header; blue with multiple lines, white with a single line, single down chevron) initially shows the first nonempty group in source order. Choosing another group returns the episode list to the top without interrupting playback or pending resolution. Tapping an episode resolves its stream or opens the in-app WebView if native video parsing is unavailable. Sources without native episode parsing open directly in the WebView. Cookie verification retries the interrupted stage once automatically. Repeated challenges require an explicit retry.

## Structure

- `lib/modules/BgmSourceModule/BgmSourceModule.dart` — module barrel file.
- `lib/modules/BgmSourceModule/src/BgmSourceModule.dart` — module version constant (`1.0.0`).
- `lib/modules/BgmSourceModule/src/SourceModuleError.dart` — localized errors with Chinese display descriptions.
- `lib/modules/BgmSourceModule/src/SourceModuleModels.dart` — `SourceCapabilitySummary`, `SourceSignatureMode`, `InstalledSourceRecord`, `SourceInstallOutcome`, `SourceStorageUsageSummary`, `SourceRemoteUpdateManifest`, `SourceUpdateCheckResult`.
- `lib/modules/BgmSourceModule/src/SourceModuleStore.dart` — file-backed store managing `index.json`, `Packages/`, `Icons/`, and `SourceParserSession` instantiation.
- `lib/modules/BgmSourceModule/src/SourceUpdateClient.dart` — remote `.zip` downloader and `updateUrl` YAML update checker/installer.
- `lib/modules/BgmSourceModule/src/SourceLaunchUpdates.dart` — `SourceLaunchUpdate` model and `SourceUpdateClient` extension for sampled launch checks and sequential silent updates.
- `lib/modules/BgmSourceModule/src/SourceIconLoader.dart` — local/remote icon loader with downsampling and memory caching.
- `lib/modules/BgmSourceModule/src/SourceModuleTile.dart` — single-column source row with icon, metadata, capability badges, and enable switch.
- `lib/modules/BgmSourceModule/src/SourceManagementPage.dart` — entry page for the `源` tab (import menu, reorder mode, swipe actions, empty state).
- `lib/modules/BgmSourceModule/src/SourceDetailPage.dart` — inset-grouped detail page for inspecting metadata, triggering cookie verification, checking updates, clearing persistent storage, or uninstalling.
- `lib/modules/BgmSourceModule/src/SourceWatchSheet.dart` — bottom-sheet source selection with cached icons, per-source sessions and inline results, a keyboard-aware bottom search field, result selection callback, and verification/retry flow.
- `lib/modules/BgmSourceModule/src/PlaybackAmbientProcessor.dart` — live ambient lighting helpers (`PlaybackAmbientColors`, `PlaybackAmbientVideoBuilder`, `PlaybackMirroredVideoStrip`, `buildPlaybackAmbientStrip`) and `PlaybackAmbientLightView`, drawn by re-rendering the playing video texture mirrored vertically, blurred, and color-adjusted (no frame capture).
- `lib/modules/BgmSourceModule/src/PlaybackNavigationBarView.dart` — `PlaybackDarkTheme` (forcing dark glass/Cupertino themes for playback screens and sheets presented from them) and `PlaybackNavigationBarBackdrop` (solid black title-bar area fading in a dark frosted backdrop from the upper video band).
- `lib/modules/BgmSourceModule/src/SourcePlaybackPage.dart` — fixed native player with a light status bar, black title-bar area with live dark frosted backdrop, fixed dark-gray bottom canvas with a backlit glow from the lower video band, an inline line-selection menu trailing the `选择集数` header (blue with multiple lines, white with a single line, single down chevron), translucent episode cards, and optional top-right download action (`SourcePlaybackDownloadContext`, opening the download sheet in dark mode). Playback indicators, retries, and manual WebView fallback use the original group and episode indices even while another group is displayed.
- `lib/modules/BgmSourceModule/src/SourceOfflinePlayerPage.dart` — offline local file player backed by `SourceNativePlayerView` with the same dark theme, live dark frosted title-bar backdrop, dark-gray bottom canvas, backlit ambient glow, and translucent metadata cards.
- `lib/modules/BgmSourceModule/src/SourceNativePlayerView.dart` — internal player view built on `video_player` + `chewie`, supporting both HTTP(S) streams and local `file://` files, and exposing the orientation hook used by the app layer for fullscreen playback.
- `lib/modules/BgmSourceModule/src/SourceWebViewDataStore.dart` — global persistent WebView data store shared across source browser WebViews (cookies, `localStorage`, `IndexedDB`, and disk-backed `sessionStorage`), isolated from `SourcePersistentStore` and other in-app requests, and unaffected by module uninstallation. Exposes `clearAllData()`.
- `lib/modules/BgmSourceModule/src/SourceBrowserPage.dart` — in-app WebView fallback for non-native search, episode, and video stages backed by `SourceWebViewDataStore.shared`, preserving HTTP request method, headers, and body while injecting module-declared user scripts (`webView.scripts`) and persistent `sessionStorage` bridging without syncing cookies with `SourcePersistentStore`.
- `lib/modules/BgmSourceModule/src/WebViewProgressBar.dart` — frame-eased progress bar for WebView loading.
- `lib/modules/BgmSourceModule/resources/` — bundled player status images (`player_select_episode.png`, `player_load_failed.png`).
- `test/modules/BgmSourceModule/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `BgmSourceParser`
- `video_player` + `chewie` for playback. The player receives the sanitized resolved headers, effective User-Agent, and per-source cookies.
- `flutter_inappwebview` for the browser fallback, cookie verification, and the shared WebView data store.
- `dio` for downloads, `yaml` for update manifests, `archive` for packages.

## Planned public API

- `SourceModuleStore`:
  - `defaultDirectoryURL` — `<app data>/BgmDownloader/SourceModules/`.
  - `listSources(onlyEnabled:)` → `List<InstalledSourceRecord>`
  - `source(forPackageName:)`
  - `localIconData(forPackageName:)`
  - `installedArchiveData(forPackageName:)` — raw `.zip` bytes of the installed archive, used by import/export backups.
  - `loadPackage(forPackageName:, validateCompatibility:, verifyCryptographicSignature:)`
  - `makeSession(forPackageName:, httpTransport:, runtimeConfiguration:)`
  - `makeEnabledSessions(httpTransport:, runtimeConfiguration:)`
  - `installOrUpdate(zipData:)` / `installOrUpdate(fromLocalFileURL:)`
  - `setEnabled(enabled, forPackageName:)`
  - `moveSource(from:, to:)`
  - `storageUsage(forPackageName:)` — includes key count, cookie count, and whether headless WebView authorization is recorded (`hasHeadlessWebViewAuthorization`).
  - `clearPersistentData(forPackageName:)` — clears saved key-value entries, cookies, and resets persisted headless WebView authorization.
  - `uninstall(packageName:)` → whether an entry existed (removes the `.zip` archive, cached icon, persistent storage, cookies, and headless WebView authorization).
- `SourceUpdateClient`:
  - `downloadZip(fromURLString:)` / `downloadZip(from:)`
  - `downloadAndInstall(from:, expectedPackageName:, in:)` — downloads a remote `.zip`, verifies its cryptographic signature (when signed) and optional `expectedPackageName`, and installs/updates it via `SourceModuleStore` (enforcing publisher signature pinning on upgrades).
  - `checkForUpdate(for:, currentParserVersion:)`
  - `performUpdate(for:, using:, in:)`
  - `SourceLaunchUpdate` retains a checked installed record and remote manifest.
  - `checkForLaunchUpdates(installed, random:)` samples up to five installed sources that declare `updateURL` (including disabled sources); failures are logged and omitted, and results are sorted by `sortOrder`.
  - `performLaunchUpdates(updates, store:, isCancelled:)` sequentially applies confirmed updates and returns successful records.
- `SourceManagementPage(store, updateClient, onInstallRecommendedSources)` — root UI for the `源` tab; exposes `reloadSources()` and `importSource(fromLocalFileURL:)`. When `onInstallRecommendedSources` is provided, the add menu and empty-state action sheet include "安装推荐模块".
- `SourceDetailPage(record, store, updateClient, onDidUpdateRecord, onDidUninstall)` — detail and maintenance UI for one installed source.
- `SourceWatchSheet(keyword, store)` — watch flow entry, presented by the app layer as a half/large liquid glass bottom sheet transitioning to solid `systemGroupedBackground` when expanded (inheriting dark-mode locks from the detail page) with a grabber and a close button; source group cards use a translucent surface while the sheet is collapsed/glass and switch to the default opaque grouped card fill when expanded. The app layer injects the shared source store and subject display title through `onWatchTapped`; no dependency on `BgmSubjectDetail` is introduced. `onSelectResult` supplies the existing `SourceParserSession` and selected `SourceSearchItem`, and `onOpenWebView` supplies the in-app WebView page when a source falls back to WebView during search; the app layer dismisses the source sheet and pushes the destination on the detail screen's navigation stack. Without host callbacks, the sheet presents playback or the in-app WebView full-screen instead of inside the draggable sheet.
- `SourcePlaybackPage(session, item, onRequestDownload)` — native playback and episode selection for a search result; `SourcePlaybackPage.makeDestination(session, item, onRequestDownload)` routes directly to the in-app WebView when native episode parsing is not configured, or returns a `SourcePlaybackPage` otherwise.
- `SourceOfflinePlayerPage(file, seriesTitle, episodeTitle, sourceInfo, fileSizeBytes)` — local offline video playback UI backed by `SourceNativePlayerView`.
- `SourceWebViewDataStore`:
  - `shared` — global persistent store used by `SourceBrowserPage` (isolated from `SourcePersistentStore` and the global cookie jar).
  - `websiteDataStore` — underlying WebView data store.
  - `clearAllData()` — clears all global WebView cookies, `localStorage`, `IndexedDB`, `sessionStorage`, and website caches.

## Validation Policy

Only syntax/file-format checks are run by default. Building and running tests require explicit user approval.
