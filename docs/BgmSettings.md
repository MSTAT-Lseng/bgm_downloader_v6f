# BgmSettings

## Status

`SettingsPage` includes app information, import/export actions, update checks,
playback preferences, miscellaneous tools, logging controls and open-source notices.

## Responsibility

The `关于应用` group shows the installed version, build number, and official website link.
The `更新` group follows `导入导出` when available, or `关于应用` otherwise.
It lists "检查更新", "自动检查更新", and "检查模块更新" in that order.
The next group, `播放与下载`, shows "长按播放倍速" (1.5 / 2 / 3 倍),
"双击快进时长" (10 / 20 / 30 / 45 / 90 秒), and "同时下载视频数" (1 / 3 / 5 个).
Each row opens a menu with the current option checked. Settings, the native
player, and the download queue observe the same
[playback preferences](BgmCore.md), including changes from imports.
The optional `杂项` group contains "URL 重写" and "清理 WebView 缓存".
The Logs group controls logging, the log viewer, export, and retention in hours.

## Structure

- `lib/modules/BgmSettings/BgmSettings.dart` — module barrel file.
- `lib/modules/BgmSettings/src/BgmSettings.dart` — module namespace and version constant.
- `lib/modules/BgmSettings/src/SettingsPage.dart` — settings groups and manual check state.
- `lib/modules/BgmSettings/src/AppUpdateManifest.dart` — `AppVersion`, the `AppUpdateManifest` JSON model, and `compareAppUpdate(manifest, currentVersion, currentBuild)`.
- `lib/modules/BgmSettings/src/AppUpdateClient.dart` — `AppUpdateClient` (manifest fetch) and `AppUpdateError`.
- `lib/modules/BgmSettings/src/AppUpdatePreferences.dart` — the "自动检查更新" and "检查模块更新" flags (`BgmSettings.autoCheckUpdate` and `BgmSettings.checkModuleUpdates`, both default `true`).
- `lib/modules/BgmSettings/src/AppUpdateAlert.dart` — the shared dialog builders used by both the manual and the launch-time check.
- `lib/modules/BgmSettings/src/AppUpdateAutoChecker.dart` — the launch-time check.
- `lib/modules/BgmSettings/src/OpenSourceLicensesPage.dart` — the pushed "开源许可证" page listing the app's own license, pinned Dart packages, Android dependencies, bundled JavaScript/QuickJS components, and fonts, plus the pushed full-text page.
- `lib/modules/BgmSettings/resources/` — verbatim license and notice texts for the pinned packages and bundled components shown by the page.
- `test/modules/BgmSettings/` — manifest, client, launch check, and settings widget tests.
- `ServerConfig/app-update.json.example` — sample remote manifest published on the update server.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for the update manifest, `shared_preferences` for the launch preference,
  and `liquid_glass_widgets` for the UI
- The Android host supplies package metadata and opens external links.

## Public API

- `SettingsPage` accepts `updateClient`, `updatePreferences`, `playbackPreferences` and `onOpenExternalURL`.
  The app shares a client between launch and manual checks so overlapping checks
  use one request. The log viewer uses `logStore` or `LogFileStore.shared`.
- `SettingsPage.importExportActions` optionally supplies `onExport` and `onImport`
  callbacks. The app layer owns the `ImportExportCoordinator` and keeps this
  module independent from `BgmImportExport`.
- `SettingsPage.miscActions` — optional `onOpenURLRewrite` and `onClearWebViewCache`
  closures supplied by the app layer. Each callback enables its own row.
  The page hides `杂项` when both callbacks are absent.
- `AppUpdateClient(manifestURL, dio, userAgent, maxManifestBytes)` and
  `checkForUpdate(currentVersion, currentBuild)` → `AppUpdateCheckResult`.
- `InstalledAppVersion.read()` gets `versionName` and `versionCode` from the installed
  APK through `getInstalledAppVersion` on `m20.bgm.downloader.v5/app_info`.
- `main()` awaits `AppUpdatePreferences.shared.prepare()` before `runApp()` so both switches start at their saved positions. Prepare injected stores before displaying Settings as well.
- `SettingsPage` listens to `autoCheckEnabled` and `moduleCheckEnabled`. Each tap updates the shared value immediately. Writes run in order, and only a failure of the latest change for that switch restores the last saved value.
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
- Both "自动检查更新" and "检查模块更新" default to on.
- Tapping "清理 WebView 缓存" presents a confirmation sheet and
  invokes `onClearWebViewCache` (wired to `SourceWebViewDataStore.shared.clearAllData()`).
- `MainTabShell` schedules one check after its first frame (or after onboarding completes). A disabled "自动检查更新" switch
  skips the app update request. Only a newer release opens the shared "发现新版本" dialog,
  and only while the shell route is current. Failures stay silent on launch. Once the app check
  finishes, an enabled "检查模块更新" switch triggers launch-time module update and recommendation
  checks via `BgmSourceModule` and `BgmOnboarding`.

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

## Settings links

- The app layer opens `https://mstat.top/bgm_downloader/` for the official website link through the existing external URL channel. A failed open shows a retry message.
- The "开源" group follows the Logs group and holds "前往 GitHub 主页", which opens `https://github.com/MSTAT-Lseng/bgm_downloader_v6f` in the system browser, and "开源许可证", which pushes a read-only page listing the app's own GPLv3 license plus the licenses and notices of the pinned third-party packages and native components.
- Each row pushes a read-only, scrollable page with the full license text bundled under `resources/`. The bundled texts must be verbatim copies of the license files shipped by the pinned dependency versions. Update them together with those pins. A missing resource shows "未找到许可证全文。".

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
