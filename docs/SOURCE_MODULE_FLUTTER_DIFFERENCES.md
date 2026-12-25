# Source Module Flutter Runtime Differences

This guide documents behavioral differences between the iOS (`bgm_downloader_v6i`, JavaScriptCore + SwiftSoup) and Flutter/Android (QuickJS via `flutter_js` + Dart `html` package) search source module runtimes.

For the general module format, manifest schema, and API reference, see [SOURCE_MODULE_DEVELOPER_GUIDE.md](SOURCE_MODULE_DEVELOPER_GUIDE.md).

---

## 1. Detecting the Runtime Environment

Flutter exposes two extra read-only properties on `env`. On iOS, neither property is defined (both evaluate to `undefined`).

| Property | iOS (`bgm_downloader_v6i`) | Flutter / Android (`BgmDownloader`) |
| --- | --- | --- |
| `env.runtime` | `undefined` | `"flutter"` |
| `env.htmlEngine` | `undefined` | `"dart-html"` |

Recommended detection snippet at the top of `script.js`:

```javascript
const IS_FLUTTER = env.runtime === "flutter";
const IS_DART_HTML = env.htmlEngine === "dart-html";
```

---

## 2. CSS Selector Support (`package:html` vs SwiftSoup)

On Flutter, `html.parse` / `html.parseFragment` / `el.select` / `el.selectFirst` are backed by Dart's `html` (`0.15.8`) and `csslib` packages. Unsupported selectors throw an `Error` prefixed with `Invalid CSS selector '...'`.

### Supported Selectors

| Category | Supported Syntax | Notes |
| --- | --- | --- |
| Basic | `tag`, `*`, `#id`, `.class` | Element tag names are matched lowercased (`localName`). |
| Attributes | `[attr]`, `[attr=val]`, `[attr~=val]`, `[attr\|=val]`, `[attr^=val]`, `[attr$=val]`, `[attr*=val]` | Attribute names are lowercased; **values match case-sensitively**. |
| Combinators | `A B` (descendant), `A > B` (child), `A + B` (adjacent sibling), `A ~ B` (general sibling) | Standard CSS evaluation. |
| Grouping | `sel1, sel2` | Logical OR across selectors. |
| Structural pseudo-classes | `:root`, `:empty`, `:blank`, `:first-child`, `:last-child`, `:only-child` | Standard behavior. |
| Other pseudo-classes | `:link`, `:visited` (always `false`), `:lang(prefix)` | `:before` / `:after` / `:first-line` / `:first-letter` return `false`. |
| Functional pseudo-classes | `:nth-child(N)` (integer literal **only**) | See gaps below. |
| Negation | `:not(simple)` | Single simple selector only (e.g. `:not(.disabled)`). |

### Notable Gaps and Differences vs SwiftSoup

| Feature / Selector | SwiftSoup (iOS) | Dart `html` (Flutter) |
| --- | --- | --- |
| `:nth-child(even)` / `:nth-child(odd)` | Supported | **Silently matches nothing** (returns `false`). |
| `:nth-child(2n+1)` (`An+B` syntax) | Supported | Throws `UnimplementedError` (`Invalid CSS selector`). |
| `*-of-type` (`:first-of-type`, `:nth-of-type`, `:last-of-type`, `:only-of-type`) | Supported | Throws `UnimplementedError`. |
| `:nth-last-child(...)` / `:nth-last-of-type(...)` | Supported | Throws `UnimplementedError`. |
| `:has(...)`, `:is(...)`, `:where(...)` | Supported | Throws `UnimplementedError`. |
| Complex `:not(...)` (e.g. `:not(a.foo, b)`) | Supported | Unsupported (simple selector argument only). |
| jsoup extensions: `:contains(text)`, `:containsOwn(text)`, `:containsData(text)` | Supported | Throws `UnimplementedError`. |
| jsoup extensions: `:matches(regex)`, `:matchesOwn(regex)` | Supported | Throws `UnimplementedError`. |
| jsoup extensions: `:eq(n)`, `:lt(n)`, `:gt(n)` | Supported | Throws `UnimplementedError`. |
| jsoup extensions: `[^data-]` (attribute prefix), `[attr~=regex]` | Supported | Unsupported / throws. |
| Attribute value & class selector matching | Case-insensitive in some modes | **Case-sensitive** in `querySelector`. |
| Self-matching in `el.select(selector)` | Can include `el` itself | **Never includes `el` itself** (DFS starts from `el.nodes`). |

### Workarounds / Cross-Platform Fallbacks

Replace jsoup-only selectors with plain JavaScript filtering so the same code runs cleanly on both iOS and Flutter:

```javascript
// Instead of: doc.select("div.item:eq(2)")
const items = doc.select("div.item");
const third = items[2] || null;

// Instead of: doc.select("a:contains(播放)")
const playLinks = doc.select("a").filter(function(el) {
  return el.text().indexOf("播放") >= 0;
});

// Instead of: doc.select("li:nth-child(even)")
const evenItems = doc.select("li").filter(function(_, idx) {
  return (idx + 1) % 2 === 0;
});

// Instead of: doc.select("a[href~=\\.mp4$]")
const mp4Links = doc.select("a[href]").filter(function(el) {
  return /\.mp4$/i.test(el.attr("href"));
});

// Instead of: doc.select("ul > li:first-of-type")
const firstLi = doc.select("ul > li")[0] || null;
```

---

## 3. Element Method Differences

