// BgmSourceModule
// Localized errors thrown while installing, updating, or managing source modules.

import '../../BgmSourceParser/BgmSourceParser.dart';

/// Discriminant for [SourceModuleError].
enum SourceModuleErrorKind {
  invalidURL,
  fileReadFailed,
  sourceNotFound,
  alreadyInstalledSameOrNewer,
  updateURLNotConfigured,
  invalidUpdateManifest,
  updatePackageNameMismatch,
  updateDownloadHashMismatch,
  networkFailure,
  downloadSizeExceeded,
  persistenceFailed,
  parserError,
}

/// Errors thrown while installing, updating, loading, or managing search source modules.
class SourceModuleError implements Exception {
  final SourceModuleErrorKind kind;
  final String detail;
  final String? packageName;
  final String? installedVersionName;
  final int? installedVersionCode;
  final int? candidateVersionCode;
  final String? expected;
  final String? actual;
  final int? maxBytes;
  final SourceParserError? underlyingParserError;

  const SourceModuleError._(
    this.kind, {
    this.detail = '',
    this.packageName,
    this.installedVersionName,
    this.installedVersionCode,
    this.candidateVersionCode,
    this.expected,
    this.actual,
    this.maxBytes,
    this.underlyingParserError,
  });

  factory SourceModuleError.invalidURL(String raw) =>
      SourceModuleError._(SourceModuleErrorKind.invalidURL, detail: raw);

  factory SourceModuleError.fileReadFailed(String detail) =>
      SourceModuleError._(SourceModuleErrorKind.fileReadFailed, detail: detail);

  factory SourceModuleError.sourceNotFound(String packageName) =>
      SourceModuleError._(
        SourceModuleErrorKind.sourceNotFound,
        packageName: packageName,
      );

  factory SourceModuleError.alreadyInstalledSameOrNewer({
    required String packageName,
    required String installedVersionName,
    required int installedVersionCode,
    required int candidateVersionCode,
  }) => SourceModuleError._(
    SourceModuleErrorKind.alreadyInstalledSameOrNewer,
    packageName: packageName,
    installedVersionName: installedVersionName,
    installedVersionCode: installedVersionCode,
    candidateVersionCode: candidateVersionCode,
  );

  factory SourceModuleError.updateURLNotConfigured(String name) =>
      SourceModuleError._(
        SourceModuleErrorKind.updateURLNotConfigured,
        detail: name,
      );

  factory SourceModuleError.invalidUpdateManifest(String detail) =>
      SourceModuleError._(
        SourceModuleErrorKind.invalidUpdateManifest,
        detail: detail,
      );

  factory SourceModuleError.updatePackageNameMismatch({
    required String expected,
    required String actual,
  }) => SourceModuleError._(
    SourceModuleErrorKind.updatePackageNameMismatch,
    expected: expected,
    actual: actual,
  );

  factory SourceModuleError.updateDownloadHashMismatch({
    required String expected,
    required String actual,
  }) => SourceModuleError._(
    SourceModuleErrorKind.updateDownloadHashMismatch,
    expected: expected,
    actual: actual,
  );

  factory SourceModuleError.networkFailure(String detail) =>
      SourceModuleError._(SourceModuleErrorKind.networkFailure, detail: detail);

  factory SourceModuleError.downloadSizeExceeded(int maxBytes) =>
      SourceModuleError._(
        SourceModuleErrorKind.downloadSizeExceeded,
        maxBytes: maxBytes,
      );

  factory SourceModuleError.persistenceFailed(String detail) =>
      SourceModuleError._(
        SourceModuleErrorKind.persistenceFailed,
        detail: detail,
      );

  factory SourceModuleError.parserError(SourceParserError error) =>
      SourceModuleError._(
        SourceModuleErrorKind.parserError,
        underlyingParserError: error,
      );

  /// Localized Chinese description for UI display.
  String get errorDescription => switch (kind) {
    SourceModuleErrorKind.invalidURL => '无效的链接地址：$detail',
    SourceModuleErrorKind.fileReadFailed => '读取搜索源压缩包失败：$detail',
    SourceModuleErrorKind.sourceNotFound => '未找到包名为 $packageName 的已安装搜索源。',
    SourceModuleErrorKind.alreadyInstalledSameOrNewer =>
      '已安装相同或更高版本的该搜索源（当前 $installedVersionName / 版本代码 $installedVersionCode，导入包版本代码 $candidateVersionCode）。',
    SourceModuleErrorKind.updateURLNotConfigured => '搜索源“$detail”未配置检测更新地址。',
    SourceModuleErrorKind.invalidUpdateManifest => '远程更新清单格式无效：$detail',
    SourceModuleErrorKind.updatePackageNameMismatch =>
      '更新包包名不匹配（期望 $expected，实际为 $actual）。',
    SourceModuleErrorKind.updateDownloadHashMismatch =>
      '更新包 SHA-256 校验不一致（期望 $expected，实际 $actual）。',
    SourceModuleErrorKind.networkFailure => '网络请求失败：$detail',
    SourceModuleErrorKind.downloadSizeExceeded =>
      '下载的搜索源压缩包大小超出限制（上限 ${(maxBytes ?? 0) ~/ (1024 * 1024)} MB）。',
    SourceModuleErrorKind.persistenceFailed => '保存搜索源管理数据失败：$detail',
    SourceModuleErrorKind.parserError =>
      underlyingParserError?.errorDescription ?? detail,
  };

  @override
  String toString() => errorDescription;

  @override
  bool operator ==(Object other) =>
      other is SourceModuleError &&
      other.kind == kind &&
      other.detail == detail &&
      other.packageName == packageName &&
      other.installedVersionName == installedVersionName &&
      other.installedVersionCode == installedVersionCode &&
      other.candidateVersionCode == candidateVersionCode &&
      other.expected == expected &&
      other.actual == actual &&
      other.maxBytes == maxBytes &&
      other.underlyingParserError == underlyingParserError;

  @override
  int get hashCode => Object.hash(
    kind,
    detail,
    packageName,
    installedVersionName,
    installedVersionCode,
    candidateVersionCode,
    expected,
    actual,
    maxBytes,
    underlyingParserError,
  );
}
