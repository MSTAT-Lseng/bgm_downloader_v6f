// BgmSourceParser
// Per-packageName thread-safe persistent key-value and cookie storage.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'SourceHeadlessWebView.dart';
import 'SourceParserError.dart';
import 'SourceValue.dart';

/// Serializable HTTP cookie stored in a source module's persistent store.
class SourceStoredCookie {
  final String name;
  final String value;
  final String domain;
  final String path;
  final DateTime? expiresAt;
  final bool isSecure;
  final bool isHTTPOnly;

  SourceStoredCookie({
    required this.name,
    required this.value,
    String domain = '',
    String path = '/',
    this.expiresAt,
    this.isSecure = false,
    this.isHTTPOnly = false,
  }) : domain = normalizeDomain(domain),
       path = path.isEmpty ? '/' : path;

  factory SourceStoredCookie.fromHttpCookie(
    Cookie cookie, {
    String fallbackDomain = '',
  }) {
    final resolvedDomain = cookie.domain?.trim().isNotEmpty == true
        ? cookie.domain!
        : fallbackDomain;
    DateTime? expires = cookie.expires;
    final maxAge = cookie.maxAge;
    if (maxAge != null) {
      expires = DateTime.now().toUtc().add(Duration(seconds: maxAge));
    }
    return SourceStoredCookie(
      name: cookie.name,
      value: cookie.value,
      domain: resolvedDomain,
      path: cookie.path ?? '/',
      expiresAt: expires?.toUtc(),
      isSecure: cookie.secure,
      isHTTPOnly: cookie.httpOnly,
    );
  }

  /// Parses raw `Set-Cookie` header strings for [requestURL].
  static List<SourceStoredCookie> parseSetCookieHeaders(
    List<String> headers,
    Uri requestURL,
  ) {
    final result = <SourceStoredCookie>[];
    for (final raw in headers) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      try {
        final cookie = Cookie.fromSetCookieValue(trimmed);
        result.add(
          SourceStoredCookie.fromHttpCookie(
            cookie,
            fallbackDomain: requestURL.host,
          ),
        );
      } catch (_) {
        // Ignore malformed Set-Cookie headers rather than aborting the request.
      }
    }
    return result;
  }

  bool isExpired({DateTime? at}) {
    final exp = expiresAt;
    if (exp == null) return false;
    final now = (at ?? DateTime.now()).toUtc();
    return !exp.toUtc().isAfter(now);
  }

  /// Checks whether this cookie applies to [url] at [now].
  /// Cookies saved without an explicit domain act as module-wide cookies
  /// and match any URL within the module.
  bool matches({Uri? url, DateTime? now}) {
    if (isExpired(at: now)) return false;
    if (url == null) return true;
    if (isSecure && url.scheme.toLowerCase() != 'https') return false;
    if (domain.isNotEmpty) {
      final host = url.host.toLowerCase();
      if (host.isEmpty) return false;
      if (host != domain && !host.endsWith('.$domain')) return false;
    }
    final urlPath = url.path.isEmpty ? '/' : url.path;
    if (path != '/' && !urlPath.startsWith(path)) return false;
    return true;
  }

  Map<String, Object?> toJson() => {
    'domain': domain,
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    'isHTTPOnly': isHTTPOnly,
    'isSecure': isSecure,
    'name': name,
    'path': path,
    'value': value,
  };

  factory SourceStoredCookie.fromJson(Map<String, Object?> json) {
    final rawExpires = json['expiresAt'] as String?;
    return SourceStoredCookie(
      name: json['name'] as String? ?? '',
      value: json['value'] as String? ?? '',
      domain: json['domain'] as String? ?? '',
      path: json['path'] as String? ?? '/',
      expiresAt: rawExpires != null
          ? DateTime.tryParse(rawExpires)?.toUtc()
          : null,
      isSecure: json['isSecure'] as bool? ?? false,
      isHTTPOnly: json['isHTTPOnly'] as bool? ?? false,
    );
  }

  static String normalizeDomain(String raw) {
    var trimmed = raw.trim().toLowerCase();
    while (trimmed.startsWith('.')) {
      trimmed = trimmed.substring(1);
    }
    return trimmed;
  }

  @override
  bool operator ==(Object other) =>
      other is SourceStoredCookie &&
      other.name == name &&
      other.value == value &&
      other.domain == domain &&
      other.path == path &&
      other.expiresAt?.toUtc() == expiresAt?.toUtc() &&
      other.isSecure == isSecure &&
      other.isHTTPOnly == isHTTPOnly;

  @override
  int get hashCode => Object.hash(
    name,
    value,
    domain,
    path,
    expiresAt?.toUtc(),
    isSecure,
    isHTTPOnly,
  );
}

