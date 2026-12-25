// BgmFavorite
// Cover image loader with off-main-thread decoding and downsampling,
// memory/disk caching, and in-flight request deduplication.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmFavorite.dart';

/// Decodes and optionally downsamples encoded image [bytes] so the longest side
/// does not exceed [maxPixelSize].
typedef FavoriteCoverImageDecoder = Future<ui.Image?> Function(
  Uint8List bytes,
  int maxPixelSize,
);

/// Loads, downsamples, decodes, and caches cover images for the favorites list.
///
/// Every [ui.Image] returned by [cachedImage] or [loadImage] is a cloned handle
/// owned by the caller; callers must call `dispose()` on it when no longer
/// needed.
class FavoriteCoverImageLoader {
  static final FavoriteCoverImageLoader shared = FavoriteCoverImageLoader();

  static const String defaultUserAgent =
      'BgmDownloader/${BgmFavorite.version} (m20.bgm.downloader.v5; Android)';
  static const int defaultMaxPixelSize = 400;
  static const int defaultMaxMemoryEntries = 120;
  static const int defaultMaxMemoryBytes = 30 * 1024 * 1024;
  static const int defaultMaxDiskBytes = 100 * 1024 * 1024;

  final Dio _dio;
  final String userAgent;
  final Directory? _configuredCacheDirectory;
  final bool _enableDiskCache;
  final int maxMemoryEntries;
  final int maxMemoryBytes;
  final int maxDiskBytes;
  final FavoriteCoverImageDecoder _decoder;

  Directory? _resolvedCacheDirectory;
  final LinkedHashMap<String, _MemoryCacheEntry> _memoryCache =
      LinkedHashMap<String, _MemoryCacheEntry>();
  int _totalMemoryBytes = 0;

  final Map<String, _InFlightRequest> _inFlight = <String, _InFlightRequest>{};
  bool _isPruningDisk = false;

  FavoriteCoverImageLoader({
    Dio? dio,
    this.userAgent = defaultUserAgent,
    Directory? cacheDirectory,
    this._enableDiskCache = true,
    this.maxMemoryEntries = defaultMaxMemoryEntries,
    this.maxMemoryBytes = defaultMaxMemoryBytes,
    this.maxDiskBytes = defaultMaxDiskBytes,
    FavoriteCoverImageDecoder? decoder,
  }) : _dio = dio ?? Dio(),
       _configuredCacheDirectory = cacheDirectory,
       _decoder = decoder ?? _defaultDecodeAndDownsample;

  /// Computes the target pixel ceiling for the longest side of a decoded cover.
  static int computeMaxPixelSize(ui.Size targetSize, double devicePixelRatio) {
    final longestSide = math.max(targetSize.width, targetSize.height);
    if (longestSide <= 0) {
      return defaultMaxPixelSize;
    }
    final effectiveScale = devicePixelRatio > 0 ? devicePixelRatio : 2.0;
    return math.max((longestSide * effectiveScale).ceil(), 64);
  }

  /// Synchronously returns a cloned decoded cached image matching [url] and
  /// [targetSize], or `null` on a cache miss.
  ///
  /// The caller owns the returned handle and must call `dispose()` when done.
  ui.Image? cachedImage(
    Uri url, {
    required ui.Size targetSize,
    required double devicePixelRatio,
  }) {
    final maxPixelSize = computeMaxPixelSize(targetSize, devicePixelRatio);
    final key = _cacheKey(url, maxPixelSize);
    final entry = _memoryCache.remove(key);
    if (entry == null) {
      return null;
    }
    // Move to the end to mark as most recently used.
    _memoryCache[key] = entry;
    return entry.image.clone();
  }

  /// Downloads (or reads from disk cache), downsamples, and decodes an image.
  /// Concurrent requests for the same URL and size share a single underlying
  /// task and cancel it only when all waiters cancel.
  ///
  /// The caller owns the returned [ui.Image] handle and must call `dispose()`
  /// when done.
  Future<ui.Image?> loadImage(
    Uri url, {
    required ui.Size targetSize,
    required double devicePixelRatio,
    CancelToken? cancelToken,
  }) {
    if (cancelToken?.isCancelled ?? false) {
      return Future<ui.Image?>.value(null);
    }

    final cached = cachedImage(
      url,
      targetSize: targetSize,
      devicePixelRatio: devicePixelRatio,
    );
    if (cached != null) {
      return Future<ui.Image?>.value(cached);
    }

    final maxPixelSize = computeMaxPixelSize(targetSize, devicePixelRatio);
    final key = _cacheKey(url, maxPixelSize);
    final completer = Completer<ui.Image?>();
    final waiter = _InFlightWaiter(
      completer: completer,
      cancelToken: cancelToken,
    );

    final existing = _inFlight[key];
    if (existing != null) {
      existing.waiters.add(waiter);
      _attachCancellation(key, existing, waiter);
      return completer.future;
    }

    final request = _InFlightRequest(
      sharedCancelToken: CancelToken(),
      waiters: <_InFlightWaiter>[waiter],
    );
    _inFlight[key] = request;
    _attachCancellation(key, request, waiter);

    unawaited(_runInFlight(key, request, url, maxPixelSize));
    return completer.future;
  }

