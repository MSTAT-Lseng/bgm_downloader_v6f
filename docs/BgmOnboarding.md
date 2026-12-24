# BgmOnboarding

`BgmOnboarding` is planned to implement the non-dismissible, three-page first-launch onboarding sheet.

## Status

Skeleton only. Files contain `TODO` placeholders; no behavior is implemented.

## Dependencies

- `BgmCore` (uses `URLRewriteCenter` for outgoing catalog and icon requests)
- `BgmLogger`
- `dio` for HTTP, Flutter widgets for the screens

`BgmOnboarding` does not depend on `BgmSourceModule`. The app layer injects the module installation closure backed by `SourceUpdateClient` and `SourceModuleStore`.

## Structure

- `lib/modules/BgmOnboarding/BgmOnboarding.dart` — module barrel file.
- `lib/modules/BgmOnboarding/src/BgmOnboarding.dart` — module version string.
- `lib/modules/BgmOnboarding/src/OnboardingPreferences.dart` — persisted onboarding state.
- `lib/modules/BgmOnboarding/src/PresetModuleModels.dart` — models and errors for the remote preset catalog.
- `lib/modules/BgmOnboarding/src/PresetModuleClient.dart` — network client for the remote preset catalog.
- `lib/modules/BgmOnboarding/src/PresetModuleIconLoader.dart` — asynchronous image loader and cache for recommended module icons.
- `lib/modules/BgmOnboarding/src/OnboardingInfoPage.dart` — reusable scrollable info page used for the Welcome and Network Proxy screens.
- `lib/modules/BgmOnboarding/src/OnboardingPresetModulesPage.dart` — screen 3 page displaying recommended modules from `preset_list.json`.
- `lib/modules/BgmOnboarding/src/OnboardingPage.dart` — non-dismissible 3-page first-launch onboarding controller.
- `lib/modules/BgmOnboarding/src/OnboardingInstallProgressSheet.dart` — modal progress popup displayed while downloading and installing selected preset modules.
- `lib/modules/BgmOnboarding/src/PresetModuleTile.dart` — selectable row displaying a recommended search source module.
- `lib/modules/BgmOnboarding/src/PresetModulesSheet.dart` — standalone dismissible sheet presenting only the recommended modules page.
- `lib/modules/BgmOnboarding/resources/` — welcome illustrations.
- `test/modules/BgmOnboarding/` — placeholder tests.

## Planned public API

- `BgmOnboarding.version` — module version string.
- `OnboardingPreferences` — local-preference-backed persistence using key `"BgmOnboarding.hasCompletedOnboarding"` (defaults to `false`). Provides `hasCompletedOnboarding`, `markCompleted()`, and `reset()`.
- `PresetModuleChannel` — `.stable` (`"稳定版"`) and `.beta` (`"测试版"`).
- `PresetModuleItem` — one entry from `preset_list.json` (`name`, `package`, `versionName`, `versionCode`, `compatible`, `description`, `icon`, `download`). Provides `resolvedDownloadURL` and `resolvedIconURL`, substituting `${versionName}`, `${versionCode}`, and `${package}` placeholders (and upgrading icon `http` URLs to `https`).
- `PresetModuleCatalog` — `{ stable: [PresetModuleItem], beta: [PresetModuleItem] }`.
- `InstalledPresetModuleInfo` / `InstalledPresetModulesProvider` / `PresetModuleInstallState` — compares local installed `versionCode` against remote entries (`.notInstalled`, `.updateAvailable`, `.upToDate`). Up-to-date modules are disabled and excluded from individual selection and "全选"; older installed versions remain selectable for upgrade with a `"可更新"` badge.
- `PresetModuleError` — typed network/decoding/URL resolution errors with Chinese messages.
- `PresetModuleClient` — fetches `preset_list.json` (default: `https://raw.githubusercontent.com/MSTAT-Lseng/bgm_downloader_modules/master/preset_list.json`) through `URLRewriteCenter.rewrite(...)`.
- `OnboardingPage` — three-page paged sheet:
  1. Welcome (`welcome_smile.png`) — app overview cards (calendar, favorites, search sources).
  2. Network Proxy (`welcome_proxy.png`) — proxy notice cards.
  3. Recommended Modules (`welcome_modules.png`) — selectable `stable` and `beta` list with a select-all toggle across selectable items in both groups, refresh/retry, skip, and a modal installation progress popup.
- `PresetModulesSheet` — standalone dismissible bottom sheet presenting only page 3 (no horizontal pager and no pages 1–2), launched from the Sources tab's `+` menu ("安装推荐模块"). Both `OnboardingPage` and `PresetModulesSheet` share the app layer's signature-verifying installer (`SourceUpdateClient.downloadAndInstall`).

## Resources

Welcome illustrations are expected under `lib/modules/BgmOnboarding/resources/`:

- `welcome_smile.png`
- `welcome_proxy.png`
- `welcome_modules.png`

They are not ported yet; the iOS originals live in the source project.

## Presentation & persistence behavior (planned)

- Presented by the app shell as a full-height bottom sheet with no close button and no drag-to-dismiss.
- Checked both when the shell first appears and when the app returns to the foreground, so switching to the background or relaunching before completion keeps the sheet enforced.
- `OnboardingPreferences.markCompleted()` is called only when the user taps "跳过" on page 3 or finishes from the installation progress popup.
- Launch-time automatic app update checking is deferred until onboarding completes so it does not compete with the onboarding sheet.

## Validation Policy

Only syntax/file-format checks are performed by default. Building and running tests require explicit user approval.
