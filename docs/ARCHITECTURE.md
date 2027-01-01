# Architecture

## Overview

The app is an Android application written in Dart with Flutter. The project
targets Android only; desktop and iOS are out of scope (iOS already exists as the
native project `bgm_downloader_v6i`, which is the source of this port's design
and documentation).

Every feature lives under `lib/modules/<Module>/` as an independent module with
its own barrel file, `src/` sources and `test/` directory. `lib/app/` composes
modules into the root shell; `lib/main.dart` is the entry point.

See each module's documentation for its implementation and integration status.

## Dependency direction

```
lib/app  ->  feature modules  ->  BgmCore / BgmLogger
```

- `BgmCore` must not depend on feature modules.
- Feature modules must not depend on each other unless explicitly approved (such as `BgmSourceModule -> BgmSourceParser`, `BgmImportExport -> BgmFavorite` + `BgmSourceModule` + `BgmURLRewrite`, and all feature modules -> `BgmLogger`).
- Feature modules may depend only on `BgmCore`, `BgmLogger` and the approved
  third-party libraries unless the user explicitly approves another dependency.

## Module list

| Module | Responsibility | Doc |
| --- | --- | --- |
| BgmCore | Shared foundation types/utilities | [BgmCore.md](BgmCore.md) |
| BgmLogger | 4-level (`v/i/w/e`) logging, local persistence, and log viewer UI | [BgmLogger.md](BgmLogger.md) |
| BgmCalendar | Bangumi calendar | [BgmCalendar.md](BgmCalendar.md) |
| BgmSubjectDetail | Subject detail | [BgmSubjectDetail.md](BgmSubjectDetail.md) |
| BgmComments | Bangumi subject 吐槽 fetch + parse + UI | [BgmComments.md](BgmComments.md) |
| BgmSearch | Bangumi search | [BgmSearch.md](BgmSearch.md) |
| BgmFavorite | Bangumi favorites | [BgmFavorite.md](BgmFavorite.md) |
| BgmSourceParser | Search source ZIP/YAML/JS parser engine | [BgmSourceParser.md](BgmSourceParser.md) |
| BgmSourceModule | Search source management | [BgmSourceModule.md](BgmSourceModule.md) |
| BgmSettings | App settings | [BgmSettings.md](BgmSettings.md) |
| BgmImportExport | File-based import and export of favorites, search sources, URL rewrite rules and playback preferences | [BgmImportExport.md](BgmImportExport.md) |
| BgmURLRewrite | URL rewrite rule store, engine, and management UI | [BgmURLRewrite.md](BgmURLRewrite.md) |
| BgmOnboarding | First-launch onboarding sheet and preset module catalog | [BgmOnboarding.md](BgmOnboarding.md) |
| BgmDownload | Video caching, HLS download/remux, and offline download management | [BgmDownload.md](BgmDownload.md) |

## App composition

The root shell (`lib/app/`) exposes four tabs for calendar, favorites,
sources, and settings, backed by the entry widgets of `BgmCalendar`,
`BgmFavorite`, `BgmSourceModule`, and `BgmSettings`. Tapping a subject pushes the
`BgmSubjectDetail` page, with the `BgmComments` panel injected by the app layer,
and the detail screen's favorite action presents the `BgmFavorite` editor.

`MainTabShell` checks [first-launch onboarding](BgmOnboarding.md) after the
first frame and on resume. The optional [app update check](BgmSettings.md)
runs once per launch after onboarding has completed. The shell injects the
same source store and installer into both recommended module entry points.

## Third-party library mapping

| Concern | iOS (`bgm_downloader_v6i`) | Android (this project) |
| --- | --- | --- |
| Video player | FSPlayer (FFmpeg) | `video_player` + `chewie` |
| HTTP | `URLSession` | `dio` |
| HTML parsing | SwiftSoup | `html` |
| ZIP | ZIPFoundation / zlib | `archive` |
| JSON | `JSONDecoder` / `JSONSerialization` | `dart:convert` |
| YAML | in-house parser | `yaml` |
| UI components | UIKit | Flutter + `liquid_glass_widgets` |
| Storage & preferences | `FileManager` + `UserDefaults` | `path_provider` + `shared_preferences` |
| System proxy | `URLSession` (automatic) | `lib/app/SystemProxy.dart` + `MainActivity.kt` (`HttpOverrides.global`) |

## Android system proxy bridging

`dart:io`'s `HttpClient` (used by `dio`) only reads `http_proxy` / `https_proxy`
/ `no_proxy` environment variables and does not read Android's OS-level proxy
settings. `MainActivity.kt` exposes `ConnectivityManager.defaultProxy` (with JVM
`http.proxyHost` / `https.proxyHost` fallback) over `m20.bgm.downloader.v5/system_proxy`
and pushes updates on `Proxy.PROXY_CHANGE_ACTION` and `onResume`.
`SystemProxyManager.install()` in `lib/main.dart` wires those live settings
into `HttpOverrides.global`.
| Script sandbox | JavaScriptCore | undecided (see open questions) |
| In-app WebView | `WKWebView` | Android WebView (undecided package) |

## Open questions

These need a decision before the related modules can be implemented:

1. **Source module script sandbox.** iOS runs module `script.js` on
   JavaScriptCore. No approved Dart/JavaScript engine is on the dependency list
   yet, so `BgmSourceParser` cannot execute module scripts until one is chosen.
2. **In-app WebView package.** Source module WebView fallbacks and cookie
   verification need an Android WebView; no WebView package is approved yet.
3. **Crypto for signatures.** Ed25519 signature verification has no approved
   Dart dependency.
4. **Persistent storage.** `path_provider` and `shared_preferences` are now
   approved for app cache/data directories and lightweight preferences.

## Validation policy

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