/// Manages per-source persistent stores on disk so all features of a given
/// `packageName` share one consistent, isolated storage space.
class SourceStorageRegistry {
  static final SourceStorageRegistry shared = SourceStorageRegistry();

  final Directory? _configuredDirectory;
  Directory? _resolvedDirectory;
  final Map<String, SourcePersistentStore> _stores = {};
  Future<void> _queue = Future.value();

  SourceStorageRegistry({Directory? directory})
    : _configuredDirectory = directory;

  /// Resolves the storage root directory:
  /// `<applicationSupportDirectory>/BgmDownloader/SourceStorage`.
  Future<Directory> resolveDirectory() async {
    final configured = _configuredDirectory;
    if (configured != null) return configured;
    final cached = _resolvedDirectory;
    if (cached != null) return cached;

    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final resolved = Directory(
      '${base.path}${Platform.pathSeparator}BgmDownloader${Platform.pathSeparator}SourceStorage',
    );
    _resolvedDirectory = resolved;
    return resolved;
  }

  /// Returns the shared [SourcePersistentStore] for [packageName], creating or
  /// loading it if needed.
  Future<SourcePersistentStore> storeForPackageName(String packageName) =>
      _enqueue(() async {
        final existing = _stores[packageName];
        if (existing != null) return existing;
        final dir = await resolveDirectory();
        final file = storageFileForPackageName(packageName, inDirectory: dir);
        final created = await SourcePersistentStore.open(
          packageName: packageName,
          file: file,
        );
        _stores[packageName] = created;
        return created;
      });

  /// Deletes both cached state and the backing JSON file for [packageName].
  Future<void> removeStorage(String packageName) => _enqueue(() async {
    final store = _stores.remove(packageName);
    if (store != null) {
      await store.eraseAllFromDisk();
    } else {
      final dir = await resolveDirectory();
      final file = storageFileForPackageName(packageName, inDirectory: dir);
      if (await file.exists()) {
        await file.delete();
      }
    }
  });

  static File storageFileForPackageName(
    String packageName, {
    required Directory inDirectory,
  }) {
    final safeName = _sanitizeFileName(packageName);
    return File('${inDirectory.path}${Platform.pathSeparator}$safeName.json');
  }

