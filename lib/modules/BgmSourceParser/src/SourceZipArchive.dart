// BgmSourceParser
// Safe in-memory ZIP archive reader backed by `package:archive`.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'SourceParserError.dart';

/// Safety limits applied while unpacking a search source `.zip` archive.
class SourceZipExtractionLimits {
  final int maxEntryCount;
  final int maxSingleEntryUncompressedBytes;
  final int maxTotalUncompressedBytes;

  static const SourceZipExtractionLimits standard = SourceZipExtractionLimits();

  const SourceZipExtractionLimits({
    this.maxEntryCount = 512,
    this.maxSingleEntryUncompressedBytes = 16 * 1024 * 1024,
    this.maxTotalUncompressedBytes = 64 * 1024 * 1024,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceZipExtractionLimits &&
      other.maxEntryCount == maxEntryCount &&
      other.maxSingleEntryUncompressedBytes ==
          maxSingleEntryUncompressedBytes &&
      other.maxTotalUncompressedBytes == maxTotalUncompressedBytes;

  @override
  int get hashCode => Object.hash(
    maxEntryCount,
    maxSingleEntryUncompressedBytes,
    maxTotalUncompressedBytes,
  );
}

/// In-memory ZIP archive reader backed by `package:archive` with CRC-32 verification,
/// entry count/size limits, path-traversal protection, and manifest-root discovery.
class SourceZipArchive {
  /// All extracted file entries keyed by normalized archive-relative path
  /// (e.g. `"manifest.yaml"` or `"demo/manifest.yaml"`).
  final Map<String, Uint8List> rawEntries;

  /// Directory prefix (ending in `"/"`, or `""` when at root) where
  /// `manifest.yaml` / `manifest.yml` lives.
  final String moduleRootPrefix;

  /// Relative path (from [moduleRootPrefix]) of the manifest file.
  final String manifestFileName;

  SourceZipArchive._({
    required this.rawEntries,
    required this.moduleRootPrefix,
    required this.manifestFileName,
  });

  /// Unpacks a search source `.zip` archive from raw bytes.
  factory SourceZipArchive.fromBytes(
    Uint8List data, {
    SourceZipExtractionLimits limits = SourceZipExtractionLimits.standard,
  }) {
    final entries = _extractEntries(data, limits);
    final (prefix, manifestName) = _locateManifestRoot(entries);
    return SourceZipArchive._(
      rawEntries: Map.unmodifiable(entries),
      moduleRootPrefix: prefix,
      manifestFileName: manifestName,
    );
  }

  /// Unpacks a search source `.zip` archive from a local [File].
  static Future<SourceZipArchive> fromFile(
    File file, {
    SourceZipExtractionLimits limits = SourceZipExtractionLimits.standard,
  }) async {
    final Uint8List data;
    try {
      data = await file.readAsBytes();
    } catch (error) {
      throw SourceParserError.invalidZipArchive(error.toString());
    }
    return SourceZipArchive.fromBytes(data, limits: limits);
  }

  /// Raw bytes of `manifest.yaml` or `manifest.yml`.
  Uint8List get manifestData =>
      rawEntries[moduleRootPrefix + manifestFileName] ?? Uint8List(0);

  /// All files inside the resolved module root, keyed by normalized path
  /// relative to [moduleRootPrefix].
  Map<String, Uint8List> moduleFiles() {
    if (moduleRootPrefix.isEmpty) {
      return rawEntries;
    }
    final scoped = <String, Uint8List>{};
    for (final entry in rawEntries.entries) {
      if (entry.key.startsWith(moduleRootPrefix)) {
        final relative = entry.key.substring(moduleRootPrefix.length);
        if (relative.isNotEmpty) {
          scoped[relative] = entry.value;
        }
      }
    }
    return scoped;
  }

  /// Looks up a file relative to the module root (e.g. `"icon.png"`, `"./utils/helper.js"`).
  Uint8List? dataForRelativePath(String path, {String baseDirectory = ''}) {
    final resolved = resolveRelativePath(path, baseDirectory: baseDirectory);
    return rawEntries[moduleRootPrefix + resolved];
  }

  /// Reads a UTF-8 text file relative to the module root.
  String? utf8StringForRelativePath(String path, {String baseDirectory = ''}) {
    final bytes = dataForRelativePath(path, baseDirectory: baseDirectory);
    if (bytes == null) return null;
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw SourceParserError.invalidZipArchive(
        "File '$path' is not valid UTF-8.",
      );
    }
  }

  /// Resolves a relative path (handling `./` and `../` within the module root,
  /// rejecting escapes above root).
  static String resolveRelativePath(
    String rawPath, {
    String baseDirectory = '',
  }) {
    final unified = rawPath.replaceAll('\\', '/').trim();
    if (unified.isEmpty || unified.startsWith('/')) {
      throw SourceParserError.unsafeArchivePath(rawPath);
    }

    final stack = <String>[];
    if (baseDirectory.isNotEmpty) {
      for (final comp in baseDirectory.split('/')) {
        if (comp.isNotEmpty && comp != '.') {
          stack.add(comp);
        }
      }
    }

    for (final part in unified.split('/')) {
      if (part.isEmpty || part == '.') {
        continue;
      }
      if (part == '..') {
        if (stack.isEmpty) {
          throw SourceParserError.unsafeArchivePath(rawPath);
        }
        stack.removeLast();
      } else {
        stack.add(part);
      }
    }

    if (stack.isEmpty) {
      throw SourceParserError.unsafeArchivePath(rawPath);
    }
    return stack.join('/');
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SourceZipArchive ||
        other.moduleRootPrefix != moduleRootPrefix ||
        other.manifestFileName != manifestFileName ||
        other.rawEntries.length != rawEntries.length) {
      return false;
    }
    for (final entry in rawEntries.entries) {
      final otherBytes = other.rawEntries[entry.key];
      if (otherBytes == null || !listEquals(otherBytes, entry.value)) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(moduleRootPrefix, manifestFileName, rawEntries.length);

  // MARK: - Manifest root discovery

  static (String, String) _locateManifestRoot(Map<String, Uint8List> entries) {
    for (final candidate in const ['manifest.yaml', 'manifest.yml']) {
      if (entries.containsKey(candidate)) {
        return ('', candidate);
      }
    }

    // Check if files are wrapped inside a single top-level directory (`<folder>/manifest.yaml`).
    final topLevelPrefixes = <String>{};
    for (final key in entries.keys) {
      final slash = key.indexOf('/');
      if (slash >= 0) {
        topLevelPrefixes.add(key.substring(0, slash + 1));
      } else {
        // Root-level file exists without a root manifest.
        throw const SourceParserError.missingManifest();
      }
    }

    if (topLevelPrefixes.length == 1) {
      final prefix = topLevelPrefixes.first;
      for (final candidate in const ['manifest.yaml', 'manifest.yml']) {
        if (entries.containsKey(prefix + candidate)) {
          return (prefix, candidate);
        }
      }
    }

    throw const SourceParserError.missingManifest();
  }

  // MARK: - ZIP extraction

  static Map<String, Uint8List> _extractEntries(
    Uint8List archiveBytes,
    SourceZipExtractionLimits limits,
  ) {
    if (archiveBytes.length < 22) {
      throw SourceParserError.invalidZipArchive(
        'Archive is smaller than minimum ZIP header size.',
      );
    }

    final Archive decoded;
    try {
      decoded = ZipDecoder().decodeBytes(archiveBytes, verify: true);
    } catch (error) {
      throw SourceParserError.invalidZipArchive(error.toString());
    }

    if (decoded.files.length > limits.maxEntryCount) {
      throw SourceParserError.zipEntryLimitExceeded(
        'Entry count ${decoded.files.length} exceeds limit ${limits.maxEntryCount}.',
      );
    }

    final entries = <String, Uint8List>{};
    var runningTotal = 0;

    for (final file in decoded.files) {
      final rawName = file.name;
      if (!file.isFile || rawName.endsWith('/')) {
        continue;
      }
      if (_isIgnoredSystemMetadataPath(rawName)) {
        continue;
      }

      final safePath = _sanitizeArchiveEntryPath(rawName);
      final rawSize = file.size;
      if (rawSize < 0 || rawSize > limits.maxSingleEntryUncompressedBytes) {
        throw SourceParserError.zipEntryLimitExceeded(
          "Entry '$safePath' size $rawSize exceeds limit ${limits.maxSingleEntryUncompressedBytes}.",
        );
      }

      final Uint8List content;
      try {
        content = Uint8List.fromList(file.content);
      } catch (error) {
        throw SourceParserError.invalidZipArchive(
          "Failed to extract '$safePath': $error",
        );
      }

      if (content.length > limits.maxSingleEntryUncompressedBytes) {
        throw SourceParserError.zipEntryLimitExceeded(
          "Entry '$safePath' size ${content.length} exceeds limit ${limits.maxSingleEntryUncompressedBytes}.",
        );
      }
      runningTotal += content.length;
      if (runningTotal > limits.maxTotalUncompressedBytes) {
        throw SourceParserError.zipEntryLimitExceeded(
          'Total uncompressed size exceeds limit ${limits.maxTotalUncompressedBytes}.',
        );
      }

      entries[safePath] = content;
    }

    return entries;
  }

  static bool _isIgnoredSystemMetadataPath(String rawName) {
    if (rawName.startsWith('__MACOSX/')) {
      return true;
    }
    final parts = rawName.split('/');
    final last = parts.isNotEmpty ? parts.last : rawName;
    return last == '.DS_Store';
  }

  static String _sanitizeArchiveEntryPath(String rawName) {
    if (rawName.contains('\\') ||
        rawName.startsWith('/') ||
        rawName.contains('\x00')) {
      throw SourceParserError.unsafeArchivePath(rawName);
    }
    final parts = rawName.split('/');
    final cleaned = <String>[];
    for (final part in parts) {
      if (part.isEmpty || part == '.' || part == '..') {
        throw SourceParserError.unsafeArchivePath(rawName);
      }
      cleaned.add(part);
    }
    if (cleaned.isEmpty) {
      throw SourceParserError.unsafeArchivePath(rawName);
    }
    return cleaned.join('/');
  }
}
