# BgmSubjectDetail

## Status

Backend and UI are implemented (`BgmSubjectDetail`, `SubjectModels`,
`SubjectCharacterModels`, `SubjectCharacterSection`,
`SubjectCharacterDetailSheet`, `SubjectColorTheme`,
`SubjectEpisodeModels`, `SubjectDetailClient`, `SubjectCoverImageLoader`,
`SubjectTabBar`, `SubjectTagFlow`, `SubjectDetailInfoViews`,
`SubjectEpisodeSection`, `SubjectEpisodeDetailSheet`, `SubjectDetailPage`,
`SubjectDetailPageController`).

## Responsibility

Fetches and parses Bangumi subject details from
`GET /v0/subjects/{subject_id}` (operation `getSubjectById`, schema `Subject`),
characters from `GET /v0/subjects/{subject_id}/characters` (operation
`getRelatedCharactersBySubjectId`, schema `RelatedCharacter`), and
chapter/episode lists from `GET /v0/episodes` (operation `getEpisodes`,
schema `Paged[Episode]`), based on <https://bangumi.github.io/api/#/>, and
renders the subject detail screen.

## Structure

- `lib/modules/BgmSubjectDetail/BgmSubjectDetail.dart` — module barrel file.
- `lib/modules/BgmSubjectDetail/src/SubjectModels.dart` — response models and display helpers.
- `lib/modules/BgmSubjectDetail/src/SubjectCharacterModels.dart` — characters, credited actors, their images, and display/URL helpers.
- `lib/modules/BgmSubjectDetail/src/SubjectCharacterSection.dart` — horizontal character carousel section (`角色`) for the overview tab plus reusable top-aligned avatar widget (`TopAlignedAvatarImage`).
- `lib/modules/BgmSubjectDetail/src/SubjectCharacterDetailSheet.dart` — half/large liquid glass detail sheet displaying character portrait, role relation, type, credited voice actors, and summary.
- `lib/modules/BgmSubjectDetail/src/SubjectColorTheme.dart` — dominant cover color analyzer and adaptive dark/light theme palette generator with WCAG contrast enforcement.
- `lib/modules/BgmSubjectDetail/src/SubjectEpisodeModels.dart` — episode/chapter models (`SubjectEpisode`, `SubjectEpisodeType`, `SubjectEpisodePage`) and display formatting helpers.
- `lib/modules/BgmSubjectDetail/src/SubjectDetailClient.dart` — network client and error types.
- `lib/modules/BgmSubjectDetail/src/SubjectDetailPage.dart` — entry page (`SubjectDetailPreview` + unblurred full-bleed cover hero fading smoothly into the cover-derived theme background, centered title and metadata pills, liquid glass watch/favorite action row, four content tabs, character carousel, expandable summary, and episode loading).
- `lib/modules/BgmSubjectDetail/src/SubjectEpisodeSection.dart` — overview episode grid section with conditional chapter-type filter chips and pagination support.
- `lib/modules/BgmSubjectDetail/src/SubjectEpisodeDetailSheet.dart` — half/large liquid glass detail sheet displaying full episode Chinese/original titles, type, air date, duration, and description.
- `lib/modules/BgmSubjectDetail/src/SubjectDetailInfoViews.dart` — shared row components and section views for Wiki infobox, rating distribution, and online collection statistics.
- `lib/modules/BgmSubjectDetail/src/SubjectTabBar.dart` — 4-tab bar (`概览`, `Wiki`, `统计`, `吐槽`) with animated underline indicator and theme tint overrides.
- `lib/modules/BgmSubjectDetail/src/SubjectTagFlow.dart` — self-sizing wrapping flow layout for outlined tag chips.
- `lib/modules/BgmSubjectDetail/src/SubjectCoverImageLoader.dart` — image loader with downsampling, off-main-thread decoding, caching, and deduplication (shared by covers and character/actor avatars).
- `lib/modules/BgmSubjectDetail/src/BgmSubjectDetail.dart` — module version constant.
- `test/modules/BgmSubjectDetail/` — model, client, color-analyzer, and widget tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for HTTP
- `path_provider` (application cache directory for `SubjectCoverImageLoader`)
- Flutter widgets for the detail page and subviews

## Planned public API

