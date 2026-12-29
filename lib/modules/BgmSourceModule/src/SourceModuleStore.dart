// BgmSourceModule
// File-backed store managing installed `.zip` search source modules.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';
import 'SourceModuleError.dart';
import 'SourceModuleModels.dart';

/// File-backed manager for installed search source `.zip` modules, priority
/// ordering, enable/disable state, and coordination with [SourceStorageRegistry].
///
/// Layout on disk under `<applicationSupportDirectory>/BgmDownloader/SourceModules`:
/// - `index.json`: ordered array of [InstalledSourceRecord]
/// - `Packages/<safe-packageName>.zip`: verified module `.zip` archive
/// - `Icons/<safe-packageName>.icon`: extracted local icon image bytes
class SourceModuleStore {
  final Directory? _configuredDirectory;
  Directory? _resolvedDirectory;
  final SourceStorageRegistry storageRegistry;
  final SourceSemanticVersion currentParserVersion;
  final DateTime Function() _now;
  Future<void> _queue = Future.value();

  SourceModuleStore({
    Directory? rootDirectory,
    SourceStorageRegistry? storageRegistry,
    this.currentParserVersion = BgmSourceParser.semanticVersion,
    DateTime Function()? now,
  }) : _configuredDirectory = rootDirectory,
       storageRegistry = storageRegistry ?? SourceStorageRegistry.shared,
       _now = now ?? DateTime.now;

  /// Resolves the store root directory:
  /// `<applicationSupportDirectory>/BgmDownloader/SourceModules`.
  Future<Directory> resolveRootDirectory() async {
    final configured = _configuredDirectory;
    if (configured != null) return configured;
    final cached = _resolvedDirectory;
    if (cached != null) return cached;

    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final resolved = Directory(
      '${base.path}${Platform.pathSeparator}BgmDownloader${Platform.pathSeparator}SourceModules',
    );
    _resolvedDirectory = resolved;
    return resolved;
  }

  File _indexFile(Directory root) =>
      File('${root.path}${Platform.pathSeparator}index.json');

  Directory _packagesDir(Directory root) =>
      Directory('${root.path}${Platform.pathSeparator}Packages');

  Directory _iconsDir(Directory root) =>
      Directory('${root.path}${Platform.pathSeparator}Icons');

  // MARK: - Querying Installed Sources

  /// Lists installed search sources sorted by user-configured priority
  /// (`sortOrder` ascending).
  Future<List<InstalledSourceRecord>> listSources({bool onlyEnabled = false}) =>
      _enqueue(() async {
        final root = await resolveRootDirectory();
        final records = await _loadNormalizedRecords(root);
        if (onlyEnabled) {
          return records.where((r) => r.isEnabled).toList(growable: false);
        }
        return records;
      });

  /// Looks up an installed source by [packageName].
  Future<InstalledSourceRecord?> sourceForPackageName(String packageName) =>
      _enqueue(() async {
        final root = await resolveRootDirectory();
        final records = await _loadNormalizedRecords(root);
        for (final record in records) {
          if (record.packageName == packageName) return record;
        }
        return null;
      });

