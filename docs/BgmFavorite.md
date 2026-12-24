# BgmFavorite

## Status

Skeleton only. Files contain `TODO` placeholders; no behavior is implemented.

## Responsibility

Bangumi favorites feature. Stores the user's own collection records locally on
the device and renders both the favorites tab list and the favorite editor sheet.
The persistence layer does not call the Bangumi API and does not store display
metadata such as titles or covers; the favorites page resolves those lazily via
an injected metadata loader closure from the app layer.

## Structure

- `lib/modules/BgmFavorite/BgmFavorite.dart` — module barrel file.
- `lib/modules/BgmFavorite/src/BgmFavorite.dart` — module version constant.
- `lib/modules/BgmFavorite/src/FavoriteModels.dart` — `FavoriteStatus`, `FavoriteFilter`, `FavoriteSubjectMetadata`, and `FavoriteEntry`.
- `lib/modules/BgmFavorite/src/FavoriteStoreError.dart` — store error enum with Chinese display messages.
- `lib/modules/BgmFavorite/src/FavoriteStore.dart` — file-backed store.
- `lib/modules/BgmFavorite/src/FavoritesPage.dart` — entry widget for the favorites tab (top status filter bar, single-column list, pull-to-refresh, lazy metadata caching, empty/error states).
- `lib/modules/BgmFavorite/src/FavoriteStatusFilterBar.dart` — scrollable pill filter bar (`全部`, `想看`, `在看`, `看过`, `搁置`, `抛弃`) with item counts.
- `lib/modules/BgmFavorite/src/FavoriteSubjectTile.dart` — single-column row with cover thumbnail, title, status badge, personal rating, comment preview, and update date.
- `lib/modules/BgmFavorite/src/FavoriteEditorSheet.dart` — modal sheet editor for setting collection status, personal rating (1–10), optional comment, or removing a favorite.
- `lib/modules/BgmFavorite/src/FavoriteCoverImageLoader.dart` — cover image loader with downsampling, off-main-thread decoding, caching, and deduplication.
- `lib/modules/BgmFavorite/src/FavoriteImportSummary.dart` — result summary returned when merging imported entries.
- `test/modules/BgmFavorite/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- Dart core (`dart:io`, `dart:convert`) for persistence
- Flutter widgets for the screens and cover image loading

## Planned public API

- `FavoriteStatus` — collection states `wish`, `doing`, `collect`, `onHold` (`"on_hold"`), `dropped`, with Chinese `displayName`, `symbolName`, and accent color.
- `FavoriteFilter` — `.all` or `.status(FavoriteStatus)`, with `allFilters`, Chinese `displayName`, and `filter(...)`.
- `FavoriteSubjectMetadata` — externally resolved display metadata (`title`, `coverURL`, `airDate`, `ratingScore`, `ratingTotal`).
- `FavoriteEntry` — `subjectID`, `status`, optional `rating` (1–10) and `comment`, `createdAt`, `updatedAt`; identity equals `subjectID`.
- `FavoriteStoreError` — `invalidSubjectID`, `invalidRating`, `loadFailed`, `corruptedFile`, `saveFailed`.
- `FavoriteStore`:
  - `defaultFileURL` — `<app data>/BgmDownloader/favorites.json`.
  - injectable backing file and clock (for tests).
  - `listFavorites()` — all entries, most recently updated first.
  - `favorite(forSubjectID:)` — query one subject.
  - `addOrUpdateFavorite(subjectID, status, rating, comment)` — insert or replace mutable fields while preserving `createdAt`.
  - `importFavorites(entries)` — merge a batch of imported entries in one atomic write; inserts unknown subjects, replaces a local entry only when the imported `updatedAt` is strictly newer, otherwise keeps the local entry.
  - `removeFavorite(subjectID)` — delete; returns whether an entry existed.
- `FavoriteImportSummary` — `inserted`, `overwritten`, `keptLocal` counts returned by `importFavorites`.
- `FavoritesPage` — entry widget for the favorites tab; accepts `store`, optional `metadataLoader`, and `onSelectFavorite`, and exposes `reloadFavorites()` and `updateCachedMetadata(metadata, forSubjectID)`.
- `FavoriteEditorSheet` — modal editor; accepts `subjectID`, optional `subjectTitle`, `existingEntry`, `store`, `onDidSave`, and `onDidRemove`.

## Persistence details (planned)

- Entries are stored as a JSON array with ISO-8601 dates and sorted keys.
- Writes are atomic; parent directories are created as needed.
- Each operation reloads the file, so multiple `FavoriteStore` instances stay consistent.
- A malformed backing file throws `FavoriteStoreError.corruptedFile` rather than silently resetting the collection.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
