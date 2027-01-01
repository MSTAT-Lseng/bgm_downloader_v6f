# AGENTS.md

This file is the short, entry-level guide for AI agents. Keep it under 200 lines.

## Project

- Android app, Flutter (Dart 3) + Material, developed on Windows. Only the Android
  target is supported; desktop and iOS are out of scope (iOS already exists as the
  native project `bgm_downloader_v6i`).
- Package name / application ID: `m20.bgm.downloader.v5`; display name: 番剧下载.
- Version: `6.0.3`, version code: `6030` (declared once in `pubspec.yaml`).
- Modules are Dart packages-by-convention under `lib/modules/`, each with its own
  `src/` and `test/` directory.
- App entry: `lib/main.dart`; app shell: `lib/app/`.
- Detailed module notes live in `docs/`, not here.

## Golden rules

1. Build like Lego: implement one module at a time, keep modules independent.
2. Do NOT invent features, APIs, UI, or data beyond what the user explicitly requested. Prefer `// TODO:` placeholders over guessing.
3. If anything is unclear, ask the user before implementing. Do not assume.
4. Language: user-facing UI strings in Chinese; everything else in code (comments, identifiers such as variable names, etc.) in English. README.md in Chinese; all other docs in English.
5. AGENTS.md must stay concise (<200 lines). Put module-specific notes in `docs/` only when important.
6. Prefer syntax-level validation. Do not build/run the app or tests unless the user explicitly agrees.
7. After code changes, check whether related docs need updating; only add genuinely important facts to docs to avoid doc spam.
8. Never commit to git unless the user explicitly confirms committing the current changes.
9. Write git commit messages in English.
10. Preserve all user working-tree changes. Inspect `git status` and relevant diffs before modifying files. Never restore, overwrite, delete, or clean unrelated changes, including changes made by tools. Leave unrelated changes untouched and ask before any restoration.

## Layout

```
lib/main.dart                    App entry
lib/app/                         App shell: root tab bar and module composition
lib/modules/BgmCore/             Shared foundation (no business logic)
lib/modules/BgmLogger/           Logging and log viewer
lib/modules/BgmCalendar/         番剧日历
lib/modules/BgmSubjectDetail/    番剧详情
lib/modules/BgmComments/         吐槽
lib/modules/BgmSearch/           搜索番剧
lib/modules/BgmFavorite/         番剧收藏
lib/modules/BgmSourceParser/     搜索源解析器
lib/modules/BgmSourceModule/     搜索源模块
lib/modules/BgmSettings/         设置功能
lib/modules/BgmImportExport/     收藏与搜索源导入导出
lib/modules/BgmURLRewrite/       URL 重写
lib/modules/BgmOnboarding/       首次启动引导
lib/modules/BgmDownload/         缓存下载
docs/                            English module/architecture docs
ServerConfig/                    Remote app-update manifest example
```

## Module rules

- Confirm with the user before adding or deleting any module.
- Always explicitly tell the user which modules are being modified.
- A module may depend only on `BgmCore`, `BgmLogger` and the approved third-party
  libraries below unless the user approves more.
- Approved exceptions: `BgmSourceModule -> BgmSourceParser`; `BgmImportExport -> BgmFavorite`, `BgmSourceModule`, `BgmURLRewrite`.
- Keep a module's public API in its barrel file `lib/modules/<Module>/<Module>.dart`;
  app code only composes modules.
- Module file names mirror the iOS source files (PascalCase, e.g.
  `SourceParserSession.dart`) so each file maps 1:1 to its origin;
  `file_names` is disabled in `analysis_options.yaml` for this reason.
- Tests are placeholders until behavior exists.

## Approved third-party libraries

- Video player: `video_player` + `chewie`
- HTTP + HTML parsing: `dio` + `html`
- WebView: `flutter_inappwebview`
- JS engine: `flutter_js` + `native_synchronization` (blocking cross-isolate bridge)
- Crypto: `crypto` + `cryptography`
- Charset decoding: `charset`
- ZIP archives: `archive`
- JSON: `dart:convert` (built-in, no package)
- YAML: `yaml`
- UI components: `liquid_glass_widgets`
- Storage & preferences: `path_provider` + `shared_preferences`

Adding a dependency outside this list requires explicit user approval.

## Android-only notes

- `minSdk`/`targetSdk` come from the Flutter SDK defaults in
  `android/app/build.gradle.kts`; do not lower them without asking.
- Only the `android/` platform directory is maintained. Do not add `ios/`,
  `windows/`, `linux/`, `macos/` or `web/` targets.
- WebView fallbacks for source module stages must use an Android-capable WebView;
  `webview_flutter_wkwebview` is not available here.

## Validation

- Allowed by default: syntax/file-format checks (e.g. `dart format --output=none --set-exit-if-changed`, `flutter analyze`, `python -m json.tool`).
- Not allowed without explicit user approval: `flutter run`, `flutter build`, running tests, or any device/emulator action.
- Note for Antigravity (other agents may disregard this): Running commands such as `dart format` or `flutter analyze` inside the sandbox may cause the process to hang, resulting in a lack of output for an extended period. Please execute these operations outside the sandbox.
