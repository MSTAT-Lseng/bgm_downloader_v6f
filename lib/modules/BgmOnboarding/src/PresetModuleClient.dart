// BgmOnboarding
// Fetches the remote preset catalog through the app's URL rewrite hook.

import 'dart:convert';

import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmOnboarding.dart';
import 'PresetModuleModels.dart';

class PresetModuleClient {
  static final defaultCatalogURL = Uri.parse(
    'https://raw.githubusercontent.com/MSTAT-Lseng/bgm_downloader_modules/master/preset_list.json',
  );
  static const defaultUserAgent =
      'BgmDownloader (m20.bgm.downloader.v5; Android)';
  static const _timeout = Duration(seconds: 20);

  final Uri catalogURL;
  final String userAgent;
  final Dio _dio;

  PresetModuleClient({
    Uri? catalogURL,
    this.userAgent = defaultUserAgent,
    Dio? dio,
  }) : catalogURL = catalogURL ?? defaultCatalogURL,
       _dio = dio ?? Dio();

  Future<PresetModuleCatalog> fetchCatalog({CancelToken? cancelToken}) async {
    final url = URLRewriteCenter.rewrite(catalogURL);
    BgmOnboarding.logger.i('Fetching preset module catalog from $url');
    try {
      final response = await _dio.getUri<List<int>>(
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
          responseType: ResponseType.bytes,
          validateStatus: (_) => true,
        ),
      );
      final status = response.statusCode;
      if (status == null) throw const PresetModuleError.invalidResponse();
      if (status < 200 || status >= 300) {
        throw PresetModuleError.httpStatus(status);
      }
      final bytes = response.data;
      if (bytes == null) throw const PresetModuleError.invalidResponse();
      return PresetModuleCatalog.fromJson(jsonDecode(utf8.decode(bytes)));
    } on FormatException catch (error) {
      BgmOnboarding.logger.e('Invalid preset module catalog', error: error);
      throw PresetModuleError.decodingFailed('请检查列表格式。');
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      BgmOnboarding.logger.e('Failed to fetch preset catalog', error: error);
      throw PresetModuleError.networkFailure(switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => '连接超时，请稍后重试。',
        _ => '请检查网络连接。',
      });
    }
  }
}