  static String _sanitizeFileName(String packageName) {
    final buffer = StringBuffer();
    for (final rune in packageName.runes) {
      final isSafe =
          (rune >= 0x41 && rune <= 0x5A) || // A-Z
          (rune >= 0x61 && rune <= 0x7A) || // a-z
          (rune >= 0x30 && rune <= 0x39) || // 0-9
          rune == 0x2E || // .
          rune == 0x5F || // _
          rune == 0x2D; // -
      buffer.write(isSafe ? String.fromCharCode(rune) : '_');
    }
    return buffer.toString();
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

/// Serialized, file-backed persistent storage dedicated to a single search source
/// (`packageName`).
///
/// Every feature within the same module (`search`, `episodes`, `video`, and
/// extensions) reads and writes the exact same key-value entries and cookie jar.
class SourcePersistentStore {
  final String packageName;
  final File file;

  Map<String, SourceValue> _values;
  List<SourceStoredCookie> _cookies;
  SourceHeadlessWebViewAuthorization _headlessWebViewAuthorization;
  Future<void> _writeQueue = Future.value();

  SourcePersistentStore._({
    required this.packageName,
    required this.file,
    required this._values,
    required this._cookies,
    required this._headlessWebViewAuthorization,
  });

  /// Loads or initializes a [SourcePersistentStore] backed by [file].
  static Future<SourcePersistentStore> open({
    required String packageName,
    required File file,
  }) async {
    final (values, cookies, headlessAuth) = await _loadPayload(file);
    return SourcePersistentStore._(
      packageName: packageName,
      file: file,
      values: values,
      cookies: cookies,
      headlessWebViewAuthorization: headlessAuth,
    );
  }

  // MARK: - Key-Value Storage API

  SourceValue? valueForKey(String key) => _values[key];

  bool hasValue(String key) => _values.containsKey(key);

  List<String> keys() => _values.keys.toList()..sort();

  Map<String, SourceValue> allValues() => Map.unmodifiable(_values);

  Future<void> setValue(SourceValue value, String key) {
    if (value.isNull) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
    return _persist();
  }

  Future<void> removeValue(String key) {
    _values.remove(key);
    return _persist();
  }

  Future<void> clearValues() {
    _values.clear();
    return _persist();
  }

  // MARK: - Cookie Jar API

  /// Returns all non-expired cookies, optionally filtered to those matching [url].
  List<SourceStoredCookie> cookies({Uri? url, DateTime? now}) {
    final instant = now ?? DateTime.now();
    return _cookies
        .where((cookie) => cookie.matches(url: url, now: instant))
        .toList(growable: false);
  }

  /// Returns a name -> value dictionary of non-expired cookies (matching [url] when supplied).
  Map<String, String> cookieDictionary({Uri? url, DateTime? now}) {
    final result = <String, String>{};
    for (final cookie in cookies(url: url, now: now)) {
      result[cookie.name] = cookie.value;
    }
    return result;
  }

  /// Formats matching cookies into an HTTP `Cookie` request header string
  /// (`"a=1; b=2"`), or `null` when empty.
  String? cookieHeader({Uri? url, DateTime? now}) {
    final dict = cookieDictionary(url: url, now: now);
    if (dict.isEmpty) return null;
    final sortedKeys = dict.keys.toList()..sort();
    return sortedKeys.map((k) => '$k=${dict[k]}').join('; ');
  }

  /// Inserts or updates a single cookie and persists to disk.
  Future<void> upsertCookie(SourceStoredCookie cookie, {DateTime? now}) =>
      upsertCookies([cookie], now: now);

  /// Inserts or updates multiple cookies and persists to disk.
  Future<void> upsertCookies(
    List<SourceStoredCookie> incoming, {
    DateTime? now,
  }) async {
    if (incoming.isEmpty) return;
    final instant = now ?? DateTime.now();

    // Prune already-expired cookies first.
    _cookies.removeWhere((c) => c.isExpired(at: instant));

    for (final cookie in incoming) {
      _cookies.removeWhere(
        (c) =>
            c.name == cookie.name &&
            c.domain == cookie.domain &&
            c.path == cookie.path,
      );
      if (!cookie.isExpired(at: instant)) {
        _cookies.add(cookie);
      }
    }
    await _persist();
  }

  /// Convenience for parsing and saving raw HTTP `Set-Cookie` headers directly.
  Future<void> saveSetCookieHeaders(
    List<String> setCookieHeaders,
    Uri requestURL, {
    DateTime? now,
  }) {
    final parsed = SourceStoredCookie.parseSetCookieHeaders(
      setCookieHeaders,
      requestURL,
    );
    return upsertCookies(parsed, now: now);
  }

  /// Removes cookies matching [name] (and optional [domain]).
  Future<void> removeCookie(String name, {String? domain}) {
    final normalizedDomain = domain != null
        ? SourceStoredCookie.normalizeDomain(domain)
        : null;
    _cookies.removeWhere((cookie) {
      if (cookie.name != name) return false;
      if (normalizedDomain != null && normalizedDomain.isNotEmpty) {
        return cookie.domain == normalizedDomain;
      }
      return true;
    });
    return _persist();
  }

  /// Clears all stored cookies for this source module.
  Future<void> clearCookies() {
    _cookies.clear();
    return _persist();
  }

  // MARK: - Headless WebView Authorization API

  /// Returns the persisted per-module authorization state for invoking the headless WebView.
  SourceHeadlessWebViewAuthorization headlessWebViewAuthorization() =>
      _headlessWebViewAuthorization;

  /// Persists the user's headless WebView authorization decision for this module.
  Future<void> setHeadlessWebViewAuthorization(
    SourceHeadlessWebViewAuthorization authorization,
  ) {
    _headlessWebViewAuthorization = authorization;
    return _persist();
  }

  /// Resets the persisted headless WebView authorization decision back to
  /// [SourceHeadlessWebViewAuthorization.notDetermined].
  Future<void> resetHeadlessWebViewAuthorization() =>
      setHeadlessWebViewAuthorization(
        SourceHeadlessWebViewAuthorization.notDetermined,
      );

  /// Clears key-value entries, cookies, and headless WebView authorization and removes the backing file.
  Future<void> eraseAllFromDisk() {
    _values = {};
    _cookies = [];
    _headlessWebViewAuthorization =
        SourceHeadlessWebViewAuthorization.notDetermined;
    return _enqueueWrite(() async {
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (error) {
          throw SourceParserError.storageFailure(error.toString());
        }
      }
    });
  }

  // MARK: - Disk I/O

  static Future<
    (
      Map<String, SourceValue>,
      List<SourceStoredCookie>,
      SourceHeadlessWebViewAuthorization,
    )
  >
  _loadPayload(File file) async {
    if (!await file.exists()) {
      return (
        <String, SourceValue>{},
        <SourceStoredCookie>[],
        SourceHeadlessWebViewAuthorization.notDetermined,
      );
    }
    final String content;
    try {
      content = await file.readAsString();
    } catch (error) {
      throw SourceParserError.storageFailure(error.toString());
    }
    try {
      final decoded = jsonDecode(content);
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('Root JSON must be an object.');
      }
      final values = <String, SourceValue>{};
      final rawValues = decoded['values'];
      if (rawValues is Map) {
        for (final entry in rawValues.entries) {
          if (entry.key is String) {
            final parsed = SourceValue.fromJSONObject(entry.value);
            if (parsed != null) {
              values[entry.key as String] = parsed;
            }
          }
        }
      }
      final cookies = <SourceStoredCookie>[];
      final rawCookies = decoded['cookies'];
      if (rawCookies is List) {
        for (final item in rawCookies) {
          if (item is Map<String, Object?>) {
            cookies.add(SourceStoredCookie.fromJson(item));
          }
        }
      }
      final rawHeadlessAuth = decoded['headlessWebViewAuthorization'];
      final headlessAuth =
          (rawHeadlessAuth is String
              ? SourceHeadlessWebViewAuthorization.fromRaw(rawHeadlessAuth)
              : null) ??
          SourceHeadlessWebViewAuthorization.notDetermined;
      return (values, cookies, headlessAuth);
    } catch (error) {
      throw SourceParserError.storageFailure(
        "Corrupted storage file '${file.uri.pathSegments.last}': $error",
      );
    }
  }

  Future<void> _persist() {
    final sortedValueKeys = _values.keys.toList()..sort();
    final payload = <String, Object?>{
      'cookies': _cookies.map((c) => c.toJson()).toList(growable: false),
      if (_headlessWebViewAuthorization !=
          SourceHeadlessWebViewAuthorization.notDetermined)
        'headlessWebViewAuthorization': _headlessWebViewAuthorization.rawValue,
      'values': {
        for (final k in sortedValueKeys) k: _values[k]!.toJSONObject(),
      },
    };
    final String encoded;
    try {
      encoded = jsonEncode(payload);
    } catch (error) {
      return Future.error(SourceParserError.storageFailure(error.toString()));
    }

    return _enqueueWrite(() async {
      try {
        await file.parent.create(recursive: true);
        final tempFile = File('${file.path}.tmp');
        await tempFile.writeAsString(encoded, flush: true);
        await tempFile.rename(file.path);
      } catch (error) {
        throw SourceParserError.storageFailure(error.toString());
      }
    });
  }

  Future<void> _enqueueWrite(Future<void> Function() action) {
    final completer = Completer<void>();
    _writeQueue = _writeQueue.then((_) async {
      try {
        await action();
        completer.complete();
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}
