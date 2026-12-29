# BgmSourceParser

## Status

Implemented (backend parser + JS runtime + `SourceCookieVerificationPage`).

## Responsibility

Unpacks, validates, and executes `.zip`-packaged search source modules across three progressive capabilities (search, episode list extraction, and playable video URL resolution), plus extensible custom features.

For authoring `.zip` source modules, see:
- English Developer Guide: [SOURCE_MODULE_DEVELOPER_GUIDE.md](SOURCE_MODULE_DEVELOPER_GUIDE.md)
- Chinese Developer Guide: [SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md](SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md)
- Flutter Runtime Differences: [SOURCE_MODULE_FLUTTER_DIFFERENCES.md](SOURCE_MODULE_FLUTTER_DIFFERENCES.md)

## Technical selection

| Layer | iOS (`bgm_downloader_v6i`) | Android (this project) | Notes |
| --- | --- | --- | --- |
| Package container | `.zip` via system `zlib` | `archive` package | Entry-count, per-entry, and total size limits, CRC-32 verification, and zip-slip rejection. |
| Module manifest | in-house YAML 1.2 parser | `yaml` package | Human-friendly declarative metadata with comments and block scalars. |
| Module scripting | ES6+ JavaScript on JavaScriptCore | `flutter_js` (QuickJS via FFI) + `native_synchronization` (`Mailbox`) | Runs in a dedicated worker isolate; blocking RPC preserves iOS-compatible synchronous JS APIs. Network polyfills (`fetch`/`XHR`) are disabled. |
| HTML DOM parsing | SwiftSoup | `html` package | CSS selector queries (`select`, `selectFirst`, text, attributes, absolute URLs). See [SOURCE_MODULE_FLUTTER_DIFFERENCES.md](SOURCE_MODULE_FLUTTER_DIFFERENCES.md) for gaps vs SwiftSoup. |
| Charset decoding | CoreFoundation | `charset` package | UTF-8, GBK/GB2312/GB18030, Shift_JIS, EUC-JP, EUC-KR, Latin-1, Windows-125x. Note: `Big5` is not included in `charset` 2.0.1. |
| Persistent storage | atomic JSON per `packageName` | atomic JSON per `packageName` via `dart:convert` | Shared across all features of the same module, isolated across packages. |
| Cookie verification | `WKWebView` | `flutter_inappwebview` | Snapshots existing cookies for the verification URL before seeding, tracks visited origins, persists collected cookies into the module's store, and restores prior cookies on close/cancel (avoids Android incognito wiping the global cookie singleton). |
| Update verification | CryptoKit Ed25519 + token pinning | `crypto` + `cryptography` | SHA-256/MD5/SHA-1/HMAC-SHA256 via `crypto`; Ed25519 verification via `cryptography`. |

### Isolate + Mailbox Architecture

Each JS invocation spawns a dedicated background `Isolate` hosting a fresh `QuickJsRuntime2` instance (without `enableFetch()` or `enableHandlePromises()`). Local operations (`html`, `codec`, `url.resolve`, `require`, control flags) execute synchronously inside the worker. Remote operations (`http.request`, `storage.*`, `cookies.*`, `bgm.clearCookiesSilent`) send a request to the main isolate over `SendPort` and block synchronously on a `native_synchronization` `Mailbox.take()` call while the main isolate performs async I/O and replies with a JSON envelope. Console messages are forwarded asynchronously via `SendPort` to `BgmLogger` without blocking.

The JS runtime injects `env.runtime = "flutter"` and `env.htmlEngine = "dart-html"` (both are `undefined` on iOS) so module authors can handle engine differences.

### Open questions

None currently.

## Structure

