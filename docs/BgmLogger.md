# BgmLogger

## Status

Backend implemented (`LogLevel`, `LogEntry`, `LogTimestampFormatter`,
`LogRetentionPolicy`, `LogEntryQuery`, `LogReadPage`, `LogReadSnapshot`,
`LogFileStore`, `BgmLogger`). Viewer UI files (`LogViewerPage`,
`LogEntryDetailPage`, `LogEntryTile`) remain `TODO` placeholders.

## Responsibility

Provides a 4-level (`v`, `i`, `w`, `e`) structured logging API backed by the
system console and daily JSON Lines file persistence with automatic age/size
retention, plus an in-app log viewer opened from Settings.

## Structure

- `lib/modules/BgmLogger/BgmLogger.dart` — module barrel file.
- `lib/modules/BgmLogger/src/LogLevel.dart` — `v`, `i`, `w`, `e` severity enum.
- `lib/modules/BgmLogger/src/LogEntry.dart` — structured log entry model and formatting.
- `lib/modules/BgmLogger/src/LogFileStore.dart` — daily JSONL disk store, retention pruning, and `.log` export.
- `lib/modules/BgmLogger/src/BgmLogger.dart` — `BgmLogger` facade (`v`/`i`/`w`/`e`, console output, file persistence).
- `lib/modules/BgmLogger/src/LogViewerPage.dart` — level/module filter, keyword search, export, and clear actions.
- `lib/modules/BgmLogger/src/LogEntryDetailPage.dart` — full entry metadata and selectable text with copy/share.
- `lib/modules/BgmLogger/src/LogEntryTile.dart` — log list row.
- `test/modules/BgmLogger/` — placeholder tests.

## Dependencies

- `BgmCore`
- Dart core (`dart:io`, `dart:convert`, `dart:developer`)
- `path_provider` (application cache and temporary export directories)
- `shared_preferences` (persisted retention hours and logging switch)
- Flutter widgets for the viewer

## Planned public API

- `LogLevel` — `.verbose` (`v`), `.info` (`i`), `.warning` (`w`), `.error` (`e`), ordered by severity.
- `LogEntry` — immutable record with timestamp, level, module, message, file, function, and line.
- `LogRetentionPolicy` — retention limits (`maxAgeHours = 24`, `maxTotalBytes = 5 MB` by default).
- `LogFileStore` — serialized async daily `.jsonl` persistence under
  `<applicationCacheDirectory>/BgmDownloader/Logs`, automatic pruning,
  `loadEntries(limit:)`, `makeReadSnapshot()`, `clearAll()`,
  `exportPlainTextFile(entries:)`, and broadcast `onDidClear` / `onDidPrune`
  streams.
- `BgmLogger` — logger (`minimumLevel` defaults to `.verbose`):
  - `BgmLogger.module(name)`, `BgmLogger.shared`, `BgmLogger.prepareStorage()`
  - `v(...)`, `i(...)`, `w(..., error:)`, `e(..., error:)` (plus `verbose`/`info`/`warning`/`error` and `log(...)`)
- `LogViewerPage(store)` and `LogEntryDetailPage(entry)` — viewer screens opened from `BgmSettings`.

## Retention (planned)

- The selected hour limit is persisted in local preferences; `setRetentionHours`
  clamps to at least one hour, saves the value, and triggers expiration cleanup.
  The default is 24 hours.
- Age is checked against each entry's timestamp, including entries in the same
  daily file. Expired lines are removed atomically; empty files are deleted.
  The total-size cap also remains in effect.
- Cleanup runs at initialization, before reads, after settings changes, and after
  50 writes or a day change. Read snapshots and exports exclude entries that have
  expired since capture.

## Logging switch (planned)

- `LogFileStore.isLoggingEnabled` reports whether new entries are persisted;
  `setLoggingEnabled(...)` persists the choice (default `true`).
- While disabled, `append` drops every entry, so no file is written and no
  history accumulates. Console output is unaffected.
- Disabling deletes all existing log files in the same call and notifies open
  viewers so they refresh to an empty list.

## Viewer pagination (planned)

- The viewer decodes 100 matching entries per page, newest first, and appends the
  next page when the list reaches its bottom. Concurrent page requests are gated;
  reloading logs and changing filters cancel and invalidate older requests.
- Search and level/module filters apply across the snapshot. Changing a filter
  restarts at the first page.
- Export collects all matching snapshot entries, including entries that have not
  been displayed yet.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
