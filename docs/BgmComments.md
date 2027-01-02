# BgmComments

## Status

Data layer and UI implemented. The app injects the comments panel into the
subject detail screen's 吐槽 tab.

## Responsibility

Fetch and parse Bangumi subject 吐槽 (short comments): username, user ID,
rating, watch status, timestamp, text, likes, like emojis, and comment ID, with
pagination and interest-status filtering.

The Bangumi open API has no comments endpoint (`api.bgm.tv/subject/{id}/comments`
and `v0/subjects/{id}/comments` both return 404), so the client scrapes the
server-rendered page at `https://bgm.tv/subject/{id}/comments`. No login is
required.

## Structure

- `lib/modules/BgmComments/BgmComments.dart` — module barrel file.
- `lib/modules/BgmComments/src/BgmComments.dart` — version marker.
- `lib/modules/BgmComments/src/CommentModels.dart` — `BangumiComment`, `CommentPageInfo`, `CommentInterestType`.
- `lib/modules/BgmComments/src/CommentsParser.dart` — pure HTML parser using the `html` package.
- `lib/modules/BgmComments/src/CommentsClient.dart` — Dio fetch client with retries and cross-page deduplication.
- `lib/modules/BgmComments/src/CommentsError.dart` — localized errors.
- `lib/modules/BgmComments/src/CommentsSection.dart` — embeddable panel: one self-sizing vertical stack holding filter toggles, comment cards and status/load-more footer as one integrated list; scrolls with the host page, with automatic load-more near the bottom and error retry.
- `lib/modules/BgmComments/src/CommentCard.dart` — self-sizing card showing user, rating, status, time, text, likes and like-emoji images.
- `test/modules/BgmComments/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- `dio` for HTTP, `html` for parsing
- Flutter widgets for the panel

## Public API

- `CommentInterestType` — `all`, `wishes`, `collections`, `doings`, `onHold`, `dropped`.
- `BangumiComment` — one short comment with 14 fields.
- `CommentPageInfo` — `page` / `totalPages`.
- `CommentPage` — `subjectTitle`, `comments`, `pageInfo`.
- `CommentsParser.parse(html, subjectID, baseURL, page, now)` — parse one HTML page.
- `CommentsParser.parseTimestamp(value, now)` — convert a site timestamp string to
  an ISO-8601 local time string, or `null`.
- `CommentsClient` — `commentsURL(subjectID, page, interestType)`, `fetchPage(...)`, `fetchComments(...)`.
- `CommentInterestType.displayName` — Chinese filter chip label.
- `CommentsSection` — takes `subjectID`, an optional `client`, `dateProvider`,
  and `onOpenUserProfile`. Its public state exposes `loadMoreIfNeeded(...)` for
  the host scroll view. Inject it into a host page; the panel self-sizes to its
  content with no inner scroll view and scrolls with the host page. It loads on
  first appearance and manages its own filtering and pagination. The next page
  loads within 80 logical pixels of the host scroll view's bottom, with one
  request at a time. Failures pause automatic loading; retry preserves existing
  comments and requests the failed page again.

## Implementation notes

- The page declares `ISO-8859-1` but returns UTF-8 bytes; the client decodes
  responses explicitly as UTF-8.
- User profile links are absolutized against the configured base URL.
- Comment ID comes from `div.likes_grid@id` (`likes_grid_<id>`).
- Likes are summed from the `data_likes_list` JS object by parsing it as JSON
  (never executing page scripts); both dict (keyed by emoji) and list shapes are
  accepted, with emojis de-duplicated. When the JS object is absent, visible
  `.num` spans are summed instead.
- Relative timestamps (`35m ago`, `2h 54m ago`, `1d 3h ago`, `just now`) are
  resolved against the supplied `now`; absolute timestamps (`2026-1-20 11:25`)
  are kept in the site-local calendar.
- Pagination reads `( current / total )` from `span.p_edge`; filtered pages fall
  back to the largest `?page=N` link.
- Requests use a custom User-Agent and `Referer: https://bgm.tv/`. Failed
  requests are retried; `fetchComments` stops at the last page or the optional
  page/comment limits and de-duplicates by comment ID.
- The UI is injected into `BgmSubjectDetail` through a `commentsView` property,
  so `BgmSubjectDetail` does not depend on `BgmComments`. The app layer composes
  both modules, supplies the user-profile open handler, and connects
  `onCommentsViewportChanged` to `loadMoreIfNeeded`.
- Like-emoji images are loaded from `https://bgm.tv/img/smiles/tv/{id}.gif` and
  cached in memory.
- Filter button selection colors read the host `CupertinoTheme` accent color
  and brightness (lightened translucent accent fill with accent label when
  selected, `secondaryLabel` when unselected) so injected hosts such as
  `BgmSubjectDetail` can theme the bar without a module dependency.

## Validation policy

Only syntax/file-format checks are run by default. Building and running tests
require explicit user approval.