| Method | Behavior on Flutter (`DartHTMLBridgeSession`) | Difference vs SwiftSoup (iOS) |
| --- | --- | --- |
| `el.html()` / `el.outerHtml()` | Raw `innerHtml` / `outerHtml` serialization | No pretty-printing or re-indentation; attribute order and self-closing tags follow `package:html`. |
| `el.text()` | Concatenates descendant text nodes, converts `<br>` to a single space, collapses `\s+` to `" "`, trims | Does **not** insert automatic spaces between adjacent block elements (e.g. `<p>A</p><p>B</p>` produces `"AB"` instead of `"A B"`). |
| `el.ownText()` | Concatenates direct child text nodes (and `<br>` as space), collapses whitespace, trims | Same block-boundary caveat as `text()`. |
| `el.data()` | Recursively collects text inside `<script>` / `<style>` elements and HTML comment data | Similar intent, but omits CDATA/special node normalization performed by SwiftSoup. |
| `el.tagName()` | Lowercased `localName` for elements; `"#root"` for `Document` | Matches SwiftSoup for standard HTML elements and document root. |
| `el.attr(name)` / `el.hasAttr(name)` | Lowercases attribute name; supports `abs:` prefix (delegates to `absUrl`) | Consistent with SwiftSoup for standard HTML attributes. |
| `el.hasClass(name)` | Case-insensitive check against element class tokens | Note: CSS `.ClassName` selectors in `select()` remain **case-sensitive**. |
| `el.absUrl(attr)` | Resolves against the document base URI (honors `<base href>` relative to supplied `baseURI`) using `SourceURLResolver` | Handles raw non-ASCII characters and `//` protocol-relative URLs; returns `""` when missing or unresolvable. |

---

## 4. JavaScript Engine Differences (QuickJS vs JavaScriptCore)

On Flutter/Android, scripts execute inside **QuickJS** via `flutter_js` (`0.8.7`) in a dedicated background isolate.

| Area | QuickJS (`flutter_js`) | JavaScriptCore (iOS) |
| --- | --- | --- |
| `Intl` / locale APIs | **Not available** (`typeof Intl === "undefined"`). | Built in. |
| `Date.parse(...)` | Stricter ISO-8601 parsing; avoid non-standard date strings like `"YYYY-MM-DD HH:mm:ss"` without replacing space with `"T"`. | More permissive WebKit parser. |
| `Error.stack` format | QuickJS format (`at fn (bgm://module/script.js:12)`). | JSC format (`fn@bgm://module/script.js:12`). |
| Extra globals injected by `flutter_js` | `sendMessage`, `setTimeout`, `__NATIVE_FLUTTER_JS__setTimeoutCount`, `__NATIVE_FLUTTER_JS__setTimeoutCallbacks`. | None of these exist. |
| Network polyfills (`fetch`, `XMLHttpRequest`) | **Disabled** (Flutter constructs `QuickJsRuntime2` directly without `enableFetch()`). | Not present. |
| `console` | Replaced by the BgmDownloader prelude (`log`/`debug`/`info`/`warn`/`error`). | Replaced by the BgmDownloader prelude. |
| Async / `Promise` | **Still not supported** — returned Promises must settle synchronously or execution fails, identical to iOS. | Same rule. |

> **Do not rely on `flutter_js`-injected globals.** Always use the documented runtime APIs (`http`, `storage`, `cookies`, `codec`, `url`, `html`, `console`, `bgm`, `require`). Calling `setTimeout` is unsupported and may fail or be ignored after the invocation isolate exits.

---

## 5. HTTP & Charset Differences

| Area | Flutter / Android (`dio` + `charset`) | iOS (`URLSession` + `CoreFoundation`) |
| --- | --- | --- |
| Response header casing | `res.headers` keys are **lowercased** by `dio` (e.g. `res.headers["content-type"]`). | Original server casing is often preserved. |
| Multi-value headers | Multiple values for the same header are joined with `", "`. `Set-Cookie` headers are parsed individually into the per-module cookie store before joining. | `allHeaderFields` combines values similarly. |
| Recommended header lookup | Always use **`res.header("Content-Type")`** (case-insensitive) instead of indexing `res.headers[...]` directly. | Same recommendation. |
| Supported charsets (`encoding`) | UTF-8, ASCII, ISO-8859-1/Latin-1, GBK / GB2312 / GB18030 (mapped to `gbk` table in `charset`), Shift_JIS, EUC-JP, EUC-KR, UTF-16/UTF-32, Windows-125x, ISO-8859-2..16, and other code pages in `package:charset`. | All CoreFoundation IANA charsets. |
| Missing charset: **`Big5`** | **`package:charset` 2.0.1 does not include a `Big5` decoder.** Specifying `encoding: "big5"` falls through to UTF-8 → GBK → Latin-1. | Supported via CoreFoundation. |

---

## 6. Recommended Cross-Platform Patterns

1. **Prefer standard CSS selectors** (`tag`, `.class`, `#id`, `>`, `+`, `~`, `[attr=val]`) and do filtering, indexing, and text matching in JS rather than using jsoup extensions.
2. **Always use `res.header("name")`** for case-insensitive header reads instead of `res.headers["Name"]`.
3. **Avoid `Intl` and `setTimeout`**, and normalize non-ISO date strings manually before passing them to `Date.parse`.
4. **Branch on `env.runtime === "flutter"`** only when a genuine platform workaround is required (for example, handling block-element spacing or `Big5` byte decoding via `res.bodyBase64`).
5. **Keep module scripts synchronous** — use `http.get` / `http.post` / `http.request` directly without `async`/`await`.
