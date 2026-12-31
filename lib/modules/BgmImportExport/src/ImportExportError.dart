// BgmImportExport
// Localized errors for file access, archive validation and export.

enum ImportExportErrorKind {
  fileReadFailed,
  unsupportedPayload,
  unreadableArchive,
  malformedManifest,
  unsupportedFormatVersion,
  exportFailed,
}

final class ImportExportError implements Exception {
  final ImportExportErrorKind kind;
  final String detail;
  final int? version;

  const ImportExportError._(this.kind, this.detail, [this.version]);

  const ImportExportError.fileReadFailed(String detail)
    : this._(ImportExportErrorKind.fileReadFailed, detail);

  const ImportExportError.unsupportedPayload(String name)
    : this._(ImportExportErrorKind.unsupportedPayload, name);

  const ImportExportError.unreadableArchive(String detail)
    : this._(ImportExportErrorKind.unreadableArchive, detail);

  const ImportExportError.malformedManifest(String detail)
    : this._(ImportExportErrorKind.malformedManifest, detail);

  const ImportExportError.unsupportedFormatVersion(int version)
    : this._(ImportExportErrorKind.unsupportedFormatVersion, '', version);

  const ImportExportError.exportFailed(String detail)
    : this._(ImportExportErrorKind.exportFailed, detail);

  String get errorDescription => switch (kind) {
    ImportExportErrorKind.fileReadFailed => '读取文件失败：$detail',
    ImportExportErrorKind.unsupportedPayload =>
      '无法识别文件“$detail”，请选择导入导出压缩包、收藏文件、搜索源压缩包、URL 重写规则文件或播放设置文件。',
    ImportExportErrorKind.unreadableArchive => '无法打开压缩包：$detail',
    ImportExportErrorKind.malformedManifest => '导入导出清单文件无效：$detail',
    ImportExportErrorKind.unsupportedFormatVersion => '不支持的导入导出格式版本：$version。',
    ImportExportErrorKind.exportFailed => '生成导出压缩包失败：$detail',
  };

  @override
  String toString() => errorDescription;

  @override
  bool operator ==(Object other) =>
      other is ImportExportError &&
      kind == other.kind &&
      detail == other.detail &&
      version == other.version;

  @override
  int get hashCode => Object.hash(kind, detail, version);
}
