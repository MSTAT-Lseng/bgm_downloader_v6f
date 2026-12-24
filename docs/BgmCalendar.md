# BgmCalendar

## Status

Backend (`BgmCalendar`, `CalendarModels`, `CalendarOrdering`, `CalendarClient`,
`CalendarImageLoader`) and UI (`CalendarPage`, `CalendarPageController`,
`CalendarSubjectCard`, `CalendarWeekdayHeader`) are implemented.

## Responsibility

Bangumi calendar feature. Fetches and models the daily broadcast schedule
(`GET /calendar`, operation `getCalendar`) from the Bangumi API and renders the
weekly broadcast grid starting from the current system weekday.

## Structure

- `lib/modules/BgmCalendar/BgmCalendar.dart` — module barrel file.
- `lib/modules/BgmCalendar/src/CalendarModels.dart` — response models and display helpers (`displayTitle`, `preferredCoverURL`).
- `lib/modules/BgmCalendar/src/CalendarClient.dart` — network client.
- `lib/modules/BgmCalendar/src/CalendarOrdering.dart` — weekday ordering starting from the system weekday.
- `lib/modules/BgmCalendar/src/CalendarPage.dart` — entry widget for the calendar tab.
- `lib/modules/BgmCalendar/src/CalendarWeekdayHeader.dart` — section header showing the weekday title.
- `lib/modules/BgmCalendar/src/CalendarSubjectCard.dart` — 3-column anime card (placeholder icon, cover image with fade-in reveal, title, rating, watching count).
- `lib/modules/BgmCalendar/src/CalendarImageLoader.dart` — cover image loader with downsampling, off-main-thread decoding, memory/disk caching, and in-flight deduplication.
- `lib/modules/BgmCalendar/src/BgmCalendar.dart` — module version constant.
- `test/modules/BgmCalendar/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for HTTP
- Flutter widgets for the calendar page

## Planned public API

- `CalendarPageController` — owns the calendar `ScrollController` and search bar
  visibility state (`openSearch`, `closeSearch`, `toggleSearch`) so the hosting
  app shell can wire its `GlassAppBar` scroll-under blur and search action.
- `CalendarPage` — entry widget for the calendar tab; displays weekday sections
  ordered from today with a 3-column card grid (cover image, title, rating score,
  watching count) and exposes an optional `onSelectSubject` callback for card
  taps. A search entry filters the loaded calendar by title, and submitting the
  keyword reports it through the optional `onSearchKeyword` callback. When the
  keyword matches nothing in the calendar, the list shows
  “键入回车可以获得更多搜索结果”.
- `CalendarOrdering` — converts a date to a Bangumi weekday (`1` = Monday … `7` = Sunday)
  and rotates the day list to start from the current weekday.
- `CalendarClient` — fetches the calendar.
  - `fetchCalendar() -> List<CalendarDay>` — `GET /calendar`; no parameters
    and no authentication required.
  - Configurable `baseURL` (default `https://api.bgm.tv`), `userAgent`
    (default `BgmDownloader/1.0 (m20.bgm.downloader.v5; Android)`) and `dio` client.
  - Throws `CalendarClientError` for non-200 HTTP responses and invalid responses.
- Models (all JSON-serializable, value-equal):
  - `CalendarDay` — `weekday` + `items`.
  - `CalendarWeekday` — `en`, `cn`, `ja`, `id` (1 = Monday … 7 = Sunday), plus `displayTitle`.
  - `CalendarSubject` — subject fields from `Legacy_SubjectSmall`; snake_case
    API keys map to camelCase (`nameCn`, `airDate`, `airWeekday`, `epsCount`), plus
    `displayTitle` and `preferredCoverURL` (upgrades `http` cover URLs to `https`).
  - `CalendarImages` — cover URLs; the API returns `null` for subjects without a cover.
  - `CalendarRating` — `total`, `count` (score → number of votes), `score`.
  - `CalendarCollection` — `wish`, `collect`, `doing`, `onHold`, `dropped`;
    all optional because the API usually returns only a subset.
- `BgmCalendar.version` — module version string used in the default User-Agent.

## Notes

- The Bangumi API requires a descriptive User-Agent containing an app name and,
  for distributed apps, a version. Pass a custom `userAgent` when customizing
  the client.
- Cover image URLs returned by `GET /calendar` may use `http://`; `preferredCoverURL`
  upgrades them to `https://` to comply with Android cleartext-traffic policy.
- Card taps emit `CalendarSubject` through `onSelectSubject`; the app layer
  handles navigation to keep `BgmCalendar` decoupled from other feature modules.
- Calendar search filters the already loaded data only; the keyword submission
  path emits through `onSearchKeyword` so the app layer can open the
  `BgmSearch` result page. `BgmCalendar` does not depend on `BgmSearch`.
- `CalendarImageLoader` returns cloned `ui.Image` handles from `cachedImage`
  and `loadImage`; callers own each returned handle and must call `dispose()`.
  Its disk cache defaults to `Directory.systemTemp/BgmCalendarCoverCache` until
  persistent app-cache storage is finalized.

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