- `lib/modules/BgmSourceParser/BgmSourceParser.dart` — module barrel file.
- `lib/modules/BgmSourceParser/src/BgmSourceParser.dart` — parser version (`1.0.1`) and default `User-Agent`.
- `lib/modules/BgmSourceParser/src/SourceParserError.dart` — localized error enum (Chinese UI descriptions), including headless WebView execution/timeout errors.
- `lib/modules/BgmSourceParser/src/SourceValue.dart` — dynamic value tree for YAML, storage, and script bridging.
- `lib/modules/BgmSourceParser/src/SourceVersionRange.dart` — semantic version and SemVer range evaluator (`^`, `~`, `>=`, `<`, `-`, `x`, `||`).
- `lib/modules/BgmSourceParser/src/SourceYAMLParser.dart` — manifest YAML parsing on top of the `yaml` package.
- `lib/modules/BgmSourceParser/src/SourceZipArchive.dart` — `archive`-backed ZIP reader with CRC and path/size guards.
- `lib/modules/BgmSourceParser/src/SourceManifest.dart` — manifest schema models, optional progressive fallback defaults, and `webView.scripts` validator.
- `lib/modules/BgmSourceParser/src/SourceWebViewScript.dart` — multi-file WebView user script models (`SourceWebViewFallbackStage`, `SourceWebViewScriptInjectionTime`, `SourceWebViewUserScriptConfig`, `SourceWebViewUserScript`) with wildcard URL matching and isolated IIFE wrapping.
- `lib/modules/BgmSourceParser/src/SourceModels.dart` — `SourcePackage`, WebView fallback descriptors, and search/episode/video outcome models.
- `lib/modules/BgmSourceParser/src/SourceSignatureVerifier.dart` — cryptographic integrity & update identity verifier (pending an approved crypto dependency).
- `lib/modules/BgmSourceParser/src/SourcePersistentStore.dart` — per-`packageName` key-value, cookie, and headless WebView authorization store (`SourceStorageRegistry`).
- `lib/modules/BgmSourceParser/src/SourceHeadlessWebView.dart` — headless WebView contracts (`SourceHeadlessWebViewContract`), serialized first-time `GlassDialog` authorization coordinator (`SourceHeadlessWebViewHost.navigatorKey`), and serialized `InAppSourceHeadlessWebViewExecutor` (`HeadlessInAppWebView` with nested `<iframe>` support and Android cookie snapshot/seed/sync-back/restore).
- `lib/modules/BgmSourceParser/src/SourceHTTPClient.dart` — `SourceHTTPTransport`, `dio`-backed client, and charset decoder (`UTF-8`, `GBK`/`GB18030`, `Big5`, `Shift_JIS`, `EUC-JP`).
- `lib/modules/BgmSourceParser/src/SourceHTMLBridgeProtocol.dart` / `SourceHTMLBridge.dart` — DOM handle bridge on top of the `html` package.
- `lib/modules/BgmSourceParser/src/SourceJSRuntime.dart` — QuickJS (`flutter_js`) + `Mailbox` sandbox (`html`, `http`, `storage`, `cookies`, `codec`, `url`, `require`, `bgm`, `console`), including `bgm.requestHeadlessWebView(...)`, `bgm.headless`, and `bgm.stage`.
- `lib/modules/BgmSourceParser/src/SourceParserSession.dart` — main session orchestrating `search`, `fetchEpisodes`, `resolveVideo`, and `executeExtension`.
- `lib/modules/BgmSourceParser/src/SourceCookieVerificationPage.dart` — interactive cookie verification UI.
- `test/modules/BgmSourceParser/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger` (persistent script diagnostics shared with the Settings log viewer)
- `dio` (HTTP), `html` (DOM), `archive` (ZIP), `yaml` (manifest), `dart:convert` (JSON)
- Blocked: script engine, WebView package, crypto package

## Planned public API

