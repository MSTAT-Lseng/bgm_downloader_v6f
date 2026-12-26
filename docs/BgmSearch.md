# BgmSearch

## Status

Backend is implemented. The Flutter result-page and result-row widgets remain TODO placeholders until the user-interface port is requested.

## Responsibility

Bangumi search feature. Queries the Bangumi search endpoint
(`POST /v0/search/subjects`, operation `searchSubjects`) and models matching anime
subjects so the host app can open a subject detail page.

## Structure

- `lib/modules/BgmSearch/BgmSearch.dart` — module barrel file.
- `lib/modules/BgmSearch/src/SearchModels.dart` — response models and display helpers (`displayTitle`, `preferredCoverURL`).
- `lib/modules/BgmSearch/src/SearchClient.dart` — network client.
- `lib/modules/BgmSearch/src/SearchResultsPage.dart` — result list page (UI TODO).
- `lib/modules/BgmSearch/src/SearchResultTile.dart` — result row (UI TODO).
- `lib/modules/BgmSearch/src/SearchImageLoader.dart` — cover image loader with downsampling, off-main-thread decoding, memory/disk caching, and in-flight request deduplication.
- `lib/modules/BgmSearch/src/BgmSearch.dart` — module version constant and logger.
- `test/modules/BgmSearch/` — backend model and client tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for HTTP
- `path_provider` for the application cache directory
- Flutter image APIs for cover decoding

## Public API

- `SearchClient` queries the search endpoint.
  - `searchSubjects(keyword, offset = 0)` sends `POST /v0/search/subjects` with a JSON body `{ "keyword": …, "filter": { "type": [2] } }` and `limit`/`offset` as query parameters.
  - `baseURL` defaults to `https://api.bgm.tv`.
  - `userAgent` defaults to `BgmDownloader/1.0 (m20.bgm.downloader.v5; Android)`.
  - `limit` defaults to 20 and is clamped to at least 1.
  - `SearchClientError` reports empty keywords, non-200 HTTP responses, and invalid response payloads.
- `SearchSubjectPage` contains `data`, `total`, `limit`, and `offset`.
- `SearchSubject` contains `id`, `name`, `nameCn` (`name_cn`), `date`, `images`, and `rating`, plus `displayTitle` and `preferredCoverURL`.
- `SearchImages` contains optional cover URLs.
- `SearchRating` contains optional `rank`, `total`, `count`, and `score`.
- `SearchImageLoader` downloads, downsamples, decodes, and caches covers. It applies URL rewriting, merges concurrent requests for the same URL and size, and uses the application cache directory for disk storage by default.
- `BgmSearch.version` is the module version string used in the default User-Agent.

## Notes

- The top-level `type` field in the request body is ignored by the API. Anime filtering must be sent as `filter.type: [2]`.
- `limit` and `offset` are honored as query parameters. Values inside the JSON body are ignored.
- `SearchClient.searchSubjects` accepts an `offset` for on-demand paging. Page merging, duplicate removal, retry controls, and footer state belong to the pending result-page UI.
- An empty keyword is rejected client-side with `SearchClientError.emptyKeyword` instead of calling the API.
- Cover URLs using `http://` are upgraded to `https://` before use.

## Validation

Only syntax/file-format checks are run by default. Building and running tests require explicit user approval.