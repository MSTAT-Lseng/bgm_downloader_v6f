// BgmSourceParser
// Localized error types for unpacking, validating, or executing source modules.

import 'SourceHeadlessWebView.dart';

/// Discriminant for [SourceParserError].
enum SourceParserErrorKind {
  invalidZipArchive,
  zipEntryLimitExceeded,
  unsafeArchivePath,
  missingManifest,
  invalidYAML,
  invalidManifest,
  incompatibleParserVersion,
  missingScriptFile,
  signatureVerificationFailed,
  updateValidationFailed,
  storageFailure,
  invalidRequestConfiguration,
  networkFailure,
  httpRequestLimitExceeded,
  scriptExecutionFailed,
  invalidScriptOutput,
  featureNotConfigured,
  cookieVerificationNotConfigured,
  headlessWebViewExecutionFailed,
  headlessWebViewTimedOut,
}

/// Errors produced while unpacking, validating, or executing a search source module.
class SourceParserError implements Exception {
  final SourceParserErrorKind kind;
  final String detail;
  final int? line;
  final int? limit;
  final String? function;
  final String? requiredRange;
  final String? currentVersion;
  final SourceHeadlessWebViewStage? stage;
  final int? seconds;

  const SourceParserError._(
    this.kind, {
    this.detail = '',
    this.line,
    this.limit,
    this.function,
    this.requiredRange,
    this.currentVersion,
    this.stage,
    this.seconds,
  });

  factory SourceParserError.invalidZipArchive(String detail) =>
      SourceParserError._(
        SourceParserErrorKind.invalidZipArchive,
        detail: detail,
      );

  factory SourceParserError.zipEntryLimitExceeded(String detail) =>
      SourceParserError._(
        SourceParserErrorKind.zipEntryLimitExceeded,
        detail: detail,
      );

  factory SourceParserError.unsafeArchivePath(String path) =>
      SourceParserError._(
        SourceParserErrorKind.unsafeArchivePath,
        detail: path,
      );

  const factory SourceParserError.missingManifest() = _MissingManifestError;

  factory SourceParserError.invalidYAML({
    required int line,
    required String message,
  }) => SourceParserError._(
    SourceParserErrorKind.invalidYAML,
    line: line,
    detail: message,
  );

  factory SourceParserError.invalidManifest(String detail) =>
      SourceParserError._(
        SourceParserErrorKind.invalidManifest,
        detail: detail,
      );

  factory SourceParserError.incompatibleParserVersion({
    required String requiredRange,
    required String currentVersion,
  }) => SourceParserError._(
    SourceParserErrorKind.incompatibleParserVersion,
    requiredRange: requiredRange,
    currentVersion: currentVersion,
  );

  factory SourceParserError.missingScriptFile(String path) =>
      SourceParserError._(
        SourceParserErrorKind.missingScriptFile,
        detail: path,
      );

  factory SourceParserError.signatureVerificationFailed(String detail) =>
      SourceParserError._(
        SourceParserErrorKind.signatureVerificationFailed,
        detail: detail,
      );

  factory SourceParserError.updateValidationFailed(String detail) =>
      SourceParserError._(
        SourceParserErrorKind.updateValidationFailed,
        detail: detail,
      );

  factory SourceParserError.storageFailure(String detail) =>
      SourceParserError._(SourceParserErrorKind.storageFailure, detail: detail);

  factory SourceParserError.invalidRequestConfiguration(String detail) =>
      SourceParserError._(
        SourceParserErrorKind.invalidRequestConfiguration,
        detail: detail,
      );

  factory SourceParserError.networkFailure(String detail) =>
      SourceParserError._(SourceParserErrorKind.networkFailure, detail: detail);

  factory SourceParserError.httpRequestLimitExceeded(int limit) =>
      SourceParserError._(
        SourceParserErrorKind.httpRequestLimitExceeded,
        limit: limit,
      );

  factory SourceParserError.scriptExecutionFailed({
    required String function,
    required String message,
  }) => SourceParserError._(
    SourceParserErrorKind.scriptExecutionFailed,
    function: function,
    detail: message,
  );

  factory SourceParserError.invalidScriptOutput({
    required String function,
    required String message,
  }) => SourceParserError._(
    SourceParserErrorKind.invalidScriptOutput,
    function: function,
    detail: message,
  );

