# BgmOnboarding

The Android first-launch flow and the standalone recommended source installer
share a catalog, selection UI and sequential installer. The public entry points
are exported by `lib/modules/BgmOnboarding/BgmOnboarding.dart`.

## First launch

`MainTabShell` checks `OnboardingPreferences.hasCompletedOnboarding` after its
first frame and on resume. A single check stays active while the sheet is open.
The optional launch-time app and module update checks run once after completion.

`OnboardingPage.show(context)` opens a large, non-dismissible glass sheet.
Tapping the backdrop, dragging down and using Android Back cannot dismiss it.
The user can swipe horizontally or use the navigation buttons to move through
the welcome, network proxy and recommended module pages. The three illustrations
are bundled under `lib/modules/BgmOnboarding/resources/`.

Only “跳过” on the third page or the final action in the installation popup
calls `markCompleted()`. It saves `BgmOnboarding.hasCompletedOnboarding` in
shared preferences before the sheet closes. The flag defaults to false and
`reset()` removes it. Skipping remains available if the catalog is unavailable.

## Recommended modules

Both the “源” tab's add menu and its empty-state menu offer “安装推荐模块”.
`PresetModulesSheet.show(context)` opens just the selector. It can be dismissed
and leaves onboarding preferences unchanged.

- `PresetModuleClient` fetches [preset_list.json](https://raw.githubusercontent.com/MSTAT-Lseng/bgm_downloader_modules/master/preset_list.json)
  with Dio. The catalog and icon loader apply `BgmCore.URLRewriteCenter`.
  Download and icon URLs expand `${versionName}`, `${versionCode}` and
  `${package}`. HTTP icon URLs are upgraded to HTTPS.
- The selector loads the catalog and the installed version snapshot in parallel.
  It lists stable and beta entries separately. “全选” covers both groups and
  excludes packages whose installed version code is equal to or higher than the
  catalog version. Older versions show “可更新”.
- `MainTabShell` supplies the installed snapshot and installer. It passes the
  expected package name to `SourceUpdateClient.downloadAndInstall` and uses the
  shared `SourceModuleStore`. This keeps package validation and installation in
  `BgmSourceModule` without a direct dependency from `BgmOnboarding`.
- A non-dismissible progress popup reports each attempt and lists failures.
  A batch with any successes refreshes the Sources tab once. “返回重选” reads
  installed versions again and retains only selections still eligible for
  installation, without another catalog request.

## Launch recommendation checks

`OnboardingPreferences` records the initial recommended catalog and remembers
modules declined in later launch prompts (`BgmOnboarding.knownPresetPackages`,
`BgmOnboarding.pendingPresetPackages`, `BgmOnboarding.ignoredPresetPackages`).
`RecommendedModuleLaunchChecker` fetches only newly published modules that are
not installed.
