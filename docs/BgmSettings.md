# BgmSettings

## Status

Partial UI implemented: `SettingsPage` includes the `杂项` (`URL 重写`) and
`日志` (`启用日志`, `查看日志`, `日志保留`) groups backed by `BgmLogger` and
host-supplied callbacks. Remaining groups (`关于应用`, `导入导出`, `自动检查更新`,
`清理 WebView 缓存`, `开源`) remain `TODO`.

## Responsibility

Displays the installed app version and build number, a manual "检查更新" row,
an official website link, an import/export group, a `杂项` group holding the
"URL 重写" entry, "自动检查更新" switch, and "清理 WebView 缓存" action, and a Logs
group to view/export application logs and configure their maximum age in hours. A
switch at the top of the Logs group turns logging on or off.

## Structure

- `lib/modules/BgmSettings/BgmSettings.dart` — module barrel file.
- `lib/modules/BgmSettings/src/BgmSettings.dart` — module namespace and version constant.
- `lib/modules/BgmSettings/src/SettingsPage.dart` — inset-grouped information list with accessibility support, including the optional import/export group.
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
- `test/modules/BgmSettings/` — placeholder tests.
- `ServerConfig/app-update.json.example` — sample remote manifest published on the update server.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for the update manifest request, Flutter widgets for the screens
- Blocked: a platform URL launcher and local preferences plugin are not yet approved

## Planned public API

- `SettingsPage(officialWebsiteURL, packageInfo, logStore, importExportActions)` — the website URL
  is supplied by the app layer; version and build come from the installed package
  metadata (`pubspec.yaml` `version: 6.0.1+6010`); `logStore` defaults to
  `LogFileStore.shared` and backs the pushed log viewer.
- `SettingsPage(officialWebsiteURL, packageInfo, logStore, importExportActions, miscActions, updateClient, updatePreferences)` —
  `updateClient` defaults to `AppUpdateClient()`, which points at
  `AppUpdateClient.defaultManifestURL`; `updatePreferences` defaults to `AppUpdatePreferences.shared`.
- `SettingsPage.miscActions` — optional `onOpenURLRewrite` and `onClearWebViewCache`
  closures supplied by the app layer. Each row (`URL 重写`, `清理 WebView 缓存`) is omitted when
  its corresponding closure is `null`; the `杂项` group itself disappears only when it has no visible
  rows.
- `AppUpdateClient(manifestURL, client, userAgent, maxManifestBytes)` and
  `checkForUpdate(currentVersion, currentBuild)` → `AppUpdateCheckResult`.
- `AppUpdateManifest`, `AppVersion`, `AppUpdateCheckResult`, `AppUpdateError`.
- `AppUpdatePreferences(defaults)` with `isAutoCheckEnabled` / `setAutoCheckEnabled(...)`.
- `AppUpdateAutoChecker(preferences, client, packageInfo)` and
  `checkOnLaunch(presenter)`, which returns `null` when the switch is off.
- `SettingsPage.importExportActions` — `onExport` / `onImport` closures supplied by
  the app layer. The group is omitted entirely when no actions are provided, so this module
  keeps its existing dependency set.

## Integration (planned)

- The app layer supplies `https://mstat.top/bgm_downloader/` as the official
  website. Selecting its row opens the system browser; an open failure displays
  a localized message.
- Tapping "检查更新" requests the manifest, shows "正在检查…" on the row while the
  request is in flight (the row is not selectable during that time), and then presents
  a dialog. Up to date shows "已是最新版本"; a newer build shows the changelog plus
  "稍后" / "立即更新", where "立即更新" opens `downloadURL` in the system browser. Failures
  show "检查更新失败" with the error description. An update is reported when the remote
  `version` is newer, or when the versions are equal and the remote `build` is greater
  than the installed one.
- The `杂项` group holds the "自动检查更新" switch (default on) and optional "URL 重写" and
  "清理 WebView 缓存" rows. Tapping "清理 WebView 缓存" presents a confirmation sheet and
  invokes `onClearWebViewCache` (wired to `SourceWebViewDataStore.shared.clearAllData()`).
  While the auto-check switch is on, the app checks once on every launch: the app layer
  calls `AppUpdateAutoChecker.checkOnLaunch(presenter)` with the root navigator. Only a
  newer build is surfaced, using the same "发现新版本" dialog as the manual check; an
  up-to-date result, a failure, and a missing presenter all stay silent. Nothing runs at
  launch while the switch is off.
- The iOS endpoint is `https://mstat.top/bgm_downloader/update_v6/ios.json`. The
  Android manifest URL (`AppUpdateClient.defaultManifestURL`) is not decided yet and
  must point at an Android-specific file, e.g. `.../update_v6/android.json`.

## Update manifest

`ServerConfig/app-update.json.example` is the sample file published on the remote server.
It must be served over HTTP(S) and is parsed as JSON:

| Field | Required | Notes |
| --- | --- | --- |
| `version` | yes | `major[.minor[.patch]]`, optional `v` prefix |
| `build` | no | Integer build number; compared only when `version` matches |
| `releaseNotes` | no | Free-form changelog text shown in the dialog |
| `downloadURL` | yes | `http`/`https` link opened when the user accepts the update |

Unknown fields are ignored. An invalid `version` or a non-HTTP(S) `downloadURL`
rejects the whole manifest. Responses larger than 64 KB are rejected.

## Logs group (planned)

- Below the log viewer entry, the retention row displays a label naming the hour
  unit and a minus / number / plus control. Each tap changes the limit by one hour (minimum one),
  saves it through the injected log store, and triggers expiration cleanup.
  The default is 24 hours; previously saved user preferences remain in effect.
- The "启用日志" row holds a switch. Turning it off deletes every existing log
  file, blocks the "查看日志" row from selection, and disables the retention
  stepper until logging is turned back on. Turning it on restores both rows.
- The "导入导出" group holds "导出数据" and "导入数据" rows. Both delegate to the app
  layer; see [BgmImportExport.md](BgmImportExport.md) for the archive format and rules.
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
