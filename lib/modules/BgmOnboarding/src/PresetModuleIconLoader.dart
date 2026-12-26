// BgmOnboarding
// A bounded cache shares pending icon requests between rows and sheet openings.

import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'PresetModuleClient.dart';

class PresetModuleIconLoader {
  static final shared = PresetModuleIconLoader();
  static const _timeout = Duration(seconds: 15);
  final _cache = <Uri, Future<Uint8List?>>{};
  final _dio = Dio(
    BaseOptions(
      connectTimeout: _timeout,
      receiveTimeout: _timeout,
      responseType: ResponseType.bytes,
      headers: {'User-Agent': PresetModuleClient.defaultUserAgent},
    ),
  );

  Future<Uint8List?> loadIcon(Uri url) {
    final cached = _cache.remove(url);
    if (cached != null) return _cache[url] = cached;
    if (_cache.length >= 64) _cache.remove(_cache.keys.first);
    final request = _fetch(URLRewriteCenter.rewrite(url));
    _cache[url] = request;
    request.then((bytes) {
      if (bytes == null) discard(url, request);
    });
    return request;
  }

  void discard(Uri url, Future<Uint8List?> request) {
    if (_cache[url] == request) _cache.remove(url);
  }

  Future<Uint8List?> _fetch(Uri url) async {
    try {
      final response = await _dio.getUri<List<int>>(url);
      final data = response.data;
      if (data != null && data.isNotEmpty) {
        return data is Uint8List ? data : Uint8List.fromList(data);
      }
    } on DioException {
      // A missing icon must not block module selection.
    }
    return null;
  }
}