  factory SourceParserError.featureNotConfigured(String feature) =>
      SourceParserError._(
        SourceParserErrorKind.featureNotConfigured,
        detail: feature,
      );

  const factory SourceParserError.cookieVerificationNotConfigured() =
      _CookieVerificationNotConfiguredError;

  factory SourceParserError.headlessWebViewExecutionFailed({
    required SourceHeadlessWebViewStage stage,
    required String message,
  }) => SourceParserError._(
    SourceParserErrorKind.headlessWebViewExecutionFailed,
    stage: stage,
    detail: message,
  );

  factory SourceParserError.headlessWebViewTimedOut({
    required SourceHeadlessWebViewStage stage,
    required int seconds,
  }) => SourceParserError._(
    SourceParserErrorKind.headlessWebViewTimedOut,
    stage: stage,
    seconds: seconds,
  );

  /// Localized Chinese description for UI display.
  String get errorDescription => switch (kind) {
    SourceParserErrorKind.invalidZipArchive => '无效的搜索源压缩包：$detail',
    SourceParserErrorKind.zipEntryLimitExceeded => '搜索源压缩包超出大小或数量限制：$detail',
    SourceParserErrorKind.unsafeArchivePath => '搜索源压缩包包含不安全的路径：$detail',
    SourceParserErrorKind.missingManifest =>
      '搜索源压缩包内缺少 manifest.yaml 或 manifest.yml 清单文件。',
    SourceParserErrorKind.invalidYAML =>
      '搜索源 YAML 清单解析失败（第 ${line ?? 0} 行）：$detail',
    SourceParserErrorKind.invalidManifest => '搜索源清单配置无效：$detail',
    SourceParserErrorKind.incompatibleParserVersion =>
      '当前解析器版本（$currentVersion）不满足搜索源要求的版本范围（$requiredRange）。',
    SourceParserErrorKind.missingScriptFile => '搜索源压缩包内缺少脚本文件：$detail',
    SourceParserErrorKind.signatureVerificationFailed => '搜索源签名校验失败：$detail',
    SourceParserErrorKind.updateValidationFailed => '搜索源更新校验失败：$detail',
    SourceParserErrorKind.storageFailure => '搜索源持久化存储读写失败：$detail',
    SourceParserErrorKind.invalidRequestConfiguration => '搜索源请求配置无效：$detail',
    SourceParserErrorKind.networkFailure => '搜索源网络请求失败：$detail',
    SourceParserErrorKind.httpRequestLimitExceeded =>
      '搜索源单次解析发起的 HTTP 请求次数超出上限（${limit ?? 0} 次）。',
    SourceParserErrorKind.scriptExecutionFailed =>
      '搜索源脚本函数 $function 执行出错：$detail',
    SourceParserErrorKind.invalidScriptOutput =>
      '搜索源脚本函数 $function 返回的数据格式无效：$detail',
    SourceParserErrorKind.featureNotConfigured => '搜索源未配置功能：$detail',
    SourceParserErrorKind.cookieVerificationNotConfigured =>
      '搜索源未配置 Cookie 验证信息。',
    SourceParserErrorKind.headlessWebViewExecutionFailed =>
      '搜索源无头浏览器（${stage?.displayName ?? ''}）执行失败：$detail',
    SourceParserErrorKind.headlessWebViewTimedOut =>
      '搜索源无头浏览器（${stage?.displayName ?? ''}）执行超时（${seconds ?? 0} 秒）。',
  };

  @override
  String toString() => errorDescription;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SourceParserError &&
        other.kind == kind &&
        other.detail == detail &&
        other.line == line &&
        other.limit == limit &&
        other.function == function &&
        other.requiredRange == requiredRange &&
        other.currentVersion == currentVersion &&
        other.stage == stage &&
        other.seconds == seconds;
  }

  @override
  int get hashCode => Object.hash(
    kind,
    detail,
    line,
    limit,
    function,
    requiredRange,
    currentVersion,
    stage,
    seconds,
  );
}

class _MissingManifestError extends SourceParserError {
  const _MissingManifestError()
    : super._(SourceParserErrorKind.missingManifest);
}

class _CookieVerificationNotConfiguredError extends SourceParserError {
  const _CookieVerificationNotConfiguredError()
    : super._(SourceParserErrorKind.cookieVerificationNotConfigured);
}
