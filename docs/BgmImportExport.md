# BgmImportExport

## Status

Skeleton only. Files contain `TODO` placeholders; no behavior is implemented.

## Responsibility

Exports the user's favorites, installed search source modules, and URL rewrite rules
into a single `.zip` archive, and imports such an archive (or any of its unpacked parts)
back into the local stores.

## Archive layout

```
import-export.json          manifest (format version, favorites path, source descriptors, URL rewrite path)
favorites/favorites.json    JSON array of FavoriteEntry, same schema as the local store
sources/<package>.zip       byte-identical copies of the installed source packages
url-rewrite/rules.json      JSON array of URLRewriteRule, same schema as the local store
```

The archive can be unpacked with any standard tool; `favorites/favorites.json`, every
`sources/*.zip`, and `url-rewrite/rules.json` are accepted as standalone import payloads.

## Import rules (planned)

- **Favorites**: a subject that is not favorited locally is inserted. An existing local
  entry is replaced only when the imported entry has a strictly newer `updatedAt`;
  otherwise the local entry is kept. All fields are exported (`status`, `rating`,
  `comment`, `createdAt`, `updatedAt`). The batch is validated before anything is written,
  so an invalid entry aborts the import and leaves the collection untouched.
- **Search sources**: an unknown package is validated and installed. An installed package
  with the same `versionCode` or a newer one is skipped as up to date. A newer candidate
  goes through `SourceModuleStore.installOrUpdate`, which verifies publisher pinning
  (`SourceSignatureVerifier.verifyUpdate`); a failure is reported per source and never
  aborts the rest of the import.
- The exported enable state and relative priority order are restored for the sources that
  were actually imported. Per-source persistent data and cookies are not exported.
- **URL rewrite rules**: unknown names are inserted at the top in archive order as user
  rules. Existing built-in rules are skipped. Existing user rules are updated in place
  only when `imported.version > local.version`. Invalid entries are skipped and counted.

## Structure

- `lib/modules/BgmImportExport/BgmImportExport.dart` — module barrel file.
- `lib/modules/BgmImportExport/src/BgmImportExport.dart` — module version constant and logger.
- `lib/modules/BgmImportExport/src/ImportExportModels.dart` — archive layout constants, manifest models, `ImportExportResult` and its Chinese summary.
- `lib/modules/BgmImportExport/src/ImportExportError.dart` — localized error enum.
- `lib/modules/BgmImportExport/src/ImportExportZip.dart` — ZIP reading/writing built on the `archive` package with entry-count, per-entry, and total size limits plus path-traversal rejection.
- `lib/modules/BgmImportExport/src/ImportExportService.dart` — service driving export and import against `FavoriteStore`, `SourceModuleStore`, and `URLRewriteStore`.
- `lib/modules/BgmImportExport/src/ImportExportCoordinator.dart` — UI coordinator: export via the platform share sheet, import via a file picker, a blocking progress overlay, and a result dialog.
- `test/modules/BgmImportExport/` — placeholder tests.

## Dependencies

- `BgmCore`, `BgmLogger`
- `BgmFavorite`
- `BgmSourceModule`
- `BgmURLRewrite`
- `archive` (ZIP), `dart:convert` (JSON)
- Blocked: a platform file picker / share plugin is not yet approved

## Planned public API

- `ImportExportService`:
  - `ImportExportService(favoriteStore, sourceModuleStore, urlRewriteStore, now)`
  - `exportArchive(to)` → archive file path
  - `importPayload(from)` → `ImportExportResult`
- `ImportExportCoordinator` — `exportArchive(from)`, `importArchive(from)`,
  plus `onImportFinished` so the app layer can refresh the favorites and source tabs.
- `ImportExportResult` — `payloadKind`, `favorites`, `sources`, `hasFailures`,
  `didChangeContent`, `summaryMessage`.
- `ImportExportError` — `fileReadFailed`, `unsupportedPayload`, `unreadableArchive`,
  `malformedManifest`, `unsupportedFormatVersion`, `exportFailed`.

## Integration (planned)

- `BgmSettings` exposes `SettingsPage.importExportActions` (`onExport` / `onImport`)
  so the settings module keeps its existing dependency set; the group is hidden when the
  app layer supplies no actions.
- The app shell builds the coordinator over the shared `FavoriteStore` and
  `SourceModuleStore` and reloads both tabs after an import.

## Validation Policy

Only syntax/file-format checks are performed by default. Building and running tests
require explicit user approval.
