# BgmFavorite

## Status

Backend and UI implemented (`BgmFavorite`, `FavoriteStatus`, `FavoriteFilter`,
`FavoriteSubjectMetadata`, `FavoriteEntry`, `FavoriteStoreError`,
`FavoriteImportSummary`, `FavoriteStore`, `FavoriteCoverImageLoader`,
`FavoriteStatusFilterBar`, `FavoriteSubjectTile`, `FavoritesPageController`,
`FavoritesPage`, `showFavoriteEditorSheet`, `FavoriteEditorSheet`). Wired as the
favorites tab and the subject detail favorite button/editor in
`lib/app/MainTabShell.dart`.

## Responsibility

Bangumi favorites feature. Stores the user's own collection records locally on
the device and renders both the favorites tab list and the favorite editor
sheet. The persistence layer does not call the Bangumi API and does not store
display metadata such as titles or covers; `FavoritesPage` resolves those lazily
via an injected `FavoriteMetadataLoader` closure from the app layer.

## Structure

- `lib/modules/BgmFavorite/BgmFavorite.dart` — module barrel file.
- `lib/modules/BgmFavorite/src/BgmFavorite.dart` — module version constant and logger.
- `lib/modules/BgmFavorite/src/FavoriteModels.dart` — `FavoriteStatus`, `FavoriteFilter`, `FavoriteSubjectMetadata`, and `FavoriteEntry`.
- `lib/modules/BgmFavorite/src/FavoriteStoreError.dart` — sealed store error type with Chinese display messages.
- `lib/modules/BgmFavorite/src/FavoriteStore.dart` — serialized file-backed store.
- `lib/modules/BgmFavorite/src/FavoriteImportSummary.dart` — result summary returned when merging imported entries.
- `lib/modules/BgmFavorite/src/FavoriteCoverImageLoader.dart` — cover image loader with downsampling, off-main-thread decoding, memory/disk caching, and in-flight deduplication.
- `lib/modules/BgmFavorite/src/FavoriteStatusFilterBar.dart` — scrollable pill filter bar (`全部`, `想看`, `在看`, `看过`, `搁置`, `抛弃`) with item counts.
- `lib/modules/BgmFavorite/src/FavoriteSubjectTile.dart` — single-column row with cover thumbnail, title, status badge, personal rating, comment preview, update date, and disclosure chevron.
- `lib/modules/BgmFavorite/src/FavoritesPage.dart` — `FavoritesPageController` and `FavoritesPage` entry widget for the favorites tab.
- `lib/modules/BgmFavorite/src/FavoriteEditorSheet.dart` — `showFavoriteEditorSheet` helper and `FavoriteEditorSheet` modal editor body.
- `test/modules/BgmFavorite/BgmFavorite_test.dart` — backend and widget tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for cover image downloads and cancellation tokens
- `path_provider` (application support directory for `favorites.json` and application cache directory for cover cache)
- `cupertino_ui`, `material_ui`, and `liquid_glass_widgets` for UI screens and modal sheets
- Dart core (`dart:async`, `dart:convert`, `dart:io`, `dart:ui`) and Flutter services

## Public API

### Backend

- `BgmFavorite.version` — module version string used in the default cover loader `User-Agent`.
- `FavoriteStatus` — collection states `wish`, `doing`, `collect`, `onHold` (`"on_hold"`), `dropped`, with `rawValue`, Chinese `displayName`, `symbolName`, `accentColor`, `icon`, `toJson()`, `tryFromRawValue(...)`, and `fromRawValue(...)`.
- `FavoriteFilter` — sealed union `FavoriteFilter.all()` or `FavoriteFilter.status(FavoriteStatus)`, with `allFilters`, Chinese `displayName`, and `filter(entries)`.
- `FavoriteSubjectMetadata` — externally resolved display metadata (`title`, `coverURL`, `airDate`, `ratingScore`, `ratingTotal`).
- `FavoriteEntry` — `subjectID`, `status`, optional `rating` (1–10) and `comment`, UTC `createdAt`, UTC `updatedAt`, `id` getter (`subjectID`), `fromJson(...)`, and `toJson()`.
- `FavoriteStoreError` — sealed exception with factories `invalidSubjectID`, `invalidRating`, `loadFailed`, `corruptedFile`, `saveFailed`, and Chinese `message`.
- `FavoriteStore`:
  - `resolveDefaultFile()` — `<applicationSupportDirectory>/BgmDownloader/favorites.json` (falls back to `Directory.systemTemp`).
  - `FavoriteStore({file, now})` — injectable backing file and clock for tests.
  - `listFavorites()` — all entries, most recently updated first.
  - `favorite(subjectID)` — query one subject.
  - `addOrUpdateFavorite({subjectID, status, rating, comment})` — insert or replace mutable fields while preserving `createdAt`.
  - `importFavorites(entries)` — validates the full batch upfront, collapses duplicate subject IDs to the newest `updatedAt`, and merges in one atomic write only when entries are inserted or overwritten.
  - `removeFavorite(subjectID)` — delete; returns whether an entry existed.
- `FavoriteImportSummary` — `inserted`, `overwritten`, `keptLocal` counts and `isEmpty` getter returned by `importFavorites`.
- `FavoriteCoverImageLoader` — `shared`, `computeMaxPixelSize(...)`, `cachedImage(...)`, `loadImage(...)`, and `clearMemoryCache()`; returns cloned `ui.Image` handles that callers must `dispose()`. Rewrites outgoing URLs via `URLRewriteCenter.rewrite(...)`.

### UI

- `FavoriteStatusFilterBar` — scrollable filter bar accepting `selectedFilter`, `counts`, and `onSelectFilter`.
- `FavoriteSubjectTile` — list row accepting `entry`, optional `metadata`, `isLoadingMetadata`, `imageLoader`, `onTap`, and `showSeparator`.
- `FavoritesPageController` — owns the favorites `ScrollController`, persistent `cachedMetadata` map across tab switches, `reloadFavorites()`, and `updateCachedMetadata(metadata, subjectID)`.
- `FavoritesPage` — entry widget for the favorites tab; accepts optional `store`, `metadataLoader`, `imageLoader`, `onSelectFavorite`, `controller`, `topInset`, and `bottomInset`. The app shell (`MainTabShell`) places a top-right download management button in the Favorites tab app bar.
- `showFavoriteEditorSheet(...)` — presents `FavoriteEditorSheet` inside a liquid glass half/large `GlassModalSheet` that transitions to solid `systemBackground` when expanded and syncs `CupertinoTheme` brightness with `GlassTheme.brightnessOf` (inheriting dark-mode locks from the detail page).
- `FavoriteEditorSheet` — modal editor body accepting `subjectID`, optional `subjectTitle`, `existingEntry`, `store`, `onDidSave`, and `onDidRemove`.

## Persistence details

- Entries are stored as a JSON array with sorted snake_case keys and whole-second UTC ISO-8601 timestamps (`YYYY-MM-DDTHH:MM:SSZ`) so exported files remain compatible with iOS `JSONDecoder.DateDecodingStrategy.iso8601`.
- Writes are atomic via a `.tmp` sibling file, `flush: true`, and rename; parent directories are created as needed.
- Operations on a `FavoriteStore` instance are serialized via an internal async queue, and every operation reloads the file so multiple instances stay consistent.
- A malformed backing file throws `FavoriteStoreError.corruptedFile` rather than silently resetting the collection.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