  /// Disposes and removes all decoded images held in the memory cache.
  void clearMemoryCache() {
    for (final entry in _memoryCache.values) {
      entry.image.dispose();
    }
    _memoryCache.clear();
    _totalMemoryBytes = 0;
  }

  void _attachCancellation(
    String key,
    _InFlightRequest request,
    _InFlightWaiter waiter,
  ) {
    final token = waiter.cancelToken;
    if (token == null) {
      return;
    }
    token.whenCancel.then((_) {
      if (waiter.completer.isCompleted) {
        return;
      }
      request.waiters.remove(waiter);
      waiter.completer.complete(null);
      if (request.waiters.isEmpty && identical(_inFlight[key], request)) {
        _inFlight.remove(key);
        if (!request.sharedCancelToken.isCancelled) {
          request.sharedCancelToken.cancel('All image waiters cancelled');
        }
      }
    });
  }

  Future<void> _runInFlight(
    String key,
    _InFlightRequest request,
    Uri url,
    int maxPixelSize,
  ) async {
    ui.Image? decoded;
    try {
      decoded = await _fetchAndDecode(
        url: url,
        maxPixelSize: maxPixelSize,
        cancelToken: request.sharedCancelToken,
      );
    } finally {
      if (identical(_inFlight[key], request)) {
        _inFlight.remove(key);
      }

      final waiters = List<_InFlightWaiter>.of(request.waiters);
      request.waiters.clear();

      if (decoded != null) {
        _insertMemoryCache(key, decoded.clone());
        for (final waiter in waiters) {
          if (!waiter.completer.isCompleted) {
            if (waiter.cancelToken?.isCancelled ?? false) {
              waiter.completer.complete(null);
            } else {
              waiter.completer.complete(decoded.clone());
            }
          }
        }
        decoded.dispose();
      } else {
        for (final waiter in waiters) {
          if (!waiter.completer.isCompleted) {
            waiter.completer.complete(null);
          }
        }
      }
    }
  }

  Future<ui.Image?> _fetchAndDecode({
    required Uri url,
    required int maxPixelSize,
    required CancelToken cancelToken,
  }) async {
    var bytes = await _readFromDiskCache(url);
    if (cancelToken.isCancelled) {
      return null;
    }

    if (bytes == null) {
      final rewrittenURL = URLRewriteCenter.rewrite(url);
      try {
        final response = await _dio.getUri<List<int>>(
          rewrittenURL,
          cancelToken: cancelToken,
          options: Options(
            headers: <String, String>{'User-Agent': userAgent},
            responseType: ResponseType.bytes,
            validateStatus: (_) => true,
          ),
        );
        if (cancelToken.isCancelled) {
          return null;
        }

        final statusCode = response.statusCode ?? -1;
        final responseData = response.data;
        if (statusCode < 200 || statusCode > 299) {
          BgmFavorite.logger.w(
            'Favorite cover request returned HTTP $statusCode: $url',
          );
          return null;
        }
        if (responseData == null || responseData.isEmpty) {
          BgmFavorite.logger.w('Favorite cover response was empty: $url');
          return null;
        }

        bytes = responseData is Uint8List
            ? responseData
            : Uint8List.fromList(responseData);
        unawaited(_writeToDiskCache(url, bytes));
      } catch (error) {
        if (!cancelToken.isCancelled &&
            !(error is DioException && error.type == DioExceptionType.cancel)) {
          BgmFavorite.logger.v('Favorite cover download failed ($url): $error');
        }
        return null;
      }
    }

    if (cancelToken.isCancelled) {
      return null;
    }

    try {
      final image = await _decoder(bytes, maxPixelSize);
      if (cancelToken.isCancelled) {
        image?.dispose();
        return null;
      }
      if (image == null) {
        BgmFavorite.logger.w(
          'Failed to decode favorite cover (${bytes.length} bytes): $url',
        );
      }
      return image;
    } catch (error) {
      if (!cancelToken.isCancelled) {
        BgmFavorite.logger.w(
          'Failed to decode favorite cover (${bytes.length} bytes): $url | $error',
        );
      }
      return null;
    }
  }

  void _insertMemoryCache(String key, ui.Image image) {
    final byteCost = math.max(image.width * image.height * 4, 1);
    if (maxMemoryEntries <= 0 ||
        maxMemoryBytes <= 0 ||
        byteCost > maxMemoryBytes) {
      image.dispose();
      return;
    }

    final previous = _memoryCache.remove(key);
    if (previous != null) {
      _totalMemoryBytes -= previous.byteCost;
      previous.image.dispose();
    }

    _memoryCache[key] = _MemoryCacheEntry(image: image, byteCost: byteCost);
    _totalMemoryBytes += byteCost;

    while (_memoryCache.length > maxMemoryEntries ||
        _totalMemoryBytes > maxMemoryBytes) {
      final oldestKey = _memoryCache.keys.first;
      final oldest = _memoryCache.remove(oldestKey)!;
      _totalMemoryBytes -= oldest.byteCost;
      oldest.image.dispose();
    }
  }