  /// Reads cached local icon bytes extracted during installation, or `null`.
  Future<Uint8List?> localIconData(String packageName) => _enqueue(() async {
    final root = await resolveRootDirectory();
    final record = await _findRecord(root, packageName);
    final iconFileName = record?.localIconFileName;
    if (iconFileName == null) return null;
    final file = File(
      '${_iconsDir(root).path}${Platform.pathSeparator}$iconFileName',
    );
    if (!await file.exists()) return null;
    try {
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  });

  /// Returns the raw `.zip` bytes of the archive currently installed for [packageName].
  Future<Uint8List> installedArchiveData(
    String packageName,
  ) => _enqueue(() async {
    final root = await resolveRootDirectory();
    final record = await _findRecord(root, packageName);
    if (record == null) {
      throw SourceModuleError.sourceNotFound(packageName);
    }
    final zipFile = File(
      '${_packagesDir(root).path}${Platform.pathSeparator}${record.archiveFileName}',
    );
    try {
      return await zipFile.readAsBytes();
    } catch (error) {
      throw SourceModuleError.fileReadFailed(error.toString());
    }
  });

  /// Loads and unpacks the [SourcePackage] for an installed [packageName].
  Future<SourcePackage> loadPackage(
    String packageName, {
    bool validateCompatibility = true,
    bool verifyCryptographicSignature = true,
  }) => _enqueue(() async {
    final root = await resolveRootDirectory();
    final record = await _findRecord(root, packageName);
    if (record == null) {
      throw SourceModuleError.sourceNotFound(packageName);
    }
    final zipFile = File(
      '${_packagesDir(root).path}${Platform.pathSeparator}${record.archiveFileName}',
    );
    try {
      return await SourcePackage.loadFromZipFile(
        zipFile,
        currentParserVersion: currentParserVersion,
        validateCompatibility: validateCompatibility,
        verifyCryptographicSignature: verifyCryptographicSignature,
      );
    } on SourceParserError catch (error) {
      throw SourceModuleError.parserError(error);
    }
  });

  /// Instantiates a live [SourceParserSession] bound to the installed package
  /// and its shared [SourcePersistentStore].
  Future<SourceParserSession> makeSession(
    String packageName, {
    SourceHTTPTransport? httpTransport,
    SourceJSRuntimeConfiguration runtimeConfiguration =
        const SourceJSRuntimeConfiguration(),
  }) async {
    final package = await loadPackage(packageName);
    try {
      return await SourceParserSession.create(
        package: package,
        storageRegistry: storageRegistry,
        httpTransport: httpTransport,
        runtimeConfiguration: runtimeConfiguration,
      );
    } on SourceParserError catch (error) {
      throw SourceModuleError.parserError(error);
    }
  }

  /// Instantiates sessions for all currently enabled sources in priority order.
  Future<List<({InstalledSourceRecord record, SourceParserSession session})>>
  makeEnabledSessions({
    SourceHTTPTransport? httpTransport,
    SourceJSRuntimeConfiguration runtimeConfiguration =
        const SourceJSRuntimeConfiguration(),
  }) async {
    final enabledRecords = await listSources(onlyEnabled: true);
    final sessions =
        <({InstalledSourceRecord record, SourceParserSession session})>[];
    for (final record in enabledRecords) {
      final session = await makeSession(
        record.packageName,
        httpTransport: httpTransport,
        runtimeConfiguration: runtimeConfiguration,
      );
      sessions.add((record: record, session: session));
    }
    return sessions;
  }

  // MARK: - Installing & Updating

  /// Installs a new `.zip` source package, or verifies and upgrades an existing
  /// one with the same `packageName`.
  Future<SourceInstallOutcome> installOrUpdate(
    Uint8List zipData,
  ) => _enqueue(() async {
    final SourcePackage candidatePackage;
    try {
      candidatePackage = await SourcePackage.loadFromZipData(
        zipData,
        currentParserVersion: currentParserVersion,
        validateCompatibility: true,
        verifyCryptographicSignature: true,
      );
    } on SourceParserError catch (error) {
      BgmSourceModule.logger.e(
        'Failed to load candidate source ZIP (${zipData.length} bytes)',
        error: error,
      );
      throw SourceModuleError.parserError(error);
    }

    final root = await resolveRootDirectory();
    final manifest = candidatePackage.manifest;
    final records = await _loadNormalizedRecords(root);
    final timestamp = _now().toUtc();
    final safeBase = _safeFileBaseName(manifest.packageName);
    final archiveFileName = '$safeBase.zip';
    final iconFileName = candidatePackage.iconData != null
        ? '$safeBase.icon'
        : null;

    final existingIndex = records.indexWhere(
      (r) => r.packageName == manifest.packageName,
    );

    if (existingIndex >= 0) {
      final existing = records[existingIndex];
      if (manifest.versionCode <= existing.versionCode) {
        BgmSourceModule.logger.w(
          "Skipping update for '${manifest.packageName}': installed versionCode ${existing.versionCode} >= candidate ${manifest.versionCode}",
        );
        throw SourceModuleError.alreadyInstalledSameOrNewer(
          packageName: manifest.packageName,
          installedVersionName: existing.versionName,
          installedVersionCode: existing.versionCode,
          candidateVersionCode: manifest.versionCode,
        );
      }

      final existingZipFile = File(
        '${_packagesDir(root).path}${Platform.pathSeparator}${existing.archiveFileName}',
      );
      try {
        final installedPackage = await SourcePackage.loadFromZipFile(
          existingZipFile,
          currentParserVersion: currentParserVersion,
          validateCompatibility: false,
          verifyCryptographicSignature: false,
        );
        await SourceSignatureVerifier.verifyUpdate(
          installed: installedPackage,
          candidate: candidatePackage,
        );
      } on SourceParserError catch (error) {
        throw SourceModuleError.parserError(error);
      }

      await _writePackageArtifacts(
        root: root,
        zipData: zipData,
        archiveFileName: archiveFileName,
        iconData: candidatePackage.iconData,
        iconFileName: iconFileName,
        previousIconFileName: existing.localIconFileName,
      );

      final updated = _buildRecord(
        candidatePackage,
        archiveFileName: archiveFileName,
        localIconFileName: iconFileName,
        isEnabled: existing.isEnabled,
        sortOrder: existing.sortOrder,
        installedAt: existing.installedAt,
        updatedAt: timestamp,
      );
      records[existingIndex] = updated;
      await _saveRecords(root, records);
      BgmSourceModule.logger.i(
        "Updated source '${updated.packageName}' from v${existing.versionName} to v${updated.versionName}",
      );
      return SourceInstallOutcome.updated(
        previousVersionName: existing.versionName,
        previousVersionCode: existing.versionCode,
        record: updated,
      );
    }

    await _writePackageArtifacts(
      root: root,
      zipData: zipData,
      archiveFileName: archiveFileName,
      iconData: candidatePackage.iconData,
      iconFileName: iconFileName,
      previousIconFileName: null,
    );

    final newRecord = _buildRecord(
      candidatePackage,
      archiveFileName: archiveFileName,
      localIconFileName: iconFileName,
      isEnabled: true,
      sortOrder: records.length,
      installedAt: timestamp,
      updatedAt: timestamp,
    );
    records.add(newRecord);
    await _saveRecords(root, records);
    BgmSourceModule.logger.i(
      "Installed source '${newRecord.packageName}' v${newRecord.versionName} (versionCode=${newRecord.versionCode})",
    );
    return SourceInstallOutcome.installed(newRecord);
  });

  /// Reads a local `.zip` [File] and installs or updates it.
  Future<SourceInstallOutcome> installOrUpdateFromFile(File file) async {
    final Uint8List data;
    try {
      data = await file.readAsBytes();
    } catch (error) {
      throw SourceModuleError.fileReadFailed(error.toString());
    }
    return installOrUpdate(data);
  }

  // MARK: - Enable, Reorder, Storage & Uninstall

  /// Enables or disables a search source module.
  Future<InstalledSourceRecord> setEnabled({
    required bool isEnabled,
    required String packageName,
  }) => _enqueue(() async {
    final root = await resolveRootDirectory();
    final records = await _loadNormalizedRecords(root);
    final index = records.indexWhere((r) => r.packageName == packageName);
    if (index < 0) throw SourceModuleError.sourceNotFound(packageName);
    records[index].isEnabled = isEnabled;
    await _saveRecords(root, records);
    BgmSourceModule.logger.i("Set source '$packageName' enabled=$isEnabled");
    return records[index];
  });

  /// Moves an installed source from [sourceIndex] to [destinationIndex] and
  /// persists the new priority order.
  Future<List<InstalledSourceRecord>> moveSource({
    required int from,
    required int to,
  }) => _enqueue(() async {
    final root = await resolveRootDirectory();
    final records = await _loadNormalizedRecords(root);
    if (from < 0 ||
        from >= records.length ||
        to < 0 ||
        to >= records.length ||
        from == to) {
      return records;
    }
    final moved = records.removeAt(from);
    records.insert(to, moved);
    for (var i = 0; i < records.length; i++) {
      records[i].sortOrder = i;
    }
    await _saveRecords(root, records);
    BgmSourceModule.logger.v(
      "Reordered source '${moved.packageName}' from index $from to $to",
    );
    return records;
  });

  /// Returns the number of persistent key-value items, non-expired cookies,
  /// and whether headless WebView authorization is recorded for [packageName].
  Future<SourceStorageUsageSummary> storageUsage(String packageName) async {
    if (await sourceForPackageName(packageName) == null) {
      throw SourceModuleError.sourceNotFound(packageName);
    }
    try {
      final store = await storageRegistry.storeForPackageName(packageName);
      return SourceStorageUsageSummary(
        keyCount: store.keys().length,
        cookieCount: store.cookies().length,
        hasHeadlessWebViewAuthorization:
            store.headlessWebViewAuthorization() !=
            SourceHeadlessWebViewAuthorization.notDetermined,
      );
    } on SourceParserError catch (error) {
      throw SourceModuleError.parserError(error);
    }
  }

  /// Clears all saved key-value entries, cookies, and headless WebView
  /// authorization for [packageName] while keeping the module installed.
  Future<void> clearPersistentData(String packageName) async {
    if (await sourceForPackageName(packageName) == null) {
      throw SourceModuleError.sourceNotFound(packageName);
    }
    try {
      final store = await storageRegistry.storeForPackageName(packageName);
      await store.clearValues();
      await store.clearCookies();
      await store.resetHeadlessWebViewAuthorization();
      BgmSourceModule.logger.i(
        "Cleared persistent storage, cookies, and headless WebView authorization for source '$packageName'",
      );
    } on SourceParserError catch (error) {
      throw SourceModuleError.parserError(error);
    }
  }

  /// Uninstalls a search source module, deleting its `.zip` archive, cached
  /// icon, and persistent storage/cookies.
  Future<bool> uninstall(String packageName) => _enqueue(() async {
    final root = await resolveRootDirectory();
    final records = await _loadNormalizedRecords(root);
    final index = records.indexWhere((r) => r.packageName == packageName);
    if (index < 0) return false;
    final removed = records.removeAt(index);
    for (var i = 0; i < records.length; i++) {
      records[i].sortOrder = i;
    }
    await _saveRecords(root, records);

    final archiveFile = File(
      '${_packagesDir(root).path}${Platform.pathSeparator}${removed.archiveFileName}',
    );
    if (await archiveFile.exists()) {
      try {
        await archiveFile.delete();
      } catch (_) {}
    }

    final iconName = removed.localIconFileName;
    if (iconName != null) {
      final iconFile = File(
        '${_iconsDir(root).path}${Platform.pathSeparator}$iconName',
      );
      if (await iconFile.exists()) {
        try {
          await iconFile.delete();
        } catch (_) {}
      }
    }

    try {
      await storageRegistry.removeStorage(packageName);
    } catch (_) {}
    BgmSourceModule.logger.i("Uninstalled source '$packageName'");
    return true;
  });

  // MARK: - Private Disk Helpers

  Future<InstalledSourceRecord?> _findRecord(
    Directory root,
    String packageName,
  ) async {
    final records = await _loadNormalizedRecords(root);
    for (final record in records) {
      if (record.packageName == packageName) return record;
    }
    return null;
  }

  Future<List<InstalledSourceRecord>> _loadNormalizedRecords(
    Directory root,
  ) async {
    final file = _indexFile(root);
    if (!await file.exists()) return [];
    final String content;
    try {
      content = await file.readAsString();
    } catch (error) {
      throw SourceModuleError.persistenceFailed(error.toString());
    }

    final List<InstalledSourceRecord> decoded;
    try {
      final raw = jsonDecode(content);
      if (raw is! List) {
        throw const FormatException('Index root must be a JSON array.');
      }
      decoded = raw
          .cast<Map<String, Object?>>()
          .map(InstalledSourceRecord.fromJson)
          .toList();
    } catch (error) {
      BgmSourceModule.logger.e(
        'Source module index file is corrupted at ${file.path}',
        error: error,
      );
      throw SourceModuleError.persistenceFailed('索引文件已损坏：$error');
    }

    decoded.sort((a, b) {
      if (a.sortOrder != b.sortOrder) return a.sortOrder.compareTo(b.sortOrder);
      return a.installedAt.compareTo(b.installedAt);
    });
    for (var i = 0; i < decoded.length; i++) {
      decoded[i].sortOrder = i;
    }
    return decoded;
  }

  Future<void> _saveRecords(
    Directory root,
    List<InstalledSourceRecord> records,
  ) async {
    final String encoded;
    try {
      encoded = const JsonEncoder.withIndent('  ')
          .convert(records.map((r) => r.toJson()).toList(growable: false));
    } catch (error) {
      throw SourceModuleError.persistenceFailed(error.toString());
    }

    try {
      await root.create(recursive: true);
      final target = _indexFile(root);
      final temp = File('${target.path}.tmp');
      await temp.writeAsString(encoded, flush: true);
      await temp.rename(target.path);
    } catch (error) {
      throw SourceModuleError.persistenceFailed(error.toString());
    }
  }

  Future<void> _writePackageArtifacts({
    required Directory root,
    required Uint8List zipData,
    required String archiveFileName,
    required Uint8List? iconData,
    required String? iconFileName,
    required String? previousIconFileName,
  }) async {
    try {
      final packagesDir = _packagesDir(root);
      await packagesDir.create(recursive: true);
      final zipDest = File(
        '${packagesDir.path}${Platform.pathSeparator}$archiveFileName',
      );
      final zipTemp = File('${zipDest.path}.tmp');
      await zipTemp.writeAsBytes(zipData, flush: true);
      await zipTemp.rename(zipDest.path);

      if (iconData != null && iconFileName != null) {
        final iconsDir = _iconsDir(root);
        await iconsDir.create(recursive: true);
        final iconDest = File(
          '${iconsDir.path}${Platform.pathSeparator}$iconFileName',
        );
        final iconTemp = File('${iconDest.path}.tmp');
        await iconTemp.writeAsBytes(iconData, flush: true);
        await iconTemp.rename(iconDest.path);
      } else if (previousIconFileName != null) {
        final oldIcon = File(
          '${_iconsDir(root).path}${Platform.pathSeparator}$previousIconFileName',
        );
        if (await oldIcon.exists()) {
          try {
            await oldIcon.delete();
          } catch (_) {}
        }
      }
    } catch (error) {
      throw SourceModuleError.persistenceFailed(error.toString());
    }
  }

  static InstalledSourceRecord _buildRecord(
    SourcePackage package, {
    required String archiveFileName,
    required String? localIconFileName,
    required bool isEnabled,
    required int sortOrder,
    required DateTime installedAt,
    required DateTime updatedAt,
  }) {
    final manifest = package.manifest;
    final (sigMode, sigSummary) = _summarizeSignature(manifest.signature);

    return InstalledSourceRecord(
      packageName: manifest.packageName,
      name: manifest.name,
      versionName: manifest.versionName,
      versionCode: manifest.versionCode,
      compatibleParserVersion: manifest.compatibleParserVersion,
      description: manifest.description,
      developer: manifest.developer,
      signatureMode: sigMode,
      signatureSummary: sigSummary,
      updateURL: manifest.updateURL,
      developerURL: manifest.developerURL,
      homepageURL: manifest.homepageURL,
      remoteIconURL: package.remoteIconURL,
      capabilities: SourceCapabilitySummary.fromManifest(manifest),
      archiveFileName: archiveFileName,
      localIconFileName: localIconFileName,
      isEnabled: isEnabled,
      sortOrder: sortOrder,
      installedAt: installedAt,
      updatedAt: updatedAt,
    );
  }

  static (SourceSignatureMode, String?) _summarizeSignature(
    SourceSignatureInfo? info,
  ) {
    if (info == null) return (SourceSignatureMode.unsigned, null);
    switch (info) {
      case SourceTokenSignature(:final value):
        final trimmed = value.trim();
        final summary = trimmed.length > 28
            ? '${trimmed.substring(0, 12)}…${trimmed.substring(trimmed.length - 8)}'
            : trimmed;
        return (SourceSignatureMode.token, summary);
      case SourceEd25519Signature(:final publicKey):
        final cleaned = publicKey.trim();
        final summary = cleaned.length > 28
            ? '${cleaned.substring(0, 12)}…${cleaned.substring(cleaned.length - 8)}'
            : cleaned;
        return (SourceSignatureMode.ed25519, summary);
    }
  }

  static String _safeFileBaseName(String packageName) {
    final buffer = StringBuffer();
    for (final rune in packageName.runes) {
      final isSafe =
          (rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A) ||
          (rune >= 0x30 && rune <= 0x39) ||
          rune == 0x2E ||
          rune == 0x5F ||
          rune == 0x2D;
      buffer.write(isSafe ? String.fromCharCode(rune) : '_');
    }
    return buffer.toString();
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}