- `SourcePackage.load(fromZipData:...)` / `SourcePackage.load(fromZipURL:...)` — unpacks the ZIP, parses `manifest.yaml`, checks `compatibleParserVersion`, loads icon, parser entry script, and standalone `webView.scripts` `.js` files, and verifies the signature if present.
- `SourceSignatureVerifier.verifyUpdate(from, to, allowSameVersion)` — enforces identical `packageName`, monotonic `versionCode`, matching publisher key/token, and a valid package signature.
- `SourceStorageRegistry` / `SourcePersistentStore` — key-value and cookie storage at `<app data>/BgmDownloader/SourceStorage/<packageName>.json`.
- `SourceParserSession`:
  - `supportsNativeSearch` / `supportsNativeEpisodes` / `supportsNativeVideo`
  - `webViewUserScripts(for:)` / `makeEpisodesWebViewAction(detailURL:)` / `makeVideoWebViewAction(playPageURL:)`
  - `search(keyword)` → `SourceSearchOutcome` (`.openInBrowser`, `.requiresCookieVerification`, `.results([SourceSearchItem])`, `.failure(reason, message)`)
  - `resolveSearchFailureMessage(reason, keyword, explicitMessage, challengeReason, error, defaultMessage)` — optional module-customized search failure / empty / verification message resolution (`script dynamic > formatSearchFailure hook > manifest features.search.messages > nil` for app defaults).
  - `fetchEpisodes(detailURL:)` → `SourceEpisodesOutcome` (`.openInBrowser`, `.requiresCookieVerification`, `.catalog(SourceEpisodeCatalog)`)
  - `resolveVideo(playPageURL:)` → `SourceVideoOutcome` (`.openInBrowser`, `.requiresCookieVerification`, `.stream(SourceVideoStream)`)
  - `executeExtension(featureName, input)` → `SourceValue`
- `SourceCookieVerificationPage(session, challenge, onCompletion)` — interactive captcha/cookie verification UI; saves cookies and completes when the user taps "完成验证".

## Implementation notes (planned)

- Progressive fallback validation: `features.search` (with `request`) is required for all modules; `features.episodes` and `features.video` (as well as `supportsNativeSearch`, `supportsNativeEpisodes`, and `supportsNativeVideo`) are optional and default to `false`, falling back to the in-app WebView when omitted or disabled.
- Modules may declare one or more standalone `.js` files under `webView.scripts` (separate from the parser entry `script.js`) with `injectionTime` (`documentStart` / `documentEnd`), `forMainFrameOnly`, optional `stages` (`search`, `episodes`, `video`), and URL `match` / `exclude` wildcards for ad-blocking and page beautification in the in-app WebView. All packaged `.js` files are covered by signature verification.
- Headless WebView (v1.0.1): Native `search`, `episodes`, and `video` scripts may call `bgm.requestHeadlessWebView(...)` with the triggering stage, script content (inline `script` or archive `scriptPath`), and explicit callback contract (`bgm.headless.contractFor(stage)`). On first invocation per `packageName`, the parser prompts the user once via `GlassDialog` (`SourceHeadlessWebViewHost.navigatorKey`; allow = persisted allow; deny = persisted permanent denial; clearing persistent data or uninstalling resets the decision; JS `storage.clear()` / `cookies.clear()` cannot modify it). When approved, original JS execution terminates immediately (with side-effecting bridges gated even inside `try/catch`) and `InAppSourceHeadlessWebViewExecutor` runs the script inside `HeadlessInAppWebView` (serialized cookie snapshot/seed/sync-back/restore, `forMainFrameOnly: false` by default for nested `<iframe>`s) and receives results via `window.__bgmParser`. When not approved, the original JS is notified (`{ approved: false, status }` and optional `onDenied`) and continues its own fallback logic. See [SOURCE_MODULE_FLUTTER_DIFFERENCES.md](SOURCE_MODULE_FLUTTER_DIFFERENCES.md) for Android WebView differences.
- The HTTP transport must not share a global cookie jar across modules.
- Each script execution enforces a sub-request budget (`maxHTTPRequestsPerExecution`, default `25`) and runs off the UI thread.
- Module scripts can call `console.log/debug/info/warn/error(...args)` from the entry script, feature functions, and CommonJS helpers. Messages are persisted through `BgmLogger` under `BgmSourceParser`, tagged with `[packageName][JS][functionName]`, and visible in Settings → 查看日志. The optional callback remains an additional observer of the original console level and formatted message.
- `console.log/debug` map to verbose (`v`), `info` to `i`, `warn` to `w`, and `error` to `e`. Formatting preserves `undefined`, serializes objects/arrays (including circular references), and includes error stacks when available. Uncaught script loading and invocation failures are also logged at error level.

## Validation Policy

Only syntax/file-format checks are run by default. Building and running tests require explicit user approval.
