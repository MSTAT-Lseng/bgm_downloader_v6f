// BgmImportExport
// ZIP transport for the versioned archive and its standalone payloads.

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'ImportExportError.dart';
import 'ImportExportModels.dart';

typedef ImportExportZipEntry = ({String path, Uint8List data});

sealed class ImportPayload {
  const ImportPayload();
}

final class StandalonePayload extends ImportPayload {
  final Uint8List data;
  final bool isZip;

  const StandalonePayload(this.data, {required this.isZip});
}

final class FullArchivePayload extends ImportPayload {
  final Map<String, Uint8List> files;

  const FullArchivePayload(this.files);

  Uint8List? file(String path) => files[ImportExportZip.normalizePath(path)];
}

abstract final class ImportExportZip {
  static const maxEntryCount = 2048;
  static const maxSingleEntryUncompressedBytes = 64 * 1024 * 1024;
  static const maxTotalUncompressedBytes = 256 * 1024 * 1024;

  /// Write one source package at a time and publish only a complete backup.
  static Future<File> writeArchive({
    required File destination,
    required DateTime modificationDate,
    required Stream<ImportExportZipEntry> entries,
  }) async {
    await destination.parent.create(recursive: true);
    final temp = File('${destination.path}.tmp');
    try {
      final output = OutputFileStream(temp.path);
      try {
        final encoder = ZipEncoder()
          ..startEncode(output, modified: modificationDate);
        final limits = _ZipBudget();
        await for (final entry in entries) {
          final path = normalizePath(entry.path);
          limits.countEntry();
          limits.addFile(path, entry.data.length);
          final file = ArchiveFile.bytes(path, entry.data);
          // Already compressed source packages are preserved byte for byte.
          if (path.startsWith('${ImportExportFormat.sourcesDirectoryName}/')) {
            file.compression = CompressionType.none;
          }
          encoder.add(file);
        }
        encoder.endEncode();
      } finally {
        output.closeSync();
      }
      return await temp.rename(destination.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  /// Keep archive I/O and decompression off the calling isolate.
  static Future<ImportPayload> readPayload(File file) => Isolate.run(() {
    try {
      final input = InputFileStream(file.path);
      try {
        final isZip =
            input.length >= 4 && input.readUint32() == ZipFile.zipSignature;
        input.reset();
        if (isZip) {
          final archive = _readArchive(input);
          if (archive != null) return archive;
        }
        if (input.length > maxSingleEntryUncompressedBytes) {
          throw const ImportExportError.fileReadFailed(
            '单独导入的文件大小超出 64 MiB 上限。',
          );
        }
        return StandalonePayload(input.toUint8List(), isZip: isZip);
      } finally {
        input.closeSync();
      }
    } on FileSystemException catch (error) {
      throw ImportExportError.fileReadFailed(error.message);
    } on ImportExportError {
      rethrow;
    } catch (error) {
      throw ImportExportError.unreadableArchive(error.toString());
    }
  });

  /// Inspect the central directory before inflating anything. A standalone
  /// source is decoded by SourceModuleStore under its own stricter limits.
  static FullArchivePayload? _readArchive(InputStream input) {
    final directory = ZipDirectory();
    final limits = _ZipBudget();
    final headers = <String, ZipFileHeader>{};
    for (final header in directory.headers(input, verify: true)) {
      limits.countEntry();
      final mode = (header.externalFileAttributes >> 16) & 0xf000;
      if (header.filename.endsWith('/') ||
          header.filename.endsWith('\\') ||
          mode == 0x4000 ||
          mode == 0xa000) {
        continue;
      }
      final path = normalizePath(header.filename);
      if (path.startsWith('__MACOSX/') || path.split('/').last == '.DS_Store') {
        continue;
      }
      limits.addFile(path, header.uncompressedSize);
      if (headers.containsKey(path)) {
        throw ImportExportError.unreadableArchive('压缩包内存在重复路径“$path”。');
      }
      headers[path] = header;
    }
    if (directory.filePosition < 0) {
      throw const ImportExportError.unreadableArchive('未找到有效的 ZIP 目录。');
    }
    final root = _manifestRoot(headers.keys);
    if (root == null) return null;

    final files = <String, Uint8List>{};
    for (final entry in headers.entries) {
      final file = entry.value.file!
        ..verify = true
        ..throwOnError = true;
      // Check the local header too, then let archive enforce this size and
      // verify the CRC against both headers while decoding.
      if (file.uncompressedSize != entry.value.uncompressedSize) {
        throw ImportExportError.unreadableArchive('条目“${entry.key}”大小不一致。');
      }
      try {
        files[entry.key.substring(root.length)] = file
            .getStream()
            .toUint8List();
      } on ArchiveChecksumException {
        throw ImportExportError.unreadableArchive(
          '条目“${entry.key}”的 CRC 校验和不一致。',
        );
      }
    }
    return FullArchivePayload(files);
  }

  static String? _manifestRoot(Iterable<String> paths) {
    const name = ImportExportFormat.manifestFileName;
    if (paths.contains(name)) return '';
    if (paths.isEmpty) return null;
    final first = paths.first;
    final slash = first.indexOf('/');
    if (slash < 0) return null;
    final prefix = first.substring(0, slash + 1);
    return paths.every((path) => path.startsWith(prefix)) &&
            paths.contains('$prefix$name')
        ? prefix
        : null;
  }

  static String normalizePath(String raw) {
    final path = raw.replaceAll('\\', '/');
    final parts = path
        .split('/')
        .where((part) => part.isNotEmpty && part != '.')
        .toList();
    if (path.startsWith('/') ||
        path.contains('\x00') ||
        parts.isEmpty ||
        parts.contains('..') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(parts.first)) {
      throw ImportExportError.unreadableArchive('压缩包包含不安全的路径：$raw');
    }
    return parts.join('/');
  }
}

/// Enforce the same bounds on export so the result can be imported again.
final class _ZipBudget {
  int _count = 0;
  int _bytes = 0;

  void countEntry() {
    if (++_count > ImportExportZip.maxEntryCount) {
      throw const ImportExportError.unreadableArchive('压缩包内文件数量超出上限 2048。');
    }
  }

  void addFile(String path, int size) {
    if (size < 0 || size > ImportExportZip.maxSingleEntryUncompressedBytes) {
      throw ImportExportError.unreadableArchive('条目“$path”大小超出 64 MiB 上限。');
    }
    _bytes += size;
    if (_bytes > ImportExportZip.maxTotalUncompressedBytes) {
      throw const ImportExportError.unreadableArchive(
        '压缩包解压后总大小超出 256 MiB 上限。',
      );
    }
  }
}
