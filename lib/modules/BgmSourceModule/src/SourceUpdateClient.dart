// BgmSourceModule
// Network client for downloading source ZIPs and checking/applying YAML updates.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';
import 'SourceModuleError.dart';
import 'SourceModuleModels.dart';
import 'SourceModuleStore.dart';

/// Raw HTTP response returned by [SourceUpdateDataFetcher].
class SourceUpdateHTTPResponse {
  final int statusCode;
  final Uri finalURL;
  final Uint8List data;

  const SourceUpdateHTTPResponse({
    required this.statusCode,
    required this.finalURL,
    required this.data,
  });
}

/// Pluggable fetcher used by [SourceUpdateClient] for testing and downloads.
typedef SourceUpdateDataFetcher = Future<SourceUpdateHTTPResponse> Function({
  required Uri url,
  required Map<String, String> headers,
  required Duration timeout,
});

/// Network client for downloading `.zip` source modules from remote URLs and
/// checking/applying updates declared via a module's `updateUrl` YAML manifest.
class SourceUpdateClient {
  final int maxZipBytes;
  final String userAgent;
  final SourceUpdateDataFetcher _fetcher;

  SourceUpdateClient({
    Dio? dio,
    this.maxZipBytes = 64 * 1024 * 1024,
    this.userAgent = 'BgmDownloader/6.0.3 (m20.bgm.downloader.v5; Android)',
    SourceUpdateDataFetcher? fetcher,
  }) : _fetcher = fetcher ?? _createDioFetcher(dio ?? Dio());

  static SourceUpdateDataFetcher _createDioFetcher(Dio dio) =>
      ({
        required Uri url,
        required Map<String, String> headers,
        required Duration timeout,
      }) async {
        final response = await dio.getUri<List<int>>(
          url,
          options: Options(
            headers: headers,
            responseType: ResponseType.bytes,
            validateStatus: (_) => true,
            receiveDataWhenStatusError: true,
            sendTimeout: timeout,
            receiveTimeout: timeout,
          ),
        );
        return SourceUpdateHTTPResponse(
          statusCode: response.statusCode ?? 0,
          finalURL: response.realUri,
          data: Uint8List.fromList(response.data ?? const <int>[]),
        );
      };

  // MARK: - Remote ZIP Download

  /// Downloads a `.zip` package from an `http://` or `https://` URL string.
  Future<Uint8List> downloadZipFromString(String rawURL) {
    final trimmed = rawURL.trim();
    final url = SourceURLResolver.resolve(trimmed);
    final scheme = url?.scheme.toLowerCase();
    if (url == null || (scheme != 'http' && scheme != 'https')) {
      return Future.error(SourceModuleError.invalidURL(rawURL));
    }
    return downloadZip(url);
  }

  /// Downloads a `.zip` package from [url].
  Future<Uint8List> downloadZip(Uri url) async {
    BgmSourceModule.logger.i('Downloading source ZIP from $url');
    final rewritten = URLRewriteCenter.rewrite(url);

    final SourceUpdateHTTPResponse response;
    try {
      response = await _fetcher(
        url: rewritten,
        headers: {'User-Agent': userAgent},
        timeout: const Duration(seconds: 30),
      );
    } on SourceModuleError catch (error) {
      BgmSourceModule.logger.e(
        'Failed to download source ZIP from $url',
        error: error,
      );
      rethrow;
    } catch (error) {
      BgmSourceModule.logger.e(
        'Network error downloading source ZIP from $url',
        error: error,
      );
      throw SourceModuleError.networkFailure(error.toString());
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      BgmSourceModule.logger.e(
        'Source ZIP download failed with HTTP ${response.statusCode}: $url',
      );
      throw SourceModuleError.networkFailure('HTTP ${response.statusCode}');
    }
    if (response.data.isEmpty) {
      BgmSourceModule.logger.e('Downloaded empty source ZIP from $url');
      throw SourceModuleError.networkFailure('下载的文件内容为空。');
    }
    if (response.data.length > maxZipBytes) {
      BgmSourceModule.logger.w(
        'Downloaded source ZIP exceeds limit (${response.data.length} > $maxZipBytes bytes)',
      );
      throw SourceModuleError.downloadSizeExceeded(maxZipBytes);
    }
    BgmSourceModule.logger.v(
      'Downloaded source ZIP (${response.data.length} bytes) from $url',
    );
    return response.data;
  }

  /// Downloads a `.zip` source package from [url], verifies its cryptographic
  /// signature (when signed) and optional [expectedPackageName], and installs
  /// or updates it in [store].
  Future<SourceInstallOutcome> downloadAndInstall(
    Uri url, {
    String? expectedPackageName,
    required SourceModuleStore store,
  }) async {
    final zipData = await downloadZip(url);

    final SourcePackage downloadedPackage;
    try {
      downloadedPackage = await SourcePackage.loadFromZipData(
        zipData,
        validateCompatibility: true,
        verifyCryptographicSignature: true,
      );
    } on SourceParserError catch (error) {
      BgmSourceModule.logger.e(
        'Failed to validate downloaded source ZIP from $url',
        error: error,
      );
      throw SourceModuleError.parserError(error);
    }

    if (expectedPackageName != null &&
        downloadedPackage.manifest.packageName != expectedPackageName) {
      BgmSourceModule.logger.e(
        "Downloaded source packageName mismatch: expected '$expectedPackageName', got '${downloadedPackage.manifest.packageName}'",
      );
      throw SourceModuleError.updatePackageNameMismatch(
        expected: expectedPackageName,
        actual: downloadedPackage.manifest.packageName,
      );
    }

    return store.installOrUpdate(zipData);
  }

