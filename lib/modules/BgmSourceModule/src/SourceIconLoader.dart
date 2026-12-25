// BgmSourceModule
// Asynchronous loader and bounded memory cache for search source icons.

import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'SourceModuleModels.dart';
import 'SourceModuleStore.dart';

/// Asynchronous loader and memory cache for search source icons
/// (both extracted local icon files and remote HTTP(S) URLs).
class SourceIconLoader {
  static final SourceIconLoader shared = SourceIconLoader();

  static const int maxCachedEntries = 128;
  static const String userAgent =
      'BgmDownloader/6.0.1 (m20.bgm.downloader.v5; Android)';

  final Dio _dio;
  final LinkedHashMap<String, Uint8List> _cache =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _inFlight = {};

  SourceIconLoader({Dio? dio}) : _dio = dio ?? _createDefaultDio();

  static Dio _createDefaultDio() => Dio(
    BaseOptions(
      responseType: ResponseType.bytes,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      validateStatus: (status) =>
          status != null && status >= 200 && status < 300,
    ),
  );

  /// Returns cached icon bytes for [record], or `null` when not cached.
  Uint8List? cachedBytes(InstalledSourceRecord record) {
    final key = _cacheKey(record);
    final hit = _cache.remove(key);
    if (hit == null) return null;
    // Refresh LRU order.
    _cache[key] = hit;
    return hit;
  }

  /// Removes cached icons belonging to [packageName].
  void invalidate(String packageName) {
    final prefix = '$packageName:';
    _cache.removeWhere((key, _) => key.startsWith(prefix));
  }

  /// Loads and validates icon image bytes for [record], checking local storage
  /// first and falling back to [record.remoteIconURL] upgraded to HTTPS.
  Future<Uint8List?> loadIcon(
    InstalledSourceRecord record,
    SourceModuleStore store,
  ) {
    final key = _cacheKey(record);
    final hit = cachedBytes(record);
    if (hit != null) return Future<Uint8List?>.value(hit);

    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = _fetchAndValidate(record, store)
        .then((bytes) {
          if (bytes != null) {
            _insertCache(key, bytes);
          }
          return bytes;
        })
        .whenComplete(() {
          _inFlight.remove(key);
        });
    _inFlight[key] = future;
    return future;
  }

  Future<Uint8List?> _fetchAndValidate(
    InstalledSourceRecord record,
    SourceModuleStore store,
  ) async {
    if (record.localIconFileName != null) {
      try {
        final localBytes = await store.localIconData(record.packageName);
        if (localBytes != null &&
            localBytes.isNotEmpty &&
            await _canDecodeImage(localBytes)) {
          return localBytes;
        }
      } catch (_) {}
    }

    final remoteURL = _upgradedHTTPSURL(record.remoteIconURL);
    if (remoteURL != null) {
      try {
        final rewritten = URLRewriteCenter.rewrite(remoteURL);
        final response = await _dio.getUri<List<int>>(
          rewritten,
          options: Options(
            headers: const {'User-Agent': userAgent},
            responseType: ResponseType.bytes,
          ),
        );
        final data = response.data;
        if (data != null && data.isNotEmpty) {
          final bytes = Uint8List.fromList(data);
          if (await _canDecodeImage(bytes)) {
            return bytes;
          }
        }
      } catch (_) {}
    }

    return null;
  }

  static Future<bool> _canDecodeImage(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 156,
        targetHeight: 156,
      );
      final frame = await codec.getNextFrame();
      frame.image.dispose();
      codec.dispose();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _insertCache(String key, Uint8List bytes) {
    _cache.remove(key);
    _cache[key] = bytes;
    while (_cache.length > maxCachedEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  String _cacheKey(InstalledSourceRecord record) =>
      '${record.packageName}:${record.versionCode}:${record.updatedAt.millisecondsSinceEpoch}';

  static Uri? _upgradedHTTPSURL(Uri? url) {
    if (url == null) return null;
    if (url.scheme.toLowerCase() == 'http') {
      return url.replace(scheme: 'https');
    }
    return url;
  }
}
