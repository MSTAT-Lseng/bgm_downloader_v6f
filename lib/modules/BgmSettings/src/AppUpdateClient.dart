// BgmSettings
// Network client that fetches the remote app-update manifest.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import '../../BgmLogger/BgmLogger.dart';
import 'AppUpdateManifest.dart';

class AppUpdateError implements Exception {
  final String message;

  const AppUpdateError(this.message);

  @override
  String toString() => message;
}

class AppUpdateClient {
  static final defaultManifestURL = Uri.parse(
    'https://mstat.top/bgm_downloader/update_v6/android.json',
  );
  static const defaultMaxManifestBytes = 64 * 1024;
  static const _timeout = Duration(seconds: 20);
  static final _logger = BgmLogger.module('BgmSettings');

  final Uri manifestURL;
  final String userAgent;
  final int maxManifestBytes;
  final Dio _dio;
  Future<AppUpdateManifest>? _pendingManifest;

  AppUpdateClient({
    Uri? manifestURL,
    Dio? dio,
    this.userAgent = 'BgmDownloader (m20.bgm.downloader.v5; Android)',
    this.maxManifestBytes = defaultMaxManifestBytes,
  }) : manifestURL = manifestURL ?? defaultManifestURL,
       _dio = dio ?? Dio();

  Future<AppUpdateCheckResult> checkForUpdate({
    required String currentVersion,
    int? currentBuild,
  }) async {
    final installed = AppVersion.tryParse(currentVersion);
    if (installed == null) {
      throw AppUpdateError('无法识别当前应用版本（$currentVersion）。');
    }
    final url = URLRewriteCenter.rewrite(manifestURL);
    if (!AppUpdateManifest.isHttpURL(manifestURL) ||
        !AppUpdateManifest.isHttpURL(url)) {
      throw const AppUpdateError('更新地址无效。');
    }

    // A manual check can start before the launch request has finished.
    final manifest = await (_pendingManifest ??= _fetchManifest(url)
        .whenComplete(() => _pendingManifest = null));
    final result = compareAppUpdate(
      manifest: manifest,
      currentVersion: installed,
      currentBuild: currentBuild,
    );
    _logger.i(
      'Remote version ${manifest.version}, update available: ${result.updateAvailable}',
    );
    return result;
  }

  Future<AppUpdateManifest> _fetchManifest(Uri url) async {
    _logger.i('Checking app update from $manifestURL');
    final cancelToken = CancelToken();
    try {
      final response = await _dio.getUri<ResponseBody>(
        url,
        cancelToken: cancelToken,
        options: Options(
          headers: {
            'User-Agent': userAgent,
            'Accept': 'application/json',
            'Cache-Control': 'no-cache',
          },
          connectTimeout: _timeout,
          sendTimeout: _timeout,
          receiveTimeout: _timeout,
          responseType: ResponseType.stream,
          receiveDataWhenStatusError: false,
          validateStatus: (code) => code != null && code >= 200 && code < 300,
        ),
      );
      final body = response.data;
      if (body == null) throw const AppUpdateError('更新配置格式不正确。');
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (bytes.length + chunk.length > maxManifestBytes) {
          cancelToken.cancel('Update manifest too large');
          throw AppUpdateError('更新配置过大（超过 $maxManifestBytes 字节）。');
        }
        bytes.add(chunk);
      }
      return AppUpdateManifest.fromJson(
        jsonDecode(utf8.decode(bytes.takeBytes())),
      );
    } on FormatException catch (error) {
      _logger.w('Invalid app update manifest', error: error);
      throw const AppUpdateError('更新配置格式不正确。');
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (error.type == DioExceptionType.badResponse && status != null) {
        throw AppUpdateError('更新服务器返回异常（HTTP $status）。');
      }
      rethrow;
    }
  }
}