  // MARK: - Remote Update Check & Apply

  /// Fetches and evaluates the YAML update manifest at `record.updateURL`.
  Future<SourceUpdateCheckResult> checkForUpdate(
    InstalledSourceRecord record, {
    SourceSemanticVersion currentParserVersion =
        BgmSourceParser.semanticVersion,
  }) async {
    final updateURL = record.updateURL;
    if (updateURL == null) {
      throw SourceModuleError.updateURLNotConfigured(record.name);
    }
    BgmSourceModule.logger.i(
      "Checking update for '${record.packageName}' from $updateURL",
    );

    final SourceUpdateHTTPResponse response;
    try {
      response = await _fetcher(
        url: URLRewriteCenter.rewrite(updateURL),
        headers: {
          'User-Agent': userAgent,
          'Accept':
              'application/x-yaml, text/yaml, text/plain;q=0.9, */*;q=0.8',
        },
        timeout: const Duration(seconds: 20),
      );
    } on SourceModuleError {
      rethrow;
    } catch (error) {
      throw SourceModuleError.networkFailure(error.toString());
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SourceModuleError.networkFailure(
        '更新接口返回 HTTP ${response.statusCode}。',
      );
    }

    final String yamlText;
    try {
      yamlText = utf8.decode(response.data);
    } on FormatException {
      throw SourceModuleError.invalidUpdateManifest('更新清单不是有效的 UTF-8 文本。');
    }

    final remoteManifest = SourceRemoteUpdateManifest.parse(
      yamlText: yamlText,
      baseUpdateURL: response.finalURL,
    );

    final declaredPkg = remoteManifest.packageName;
    if (declaredPkg != null && declaredPkg != record.packageName) {
      throw SourceModuleError.updatePackageNameMismatch(
        expected: record.packageName,
        actual: declaredPkg,
      );
    }

    if (remoteManifest.versionCode <= record.versionCode) {
      BgmSourceModule.logger.v(
        "Source '${record.packageName}' is up to date (v${record.versionName})",
      );
      return SourceUpdateCheckResult.upToDate(
        installed: record,
        remoteVersionName: remoteManifest.versionName,
        remoteVersionCode: remoteManifest.versionCode,
      );
    }

    final requiredRangeStr = remoteManifest.compatibleParserVersion;
    if (requiredRangeStr != null) {
      final requiredRange = SourceVersionRange.tryParse(requiredRangeStr);
      if (requiredRange != null &&
          !requiredRange.contains(currentParserVersion)) {
        BgmSourceModule.logger.w(
          "Update v${remoteManifest.versionName} for '${record.packageName}' requires parser $requiredRangeStr, current is $currentParserVersion",
        );
        return SourceUpdateCheckResult.incompatibleParserVersion(
          installed: record,
          remoteManifest: remoteManifest,
          currentParserVersion: currentParserVersion.toString(),
        );
      }
    }

    BgmSourceModule.logger.i(
      "Update available for '${record.packageName}': v${record.versionName} -> v${remoteManifest.versionName}",
    );
    return SourceUpdateCheckResult.updateAvailable(
      installed: record,
      remoteManifest: remoteManifest,
    );
  }

  /// Downloads the update `.zip` described by [remoteManifest], verifies optional
  /// `sha256` and package identity/signature, and applies the update into [store].
  Future<SourceInstallOutcome> performUpdate({
    required String packageName,
    required SourceRemoteUpdateManifest remoteManifest,
    required SourceModuleStore store,
  }) async {
    final zipData = await downloadZip(remoteManifest.downloadURL);

    final expectedHash = remoteManifest.sha256;
    if (expectedHash != null) {
      final actualHash = crypto.sha256.convert(zipData).toString();
      if (actualHash != expectedHash) {
        BgmSourceModule.logger.e(
          "SHA-256 mismatch updating '$packageName': expected $expectedHash, got $actualHash",
        );
        throw SourceModuleError.updateDownloadHashMismatch(
          expected: expectedHash,
          actual: actualHash,
        );
      }
    }

    final SourcePackage downloadedPackage;
    try {
      downloadedPackage = await SourcePackage.loadFromZipData(zipData);
    } on SourceParserError catch (error) {
      throw SourceModuleError.parserError(error);
    }

    if (downloadedPackage.manifest.packageName != packageName) {
      throw SourceModuleError.updatePackageNameMismatch(
        expected: packageName,
        actual: downloadedPackage.manifest.packageName,
      );
    }

    return store.installOrUpdate(zipData);
  }
}
