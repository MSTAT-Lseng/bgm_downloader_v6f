# BgmURLRewrite

## Status

Backend implemented (`BgmURLRewrite`, `URLRewriteRule`,
`URLRewriteBuiltInRule`, `URLRewriteBuiltInRules`, `URLRewriteMatchResult`,
`URLRewriteEngine`, `URLRewriteStoreError`, `URLRewriteImportSummary`,
`URLRewriteStore`). UI files (`URLRewriteListPage`, `URLRewriteRuleEditorSheet`)
remain `TODO` placeholders.

## Responsibility

Stores ordered URL rewrite rules, matches outgoing non-WebView URLs against them
without issuing network requests, and provides the management list and add/edit
sheet UI.

## Matching semantics (planned)

- Rules are evaluated in stored array order; the first matching rule wins and stops
  further evaluation.
- Rules whose trimmed `replacementURL` is empty are skipped so later rules can match.
- Only the first regular-expression match in the URL string is replaced;
  replacement templates support `$1`-style capture group references.
- Uncompilable regex patterns are skipped and cached as invalid.
- If a matching rule produces an invalid or schemeless URL, a warning is logged and
  the original URL is returned (matching still stops).
- Only the initial request URL passed to `URLRewriteCenter.rewrite(...)` is rewritten;
  HTTP redirects followed internally by the HTTP client are not intercepted. WebView
  requests and external browser launches are excluded.

## Built-in rule synchronization (planned)

On store initialization, bundled definitions in `URLRewriteBuiltInRules.all` are synced:

- Stored built-in rules whose names are no longer in the bundled list are removed.
- Existing built-in rules are overwritten (pattern, replacement, and version) in place
  when the bundled `version` is strictly greater than the stored `version`.
- A user rule colliding by name with a bundled rule is converted in place to the
  built-in rule.
- Newly added built-in rules are inserted as a block at index 0 in definition order.

Built-in rules cannot be deleted, and their `name`, `originalURLPattern`, and `version`
are locked; users may freely edit `replacementURL` (including clearing it to empty).

## Import rules (planned)

- Imported `id` and `isBuiltIn` values are ignored.
- Invalid entries (empty name/pattern, uncompilable regex, negative version, or
  duplicate name within the batch after the first) are counted as `invalid`.
- Unknown names are inserted as a block at index 0 in archive order.
- Existing built-in rules are skipped.
- Existing user rules are updated in place only when `imported.version > local.version`.

## Storage (planned)

Rules are persisted as a JSON array with ISO-8601 dates at
`<app data>/BgmDownloader/url-rewrite-rules.json`. If decoding fails at
startup, the file is moved to `url-rewrite-rules.corrupt-<timestamp>.json` and the
store starts empty before syncing built-in rules.

## Structure

- `lib/modules/BgmURLRewrite/BgmURLRewrite.dart` — module barrel file.
- `lib/modules/BgmURLRewrite/src/BgmURLRewrite.dart` — module version constant.
- `lib/modules/BgmURLRewrite/src/URLRewriteRule.dart` — model for a single URL rewrite rule.
- `lib/modules/BgmURLRewrite/src/URLRewriteBuiltInRules.dart` — built-in rule definitions bundled with the app.
- `lib/modules/BgmURLRewrite/src/URLRewriteEngine.dart` — pure URL rewrite matching engine.
- `lib/modules/BgmURLRewrite/src/URLRewriteStore.dart` — file-backed store and `URLRewriting` implementation.
- `lib/modules/BgmURLRewrite/src/URLRewriteStoreError.dart` — localized errors for validation and persistence.
- `lib/modules/BgmURLRewrite/src/URLRewriteListPage.dart` — management list screen.
- `lib/modules/BgmURLRewrite/src/URLRewriteRuleEditorSheet.dart` — add/edit sheet.
- `test/modules/BgmURLRewrite/` — placeholder tests.

## Planned public API

- `URLRewriteRule`, `URLRewriteBuiltInRule`, `URLRewriteBuiltInRules`
- `URLRewriteEngine.rewrite(url, rules)`
- `URLRewriteStore` (implements `URLRewriting`; `shared`, `prepare()`,
  `onDidChange` broadcast stream, `listRules`, `addRule`, `updateRule`,
  `deleteRule`, `moveRule`, `importRules`, `rewrittenURL`, `dispose`)
- `URLRewriteImportSummary`, `URLRewriteStoreError`
- `URLRewriteListPage(store)`

## Dependencies

- `BgmCore`
- `BgmLogger`
- `path_provider` (application support directory for rules persistence)
- Dart core (`dart:io`, `dart:convert`, `dart:async`) and Flutter widgets

## Validation Policy

Only syntax/file-format checks are performed by default. Building, running, and test
execution require explicit user approval.
