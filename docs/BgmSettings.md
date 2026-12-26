# BgmSettings

## Status

`SettingsPage` includes app information, manual and automatic update checks,
miscellaneous tools, import/export actions, and logging controls. The official
website link and open-source group are still planned.

## Responsibility

The `关于应用` group displays the installed version and build number and offers
"检查更新". The `杂项` group holds "URL 重写", "自动检查更新", and "清理 WebView 缓存".
The Logs group controls logging, the log viewer, export, and retention in hours.

## Structure

- `lib/modules/BgmSettings/BgmSettings.dart` — module barrel file.
- `lib/modules/BgmSettings/src/BgmSettings.dart` — module namespace and version constant.
- `lib/modules/BgmSettings/src/SettingsPage.dart` — settings groups and manual check state.
- `lib/modules/BgmSettings/src/AppUpdateManifest.dart` — `AppVersion`, the `AppUpdateManifest` JSON model, and `compareAppUpdate(manifest, currentVersion, currentBuild)`.
- `lib/modules/BgmSettings/src/AppUpdateClient.dart` — `AppUpdateClient` (manifest fetch) and `AppUpdateError`.
- `lib/modules/BgmSettings/src/AppUpdatePreferences.dart` — the "自动检查更新" flag (`BgmSettings.autoCheckUpdate`, default `true`).
- `lib/modules/BgmSettings/src/AppUpdateAlert.dart` — the shared dialog builders used by both the manual and the launch-time check.
- `lib/modules/BgmSettings/src/AppUpdateAutoChecker.dart` — the launch-time check.
- `lib/modules/BgmSettings/src/OpenSourceLicensesPage.dart` — the pushed "开源许可证" page listing the app's own license and the third-party project licenses, plus the pushed full-text page.
- `lib/modules/BgmSettings/resources/` — bundled license texts:
  `GPLv3.txt` (this app) plus the licenses of the pinned third-party packages.
  The Android port must bundle the license texts of the Dart packages it actually
  ships (`video_player`, `chewie`, `dio`, `html`, `archive`, `yaml`,
  `liquid_glass_widgets`) instead of the iOS dependency set.
- `test/modules/BgmSettings/` — manifest, client, launch check, and settings widget tests.
- `ServerConfig/app-update.json.example` — sample remote manifest published on the update server.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for the update manifest, `shared_preferences` for the launch preference,
  and `liquid_glass_widgets` for the UI
- The Android host supplies package metadata and opens external links.

## Public API

- `SettingsPage` accepts `updateClient`, `updatePreferences`, and `onOpenExternalURL`.
  The app shares a client between launch and manual checks so overlapping checks
  use one request. The log viewer uses `logStore` or `LogFileStore.shared`.
- `SettingsPage.importExportActions` optionally supplies `onExport` and `onImport`
  callbacks. The app layer owns the `ImportExportCoordinator` and keeps this
  module independent from `BgmImportExport`.
- `SettingsPage.miscActions` — optional `onOpenURLRewrite` and `onClearWebViewCache`
  closures supplied by the app layer. The auto-check switch remains visible
  even when both callbacks are absent.
- `AppUpdateClient(manifestURL, dio, userAgent, maxManifestBytes)` and
  `checkForUpdate(currentVersion, currentBuild)` → `AppUpdateCheckResult`.
- `InstalledAppVersion.read()` gets `versionName` and `versionCode` from the installed
  APK through `getInstalledAppVersion` on `m20.bgm.downloader.v5/app_info`.
- `AppUpdatePreferences.shared` exposes `isAutoCheckEnabled` and `setAutoCheckEnabled(...)`.
- `AppUpdateAutoChecker(client, onOpenExternalURL, preferences)` provides `checkOnLaunch(context)`.

## Integration

- The Android manifest is `https://mstat.top/bgm_downloader/update_v6/android.json`.
  The request uses `URLRewriteCenter`, a 20-second timeout for each network phase,
  and a streaming size limit. The app passes the accepted download URL directly
  to its existing `external_url` channel.
- Tapping "检查更新" requests the manifest, shows "正在检查…" on the row while the
  request is in flight (the row is not selectable during that time), and then presents
  a dialog. An up-to-date app shows "已是最新版本". A newer build shows the changelog plus
  "稍后" / "立即更新", where "立即更新" opens `downloadURL` in the system browser. Failures
  show "检查更新失败" with the error description. An update is reported when the remote
  `version` is newer, or when the versions are equal and the remote `build` is greater
  than the installed one.
- The `杂项` group holds the "自动检查更新" switch (default on) and optional "URL 重写" and
  "清理 WebView 缓存" rows. Tapping "清理 WebView 缓存" presents a confirmation sheet and
  invokes `onClearWebViewCache` (wired to `SourceWebViewDataStore.shared.clearAllData()`).
- `MainTabShell` schedules one check after its first frame. A disabled switch
  skips the request. Only a newer release opens the shared "发现新版本" dialog,
  and only while the shell route is current. Failures stay silent on launch.

## Update manifest

`ServerConfig/app-update.json.example` is the sample file published on the remote server.
It must be served over HTTP(S) and is parsed as JSON:

| Field | Required | Notes |
| --- | --- | --- |
| `version` | yes | Numeric `major[.minor[.patch]]` with optional `v` or `V` prefix. Comparison ignores `-` and `+` suffixes. |
| `build` | no | Integer compared only for matching versions when both builds are known |
| `releaseNotes` | no | Free-form changelog text shown in the dialog |
| `downloadURL` | yes | `http`/`https` link opened when the user accepts the update |

Unknown fields are ignored. An invalid `version` or a non-HTTP(S) `downloadURL`
rejects the whole manifest. Responses larger than 64 KiB are rejected.

## Logs group

- Below the log viewer entry, the retention row displays a label naming the hour
  unit and a minus / number / plus control. Each tap changes the limit by one hour (minimum one),
  saves it through the injected log store, and triggers expiration cleanup.
  The default is 24 hours; previously saved user preferences remain in effect.
- The "启用日志" row holds a switch. Turning it off deletes every existing log
  file, blocks the "查看日志" row from selection, and disables the retention
  stepper until logging is turned back on. Turning it on restores both rows.

## Remaining planned settings

- The app layer supplies `https://mstat.top/bgm_downloader/` for the official
  website link. Selecting it opens the system browser.
- The "开源" group follows the Logs group and holds "前往 GitHub 主页", which opens
  `https://github.com/MSTAT-Lseng/bgm_downloader_v6i` in the system browser, and
  "开源许可证", which pushes a read-only page listing the app's own GPLv3 license
  plus the licenses of the pinned third-party packages. Each row pushes a read-only,
  scrollable page with the full license text bundled under `resources/`. The bundled
  texts must be verbatim copies of the license files shipped by the pinned dependency
  versions; update them together with those pins. A missing resource shows
  "未找到许可证全文。" instead of an empty page.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
