// BgmSourceModule
// Global persistent WebView data store and disk-backed sessionStorage bridge.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';

import 'BgmSourceModule.dart';

/// Global persistent WebView data store shared across source browser WebViews.
///
/// Storage is independent of individual search source modules and isolated from
/// `SourcePersistentStore`. Cookies, `localStorage`, `IndexedDB`, and caches
/// are managed by the Android WebView singleton; `sessionStorage` is mirrored
/// per origin to disk so login/state tokens survive page reopenings.
class SourceWebViewDataStore {
  static final SourceWebViewDataStore shared = SourceWebViewDataStore();

  static const String sessionStorageMessageHandlerName = 'bgmSessionStorage';

  static const String sessionStorageCaptureScript = r'''
(function () {
    try {
        var origin = window.location && window.location.origin;
        if (!origin || origin === 'null' || (origin.indexOf('http://') !== 0 && origin.indexOf('https://') !== 0)) {
            return null;
        }
        var storage = window.sessionStorage;
        if (!storage) {
            return null;
        }
        var entries = {};
        for (var i = 0; i < storage.length; i++) {
            var key = storage.key(i);
            if (key !== null) {
                entries[key] = storage.getItem(key) || '';
            }
        }
        return { origin: origin, entries: entries };
    } catch (e) {
        return null;
    }
})();
''';

  final File? _configuredFile;
  File? _resolvedFile;
  Map<String, Map<String, String>> _sessionStorageByOrigin = {};
  bool _loaded = false;

  SourceWebViewDataStore({File? sessionStorageFile})
    : _configuredFile = sessionStorageFile;

  static bool isSupportedOrigin(String origin) =>
      origin != 'null' &&
      (origin.startsWith('http://') || origin.startsWith('https://'));

  Future<File> _resolveFile() async {
    final configured = _configuredFile;
    if (configured != null) return configured;
    final cached = _resolvedFile;
    if (cached != null) return cached;

    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final file = File(
      '${base.path}${Platform.pathSeparator}BgmDownloader${Platform.pathSeparator}WebViewStorage${Platform.pathSeparator}session_storage.json',
    );
    _resolvedFile = file;
    return file;
  }

