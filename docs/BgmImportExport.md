# BgmImportExport

## Status

The file-based backend and the Android Settings integration are implemented.
The app supplies its favorite, source and URL rewrite stores and uses the
shared playback preferences. Settings actions remain host-provided.

## Public API

Import `lib/modules/BgmImportExport/BgmImportExport.dart`. Operations on one
`ImportExportService` instance run sequentially.

```dart
final service = ImportExportService(
  favoriteStore: favorites,
  sourceModuleStore: sources,
  urlRewriteStore: URLRewriteStore.shared,
  playbackPreferences: PlaybackPreferences.shared,
);

final File backup = await service.exportArchive(to: directory);
final ImportExportResult result = await service.importPayload(from: backup);
```

The app-facing coordinator is also exported from the module barrel. It opens
the Android document picker and share sheet, displays progress and result
dialogs, and invokes `onImportFinished` after a successful import run.

All stores and the `now` clock are optional. `exportArchive` defaults to the
app's temporary directory and returns the completed file. `importPayload`
identifies the format by content and returns `payloadKind`, `favorites`,
`sources`, `urlRewrite`, `playbackPreferences`, `hasFailures`, `didChangeContent` and a Chinese
`summaryMessage`. Keeping or skipping every record leaves `didChangeContent`
false.

## iOS archive format

Version 1 uses the same snake_case JSON fields and whole-second UTC timestamps
as `bgm_downloader_v6i`. An empty favorites or rules section is omitted from
both the manifest and the ZIP. New exports always include `sources` and
`playback_preferences_file`, even when both gestures use their defaults.

```
import-export.json          format_version, module_version, exported_at, favorites_file, sources, url_rewrite_file, playback_preferences_file
favorites/favorites.json    JSON array of FavoriteEntry
sources/<package>.zip       original installed source package bytes
url-rewrite/rules.json      JSON array of URLRewriteRule
playback/preferences.json   JSON object with long_press_playback_rate, double_tap_seek_seconds and max_concurrent_downloads
```

The Settings file picker accepts standalone JSON payloads and ZIPs. A full archive may be wrapped
in one top-level folder. Source storage and cookies are excluded. A failed
export, including an unreadable installed source, never publishes a partial ZIP.

## Import behavior

- `FavoriteStore.importFavorites` validates the entire batch before writing.
  A new subject is inserted. A strictly newer `updated_at` replaces the local
  record with all exported fields. Ties keep local data.
- `SourceModuleStore.installOrUpdate` validates packages and checks publisher
  identity on upgrades. Equal or older versions are skipped. Only successfully
  installed or upgraded packages regain their exported enabled state and
  relative order. Other packages keep their slots.
- `URLRewriteStore.importRules` inserts unknown names as user rules at the top
  in archive order, skips built-ins, and updates user rules in place only for
  higher versions. Invalid patterns, names, versions and duplicates are counted.
- Both playback numbers and the optional `max_concurrent_downloads` must match
  the [supported options](BgmCore.md). A missing or invalid referenced file
  fails only the playback and download settings section. Older backups without
  `playback_preferences_file` leave all settings intact; older
  `preferences.json` payloads without `max_concurrent_downloads` leave the
  local concurrent download limit unchanged. Reimporting the same values
  reports no change.
- An invalid or unsupported manifest produces a failed result before any
  store changes. After a valid manifest, failures are reported separately for
  favorites, each source, URL rewrite rules and playback preferences. Standalone file read errors,
  unrecognized payloads and unsafe or damaged archives throw `ImportExportError`.

## ZIP handling and validation

`ImportExportZip.dart` uses `archive` to inspect the central directory before
decompression. Limits are 2,048 entries, 64 MiB per file and 256 MiB total
uncompressed data. The single-file limit also applies to standalone inputs.
The reader rejects unsafe paths and duplicate normalized names, ignores macOS
metadata and verifies entry sizes and CRCs before merging a full archive.
Archive reads run on a worker isolate. Exports write one package at a time
to a temporary file alongside the destination and rename it on success.

`test/modules/BgmImportExport/BgmImportExport_test.dart` exercises the v1
schema, round trips between temporary stores, standalone files, source
upgrades and ordering, partial failures, archive limits and failed exports.
Running tests requires explicit user approval.