- `SubjectDetailPage` — entry page for the subject detail screen; adapts colors from the cover image (locking to dark mode for dark-dominant covers, or providing separate light/dark palettes for light-dominant covers).
  - Renders the full-bleed cover without blur behind a multi-stop vertical gradient fade into the extracted theme background color. The centered title and metadata pills (air date, rating score with star icon, rating count) sit above capsule liquid glass action buttons: "开始观看" uses `GlassButtonStyle.prominent` with the lightened theme-colored fill and pure white text/icon, while "收藏番剧" uses `GlassButtonStyle.clear` in dark mode and `GlassButtonStyle.filled` with increased top/bottom rim visibility (`rimShadeEnds`) in light mode.
  - Accepts `subjectID`, optional `preview: SubjectDetailPreview?`, `client`, `initialFavoriteState: SubjectFavoriteButtonState`, optional `favoriteStateProvider`, and action callbacks (`onFavoriteTapped`, `onWatchTapped`, `onMoreTapped`).
  - The app bar's trailing "更多" item presents a menu with "在 Bangumi 查看", which opens `https://bgm.tv/subject/{subjectID}` in the system browser and shows a message when the URL cannot be opened. `onMoreTapped` is not invoked.
  - Exposes `controller: SubjectDetailPageController` (`updateFavoriteState(...)` and themed `presentationContext` so modal sheets presented from the app shell inherit the page's dark-mode lock when active) and refreshes via `favoriteStateProvider` on load.
  - Exposes `showSubjectEpisodeDetailSheet(context, episode: ...)` and `showSubjectCharacterDetailSheet(context, character: ..., imageLoader: ...)` to present metadata and descriptions inside half/large liquid glass `GlassModalSheet`s that transition to a solid `systemBackground` fill when expanded.
  - Exposes `commentsView` for injecting a 吐槽 panel from the app layer (e.g. `BgmComments.CommentsSection`). The detail module does not depend on `BgmComments`; when unset, the 吐槽 tab keeps its placeholder.
  - Exposes `onCommentsViewportChanged` after scrolling or layout while the injected comments panel is visible. The app layer forwards it to the comments panel for automatic pagination.
- `SubjectFavoriteButtonState` / `SubjectFavoriteAccent` — decoupled display model for the favorite action button (`title`, `isFavorited`, `symbolName`, `accent`, plus `.notFavorited`).
- `SubjectDetailPreview` — optional initial header data (`title`, `coverURL`, `airDate`, `ratingScore`, `ratingTotal`) shown while `fetchSubject(id)` loads.

- `SubjectDetailClient` — fetches subject details, characters, and episode lists.
  - `fetchSubject(id)` — `GET /v0/subjects/{id}`; rejects IDs below 1 locally.
  - `fetchCharacters(subjectID)` — `GET /v0/subjects/{subject_id}/characters`; rejects IDs below 1 locally and returns the list in server order.
  - `fetchEpisodes(subjectID, type, limit = 100, offset = 0)` — `GET /v0/episodes`
    with required `subject_id` and optional `type` filter; validates `subjectID >= 1`,
    `limit` in 1...200, and `offset >= 0` locally.
  - Configurable `baseURL` (default `https://api.bgm.tv`), `userAgent`
    (default `BgmDownloader/1.0 (m20.bgm.downloader.v5; Android)`), `accessToken`
    (optional; added as `Authorization: Bearer …` when non-empty), and HTTP client.
  - Throws `SubjectDetailClientError` for invalid IDs/limit/offset, non-200 responses,
    non-HTTP responses, and decoding failures. 400/404 responses with an
    `ErrorDetail` JSON body surface as `.apiError(statusCode, error)`.
- `SubjectDetail` — full `Subject` model:
  `id`, `type` (raw `int`), `name`, `nameCn`, `summary`, `series`, `nsfw`, `locked`,
  `date?`, `platform?`, `images`, `infobox?`, `volumes`, `eps`, `totalEpisodes`,
  `rating`, `collection`, `metaTags`, `tags`.
  Helpers: `subjectType` (typed `SubjectType?`), `displayTitle`
  (Chinese title with original-title fallback), `preferredCoverURL`
  (largest cover, upgrades `http` to `https`), `infoboxByKey`.
- `SubjectImages` — `large`, `common`, `medium`, `small`, `grid` cover URLs.
- `SubjectRating` — `rank`, `total`, `count` (score → votes), `score`.
- `SubjectCollection` — `wish`, `collect`, `doing`, `onHold`, `dropped`.
- `SubjectTag` — `name`, `count`, `totalCount`.
- `SubjectInfoboxEntry` — `key` + `value` (`SubjectInfoboxValue`), with
  `SubjectInfoboxValue.keyValues` / `.values` / `.string` cases and the
  `SubjectInfoboxKeyValue` / `SubjectInfoboxValueItem` payload types.
- `SubjectType` — enum: `book=1`, `anime=2`, `music=3`, `game=4`, `real=6`.
- `SubjectEpisodeType` — enum from the API's `EpType`: `mainStory=0`, `special=1`,
  `opening=2`, `ending=3`, `preview=4`, `mad=5`, `other=6`, with `shortTitle` and
  `fullTitle` Chinese labels.
- `SubjectEpisodeAirStatus` — broadcast status enum (`aired`, `airingToday`, `upcoming`),
  computed via `SubjectEpisode.airStatus(relativeTo:)`.
- `SubjectEpisode` — episode/chapter model: `id`, `type` (raw `int`), `name`, `nameCn`,
  `sort`, `ep?`, `airdate`, `comment`, `duration`, `desc`, `disc`, `durationSeconds?`,
  `subjectID?`, plus display helpers `episodeType`, `displayNumber`, `episodeLabel`,
  `displayTitle`, `distinctOriginalTitle`, `formattedDuration`,
  `normalizedDescription`, and `airStatus(relativeTo:)`.
- `SubjectEpisodePage` — `Paged[Episode]` result: `total`, `limit`, `offset`,
  `data: List<SubjectEpisode>`; tolerates omitted pagination fields (default 0/0/0/[]).
- `SubjectDetailAPIError` / `SubjectDetailAPIErrorDetails` — `ErrorDetail` body
  for 400/404 responses.

## Notes

- The Bangumi API requires a descriptive User-Agent containing an app name and
  version. Pass a custom `userAgent` when distributing.
- Authorization is optional for subject details. NSFW subjects return 404 to
  anonymous clients; supply `accessToken` (from <https://bgm.tv/dev/app>) to view them.
- The endpoint is documented as cached for 300 seconds server-side.
- Episodes are paginated: `limit` must be 1–200 (default 100) and `offset` >= 0
  (default 0). `type` filters chapters (0 本篇, 1 SP, 2 OP, 3 ED, 4 预告, 5 MAD, 6 其他);
  omit it to return all types. `ep` and `sort` are `double` because the schema
  allows decimals; `ep` is only meaningful for main-story episodes.
- `durationSeconds` is server-parsed from `duration` and may be `0` when the
  duration string cannot be parsed; `subject_id` is optional in the schema.
- Infobox `value` is a union: a plain string, a list of `{k, v}` objects, or a
  list of `{v}` objects. Mixed arrays decode to `.values`, preserving each `v`.
- `date` and `platform` are optional in the schema; they are modeled as nullable
  strings even though the schema lists them as optional properties.
- Tabs: `概览` shows the horizontal `角色` carousel (populated from `GET /v0/subjects/{subject_id}/characters` with top-aligned circular avatars, name, `角色定位 · 声优名` subtitle, and a half/large detail sheet on tap), the expandable summary, plus an episode grid populated from `GET /v0/episodes` (loads all types, displays chapter-type filter chips only when multiple types exist, color-codes tiles by broadcast status — page theme accent color for aired, green for airing today, gray for upcoming/unknown, supports pagination via `加载更多`, and presents a half/large detail sheet with full Chinese/original titles, air date, duration, and description on tap). Both episode and character sheets use `GlassSurfaceStyle.glass` when collapsed and transition to solid `systemBackground` when expanded; `Wiki` renders the infobox entries; `统计` shows a bar chart of per-score rating counts (scores 1–10 with count labels, total ratings and rank), site-wide collection counts (wish/collect/doing/on-hold/dropped), and tag chips.
- `吐槽` displays an injected comments panel when the app layer supplies `commentsView`; filtering, automatic pagination near the bottom, retry and user-profile links are handled by `BgmComments`. Without injection it keeps the placeholder.
- The favorite button displays the current collection state via `SubjectFavoriteButtonState` / `favoriteStateProvider` and delegates taps to `onFavoriteTapped` (wired to the `BgmFavorite` editor in the app layer). The app layer presents the `BgmSourceModule` watch flow as a bottom sheet from `onWatchTapped`, using the loaded subject display title or preview title as the editable search keyword.
- `SubjectCoverImageLoader` returns cloned `ui.Image` handles from `cachedImage` and `loadImage`; callers own each returned handle and must call `dispose()`. Its disk cache resolves lazily to `<applicationCacheDirectory>/BgmSubjectDetailCoverCache` (falling back to `Directory.systemTemp`).

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
