// BgmDownload
// Localized errors for video download, HLS parsing, decryption, and remuxing.

/// Error categories raised during download, parsing, decryption, or remuxing.
enum DownloadErrorKind {
  resolverNotConfigured,
  invalidStreamURL,
  httpStatus,
  invalidHTMLResponse,
  networkFailure,
  emptyResponse,
  incompleteDownload,
  invalidPlaylist,
  liveStreamUnsupported,
  unsupportedDRM,
  keyFetchFailed,
  decryptionFailed,
  muxingFailed,
  fileOperationFailed,
}

/// Sentinel exception thrown when a download or media operation is cancelled.
class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => '下载已取消';
}

/// Structured error with localized Chinese descriptions for UI display.
class DownloadError implements Exception {
  final DownloadErrorKind kind;
  final String message;

  const DownloadError._(this.kind, this.message);

  const DownloadError.resolverNotConfigured()
    : this._(DownloadErrorKind.resolverNotConfigured, '未配置视频链接解析器');

  const DownloadError.invalidStreamURL(String raw)
    : this._(DownloadErrorKind.invalidStreamURL, '不支持的视频链接：$raw');

  const DownloadError.httpStatus(int code)
    : this._(DownloadErrorKind.httpStatus, '服务器返回错误状态码（HTTP $code）');

  const DownloadError.invalidHTMLResponse()
    : this._(DownloadErrorKind.invalidHTMLResponse, '服务器返回了网页内容而非视频文件');

  const DownloadError.networkFailure(String detail)
    : this._(DownloadErrorKind.networkFailure, '网络请求失败：$detail');

  const DownloadError.emptyResponse()
    : this._(DownloadErrorKind.emptyResponse, '下载内容为空');

  const DownloadError.incompleteDownload({
    required int received,
    required int expected,
  }) : this._(
         DownloadErrorKind.incompleteDownload,
         '下载不完整（已接收 $received / $expected 字节）',
       );

  const DownloadError.invalidPlaylist(String detail)
    : this._(DownloadErrorKind.invalidPlaylist, '播放列表格式无效：$detail');

  const DownloadError.liveStreamUnsupported()
    : this._(DownloadErrorKind.liveStreamUnsupported, '暂不支持下载直播流');

  const DownloadError.unsupportedDRM(String method)
    : this._(DownloadErrorKind.unsupportedDRM, '暂不支持加密方式 $method');

  const DownloadError.keyFetchFailed(String detail)
    : this._(DownloadErrorKind.keyFetchFailed, '解密密钥获取失败：$detail');

  const DownloadError.decryptionFailed(String detail)
    : this._(DownloadErrorKind.decryptionFailed, '分片解密失败：$detail');

  const DownloadError.muxingFailed(String detail)
    : this._(DownloadErrorKind.muxingFailed, '视频封装失败：$detail');

  const DownloadError.fileOperationFailed(String detail)
    : this._(DownloadErrorKind.fileOperationFailed, '文件操作失败：$detail');

  @override
  String toString() => message;

  @override
  bool operator ==(Object other) =>
      other is DownloadError && other.kind == kind && other.message == message;

  @override
  int get hashCode => Object.hash(kind, message);
}