  Future<Directory?> _resolveCacheDirectory() async {
    if (!_enableDiskCache) {
      return null;
    }
    if (_resolvedCacheDirectory != null) {
      return _resolvedCacheDirectory;
    }
    if (_configuredCacheDirectory != null) {
      _resolvedCacheDirectory = _configuredCacheDirectory;
      return _resolvedCacheDirectory;
    }
    Directory base;
    try {
      base = await getApplicationCacheDirectory();
    } on MissingPluginException {
      base = Directory.systemTemp;
    } on PlatformException {
      base = Directory.systemTemp;
    }
    _resolvedCacheDirectory = Directory(
      '${base.path}${Platform.pathSeparator}BgmFavoriteCoverCache',
    );
    return _resolvedCacheDirectory;
  }

  Future<Uint8List?> _readFromDiskCache(Uri url) async {
    final directory = await _resolveCacheDirectory();
    if (directory == null) {
      return null;
    }
    try {
      final file = _diskCacheFile(directory, url);
      if (!await file.exists()) {
        return null;
      }
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _writeToDiskCache(Uri url, Uint8List bytes) async {
    final directory = await _resolveCacheDirectory();
    if (directory == null || maxDiskBytes <= 0) {
      return;
    }
    try {
      await directory.create(recursive: true);
      final target = _diskCacheFile(directory, url);
      final temp = File('${target.path}.tmp');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
    } on FileSystemException {
      return;
    }
    await _pruneDiskCacheIfNeeded(directory);
  }

  Future<void> _pruneDiskCacheIfNeeded(Directory directory) async {
    if (_isPruningDisk) {
      return;
    }
    _isPruningDisk = true;
    try {
      final entries = <({File file, FileStat stat})>[];
      var totalBytes = 0;

      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.img')) {
          continue;
        }
        try {
          final stat = await entity.stat();
          totalBytes += stat.size;
          entries.add((file: entity, stat: stat));
        } on FileSystemException {
          continue;
        }
      }

      if (totalBytes <= maxDiskBytes) {
        return;
      }

      entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      for (final entry in entries) {
        if (totalBytes <= maxDiskBytes) {
          break;
        }
        try {
          await entry.file.delete();
          totalBytes -= entry.stat.size;
        } on FileSystemException {
          continue;
        }
      }
    } on FileSystemException {
      return;
    } finally {
      _isPruningDisk = false;
    }
  }

  File _diskCacheFile(Directory directory, Uri url) {
    final hash = _stableHexHash(url.toString());
    return File('${directory.path}${Platform.pathSeparator}$hash.img');
  }

  static String _cacheKey(Uri url, int maxPixelSize) => '$url#$maxPixelSize';

  /// Produces a deterministic 128-bit lowercase hex hash from UTF-8 bytes
  /// using four independent 32-bit FNV-1a lanes.
  static String _stableHexHash(String input) {
    final bytes = utf8.encode(input);
    const mask = 0xFFFFFFFF;
    const prime = 0x01000193;
    var h0 = 0x811C9DC5;
    var h1 = 0x9E3779B9;
    var h2 = 0x85EBCA6B;
    var h3 = 0xC2B2AE35;

    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      h0 = ((h0 ^ b) * prime) & mask;
      h1 = ((h1 ^ (b + i)) * prime) & mask;
      h2 = ((h2 ^ (b ^ ((i * 31) & 0xFF))) * prime) & mask;
      h3 = ((h3 ^ ((b + (i * 17)) & 0xFF)) * prime) & mask;
    }

    return h0.toRadixString(16).padLeft(8, '0') +
        h1.toRadixString(16).padLeft(8, '0') +
        h2.toRadixString(16).padLeft(8, '0') +
        h3.toRadixString(16).padLeft(8, '0');
  }

  static Future<ui.Image?> _defaultDecodeAndDownsample(
    Uint8List bytes,
    int maxPixelSize,
  ) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);

      final width = descriptor.width;
      final height = descriptor.height;
      int? targetWidth;
      int? targetHeight;
      final longestSide = math.max(width, height);
      if (maxPixelSize > 0 && longestSide > maxPixelSize) {
        final scale = maxPixelSize / longestSide;
        targetWidth = math.max((width * scale).round(), 1);
        targetHeight = math.max((height * scale).round(), 1);
      }

      codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}

class _MemoryCacheEntry {
  final ui.Image image;
  final int byteCost;

  const _MemoryCacheEntry({required this.image, required this.byteCost});
}

class _InFlightRequest {
  final CancelToken sharedCancelToken;
  final List<_InFlightWaiter> waiters;

  _InFlightRequest({required this.sharedCancelToken, required this.waiters});
}

class _InFlightWaiter {
  final Completer<ui.Image?> completer;
  final CancelToken? cancelToken;

  const _InFlightWaiter({required this.completer, required this.cancelToken});
}
