# BgmCore

## Status

`URLRewriting` and `URLRewriteCenter` are implemented. `BgmCore` namespace
remains a placeholder (`TODO`).

## Responsibility

Shared foundation types and utilities used by feature modules. It contains no
feature-specific business logic. The generic URL rewrite hook that feature
modules call before outgoing non-WebView requests belongs here.

## Structure

- `lib/modules/BgmCore/BgmCore.dart` — module barrel file.
- `lib/modules/BgmCore/src/BgmCore.dart` — module version constant.
- `lib/modules/BgmCore/src/URLRewriting.dart` — generic URL rewrite hook.
- `test/modules/BgmCore/` — placeholder tests.

## Dependencies

None (Dart core only).

## Planned public API

- `URLRewriting` — interface with `rewrittenURL(Uri url) -> Uri`.
- `URLRewriteCenter` — process-wide hook (`install(...)` and `rewrite(...)`)
  returning the original URL when no rewriter is installed.

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