  /// Ensures persisted `sessionStorage` snapshots are loaded from disk.
  Future<void> prepare() async {
    if (_loaded) return;
    _loaded = true;
    final file = await _resolveFile();
    if (!await file.exists()) return;
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final loaded = <String, Map<String, String>>{};
        for (final entry in decoded.entries) {
          final origin = entry.key;
          final val = entry.value;
          if (origin is String && isSupportedOrigin(origin) && val is Map) {
            loaded[origin] = {
              for (final kv in val.entries)
                if (kv.key is String && kv.value != null)
                  kv.key as String: kv.value.toString(),
            };
          }
        }
        _sessionStorageByOrigin = loaded;
      }
    } catch (error) {
      BgmSourceModule.logger.w(
        'Failed to load persisted WebView sessionStorage from ${file.path}: $error',
      );
    }
  }

  Map<String, Map<String, String>> sessionStorageSnapshots({
    Set<String> excluding = const {},
  }) {
    final out = <String, Map<String, String>>{};
    for (final entry in _sessionStorageByOrigin.entries) {
      if (!excluding.contains(entry.key) && entry.value.isNotEmpty) {
        out[entry.key] = Map<String, String>.unmodifiable(entry.value);
      }
    }
    return out;
  }

  Future<void> saveSessionStorage(
    Map<String, String> entries, {
    required String forOrigin,
  }) async {
    if (!isSupportedOrigin(forOrigin)) return;
    await prepare();
    if (entries.isEmpty) {
      if (_sessionStorageByOrigin.remove(forOrigin) == null) return;
    } else {
      final existing = _sessionStorageByOrigin[forOrigin];
      if (existing != null && _mapEquals(existing, entries)) return;
      _sessionStorageByOrigin[forOrigin] = Map<String, String>.from(entries);
    }
    await _persistSessionStorage();
  }

  /// Creates the `documentStart` [UserScript] that hydrates `sessionStorage`
  /// and forwards updates back through `flutter_inappwebview`'s JS handler.
  UserScript makeSessionStorageUserScript({
    Set<String> excludingHydratedOrigins = const {},
  }) {
    final snapshots = sessionStorageSnapshots(
      excluding: excludingHydratedOrigins,
    );
    final jsonLiteral = jsonEncode(snapshots)
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
    final source =
        '''
(function () {
    var snapshots = $jsonLiteral;
    function currentValidOrigin() {
        var origin = window.location && window.location.origin;
        if (!origin || origin === 'null' || (origin.indexOf('http://') !== 0 && origin.indexOf('https://') !== 0)) {
            return null;
        }
        return origin;
    }
    function postMessage(payload) {
        try {
            if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
                window.flutter_inappwebview.callHandler('$sessionStorageMessageHandlerName', payload);
            }
        } catch (e) {}
    }
    var origin = currentValidOrigin();
    if (!origin) {
        return;
    }
    try {
        var storage = window.sessionStorage;
        var saved = snapshots[origin];
        if (saved && storage && storage.length === 0) {
            var keys = Object.keys(saved);
            for (var i = 0; i < keys.length; i++) {
                storage.setItem(keys[i], saved[keys[i]]);
            }
        }
    } catch (e) {}
    postMessage({ type: 'hydrated', origin: origin });

    function save() {
        var currentOrigin = currentValidOrigin();
        if (!currentOrigin) {
            return;
        }
        try {
            var storage = window.sessionStorage;
            if (!storage) {
                return;
            }
            var entries = {};
            for (var i = 0; i < storage.length; i++) {
                var key = storage.key(i);
                if (key !== null) {
                    entries[key] = storage.getItem(key) || '';
                }
            }
            postMessage({ type: 'save', origin: currentOrigin, entries: entries });
        } catch (e) {}
    }
    window.addEventListener('pagehide', save, true);
    document.addEventListener('visibilitychange', function () {
        if (document.visibilityState === 'hidden') {
            save();
        }
    }, true);
})();
''';

    return UserScript(
      groupName: 'bgmSessionStorage',
      source: source,
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      forMainFrameOnly: false,
    );
  }

  /// Clears all persisted global WebView cookies, `localStorage`, `IndexedDB`,
  /// `sessionStorage`, and disk/memory caches.
  Future<void> clearAllData() async {
    _sessionStorageByOrigin.clear();
    _loaded = true;
    final file = await _resolveFile();
    if (await file.exists()) {
      await file.delete();
    }

    try {
      await CookieManager.instance().deleteAllCookies();
    } on MissingPluginException {
      // Ignore in environments without platform WebView implementation.
    } catch (error) {
      BgmSourceModule.logger.w('Failed to delete WebView cookies: $error');
    }

    try {
      await WebStorageManager.instance().deleteAllData();
    } on MissingPluginException {
      // Ignore in environments without platform WebView implementation.
    } catch (error) {
      BgmSourceModule.logger.w('Failed to delete WebView storage: $error');
    }

    try {
      await InAppWebViewController.clearAllCache(includeDiskFiles: true);
    } on MissingPluginException {
      // Ignore in environments without platform WebView implementation.
    } catch (error) {
      BgmSourceModule.logger.w('Failed to clear WebView cache: $error');
    }

    BgmSourceModule.logger.i('Cleared global WebView cache and website data');
  }

  Future<void> _persistSessionStorage() async {
    try {
      final file = await _resolveFile();
      await file.parent.create(recursive: true);
      final sortedOrigins = _sessionStorageByOrigin.keys.toList()..sort();
      final sortedPayload = <String, Map<String, String>>{};
      for (final origin in sortedOrigins) {
        final entries = _sessionStorageByOrigin[origin]!;
        final sortedKeys = entries.keys.toList()..sort();
        sortedPayload[origin] = {for (final k in sortedKeys) k: entries[k]!};
      }
      final encoded = jsonEncode(sortedPayload);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(encoded, flush: true);
      await temp.rename(file.path);
    } catch (error) {
      BgmSourceModule.logger.e(
        'Failed to persist WebView sessionStorage',
        error: error,
      );
    }
  }

  static bool _mapEquals(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }
}
