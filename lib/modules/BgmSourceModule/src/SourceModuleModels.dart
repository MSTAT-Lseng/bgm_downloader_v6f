// BgmSourceModule
// Installed source record, capability summary, update manifest, and outcome models.

import '../../BgmSourceParser/BgmSourceParser.dart';
import 'SourceModuleError.dart';

/// Cached summary of a source module's three-stage capabilities for fast list/detail rendering.
class SourceCapabilitySummary {
  final bool supportsNativeSearch;
  final bool requiresCookieVerification;
  final bool hasEpisodesFeature;
  final bool supportsNativeEpisodes;
  final bool hasVideoFeature;
  final bool supportsNativeVideo;

  const SourceCapabilitySummary({
    required this.supportsNativeSearch,
    required this.requiresCookieVerification,
    required this.hasEpisodesFeature,
    required this.supportsNativeEpisodes,
    required this.hasVideoFeature,
    required this.supportsNativeVideo,
  });

  factory SourceCapabilitySummary.fromManifest(SourceManifest manifest) {
    final search = manifest.features.search;
    final episodes = manifest.features.episodes;
    final video = manifest.features.video;
    return SourceCapabilitySummary(
      supportsNativeSearch: search.supportsNativeSearch,
      requiresCookieVerification: search.requiresCookieVerification,
      hasEpisodesFeature: episodes != null,
      supportsNativeEpisodes: episodes?.supportsNativeEpisodes ?? false,
      hasVideoFeature: video != null,
      supportsNativeVideo: video?.supportsNativeVideo ?? false,
    );
  }

  /// Short Chinese capability tags displayed on source list cells.
  List<String> get badgeTitles {
    final tags = <String>[supportsNativeSearch ? '原生搜索' : '网页搜索'];
    if (requiresCookieVerification) tags.add('Cookie 验证');
    if (supportsNativeSearch) {
      tags.add(supportsNativeEpisodes ? '原生选集' : '网页选集');
    }
    if (supportsNativeEpisodes) {
      tags.add(supportsNativeVideo ? '原生播放' : '网页观看');
    }
    return tags;
  }

  Map<String, Object?> toJson() => {
    'hasEpisodesFeature': hasEpisodesFeature,
    'hasVideoFeature': hasVideoFeature,
    'requiresCookieVerification': requiresCookieVerification,
    'supportsNativeEpisodes': supportsNativeEpisodes,
    'supportsNativeSearch': supportsNativeSearch,
    'supportsNativeVideo': supportsNativeVideo,
  };

  factory SourceCapabilitySummary.fromJson(Map<String, Object?> json) =>
      SourceCapabilitySummary(
        supportsNativeSearch: json['supportsNativeSearch'] as bool? ?? false,
        requiresCookieVerification:
            json['requiresCookieVerification'] as bool? ?? false,
        hasEpisodesFeature: json['hasEpisodesFeature'] as bool? ?? false,
        supportsNativeEpisodes:
            json['supportsNativeEpisodes'] as bool? ?? false,
        hasVideoFeature: json['hasVideoFeature'] as bool? ?? false,
        supportsNativeVideo: json['supportsNativeVideo'] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      other is SourceCapabilitySummary &&
      other.supportsNativeSearch == supportsNativeSearch &&
      other.requiresCookieVerification == requiresCookieVerification &&
      other.hasEpisodesFeature == hasEpisodesFeature &&
      other.supportsNativeEpisodes == supportsNativeEpisodes &&
      other.hasVideoFeature == hasVideoFeature &&
      other.supportsNativeVideo == supportsNativeVideo;

  @override
  int get hashCode => Object.hash(
    supportsNativeSearch,
    requiresCookieVerification,
    hasEpisodesFeature,
    supportsNativeEpisodes,
    hasVideoFeature,
    supportsNativeVideo,
  );
}

/// Summary of how an installed source module is signed.
enum SourceSignatureMode {
  unsigned('unsigned', '未签名'),
  token('token', '发布者令牌'),
  ed25519('ed25519', 'Ed25519 数字签名');

  final String rawValue;
  final String displayName;
  const SourceSignatureMode(this.rawValue, this.displayName);

  static SourceSignatureMode fromRaw(String? raw) => switch (raw) {
    'token' => SourceSignatureMode.token,
    'ed25519' => SourceSignatureMode.ed25519,
    _ => SourceSignatureMode.unsigned,
  };
}

/// Persisted index record representing one installed search source module.
class InstalledSourceRecord {
  String get id => packageName;

  // Basic Properties
  final String packageName;
  final String name;
  final String versionName;
  final int versionCode;
  final String compatibleParserVersion;
  final String description;
  final String developer;
  final SourceSignatureMode signatureMode;
  final String? signatureSummary;
  final Uri? updateURL;
  final Uri? developerURL;
  final Uri? homepageURL;
  final Uri? remoteIconURL;

  // Capabilities & Local Files
  final SourceCapabilitySummary capabilities;
  final String archiveFileName;
  final String? localIconFileName;

  // User Management State
  bool isEnabled;
  int sortOrder;
  final DateTime installedAt;
  DateTime updatedAt;

  InstalledSourceRecord({
    required this.packageName,
    required this.name,
    required this.versionName,
    required this.versionCode,
    required this.compatibleParserVersion,
    required this.description,
    required this.developer,
    required this.signatureMode,
    this.signatureSummary,
    this.updateURL,
    this.developerURL,
    this.homepageURL,
    this.remoteIconURL,
    required this.capabilities,
    required this.archiveFileName,
    this.localIconFileName,
    required this.isEnabled,
    required this.sortOrder,
    required this.installedAt,
    required this.updatedAt,
  });

  /// Whether this module's [compatibleParserVersion] matches [parserVersion].
  bool isCompatible({
    SourceSemanticVersion parserVersion = BgmSourceParser.semanticVersion,
  }) {
    final range = SourceVersionRange.tryParse(compatibleParserVersion);
    if (range == null) return false;
    return range.contains(parserVersion);
  }

  Map<String, Object?> toJson() => {
    'archiveFileName': archiveFileName,
    'capabilities': capabilities.toJson(),
    'compatibleParserVersion': compatibleParserVersion,
    'description': description,
    'developer': developer,
    if (developerURL != null) 'developerURL': developerURL.toString(),
    if (homepageURL != null) 'homepageURL': homepageURL.toString(),
    'installedAt': installedAt.toUtc().toIso8601String(),
    'isEnabled': isEnabled,
    if (localIconFileName != null) 'localIconFileName': localIconFileName,
    'name': name,
    'packageName': packageName,
    if (remoteIconURL != null) 'remoteIconURL': remoteIconURL.toString(),
    'signatureMode': signatureMode.rawValue,
    if (signatureSummary != null) 'signatureSummary': signatureSummary,
    'sortOrder': sortOrder,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (updateURL != null) 'updateURL': updateURL.toString(),
    'versionCode': versionCode,
    'versionName': versionName,
  };

  factory InstalledSourceRecord.fromJson(Map<String, Object?> json) {
    Uri? parseUri(Object? raw) {
      if (raw is! String || raw.isEmpty) return null;
      return Uri.tryParse(raw);
    }

    return InstalledSourceRecord(
      packageName: json['packageName'] as String,
      name: json['name'] as String,
      versionName: json['versionName'] as String,
      versionCode: (json['versionCode'] as num).toInt(),
      compatibleParserVersion: json['compatibleParserVersion'] as String,
      description: json['description'] as String? ?? '',
      developer: json['developer'] as String,
      signatureMode: SourceSignatureMode.fromRaw(
        json['signatureMode'] as String?,
      ),
      signatureSummary: json['signatureSummary'] as String?,
      updateURL: parseUri(json['updateURL']),
      developerURL: parseUri(json['developerURL']),
      homepageURL: parseUri(json['homepageURL']),
      remoteIconURL: parseUri(json['remoteIconURL']),
      capabilities: SourceCapabilitySummary.fromJson(
        (json['capabilities'] as Map<String, Object?>?) ?? const {},
      ),
      archiveFileName: json['archiveFileName'] as String,
      localIconFileName: json['localIconFileName'] as String?,
      isEnabled: json['isEnabled'] as bool? ?? true,
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      installedAt: DateTime.parse(json['installedAt'] as String).toUtc(),
      updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is InstalledSourceRecord &&
      other.packageName == packageName &&
      other.name == name &&
      other.versionName == versionName &&
      other.versionCode == versionCode &&
      other.compatibleParserVersion == compatibleParserVersion &&
      other.description == description &&
      other.developer == developer &&
      other.signatureMode == signatureMode &&
      other.signatureSummary == signatureSummary &&
      other.updateURL == updateURL &&
      other.developerURL == developerURL &&
      other.homepageURL == homepageURL &&
      other.remoteIconURL == remoteIconURL &&
      other.capabilities == capabilities &&
      other.archiveFileName == archiveFileName &&
      other.localIconFileName == localIconFileName &&
      other.isEnabled == isEnabled &&
      other.sortOrder == sortOrder &&
      other.installedAt.toUtc() == installedAt.toUtc() &&
      other.updatedAt.toUtc() == updatedAt.toUtc();

  @override
  int get hashCode => Object.hash(
    packageName,
    name,
    versionName,
    versionCode,
    compatibleParserVersion,
    description,
    developer,
    signatureMode,
    signatureSummary,
    updateURL,
    developerURL,
    homepageURL,
    remoteIconURL,
    capabilities,
    archiveFileName,
    localIconFileName,
    isEnabled,
    sortOrder,
    installedAt.toUtc(),
    updatedAt.toUtc(),
  );
}

/// Outcome of importing a `.zip` package into `SourceModuleStore`.
sealed class SourceInstallOutcome {
  const SourceInstallOutcome();

  const factory SourceInstallOutcome.installed(InstalledSourceRecord record) =
      SourceInstalledOutcome;

  const factory SourceInstallOutcome.updated({
    required String previousVersionName,
    required int previousVersionCode,
    required InstalledSourceRecord record,
  }) = SourceUpdatedOutcome;

  InstalledSourceRecord get record;
}

final class SourceInstalledOutcome extends SourceInstallOutcome {
  @override
  final InstalledSourceRecord record;
  const SourceInstalledOutcome(this.record);

  @override
  bool operator ==(Object other) =>
      other is SourceInstalledOutcome && other.record == record;

  @override
  int get hashCode => record.hashCode;
}

final class SourceUpdatedOutcome extends SourceInstallOutcome {
  final String previousVersionName;
  final int previousVersionCode;
  @override
  final InstalledSourceRecord record;

  const SourceUpdatedOutcome({
    required this.previousVersionName,
    required this.previousVersionCode,
    required this.record,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceUpdatedOutcome &&
      other.previousVersionName == previousVersionName &&
      other.previousVersionCode == previousVersionCode &&
      other.record == record;

  @override
  int get hashCode =>
      Object.hash(previousVersionName, previousVersionCode, record);
}

/// Summary of persistent storage entries currently held for an installed source.
class SourceStorageUsageSummary {
  final int keyCount;
  final int cookieCount;
  final bool hasHeadlessWebViewAuthorization;

  const SourceStorageUsageSummary({
    required this.keyCount,
    required this.cookieCount,
    this.hasHeadlessWebViewAuthorization = false,
  });

  bool get isEmpty =>
      keyCount == 0 && cookieCount == 0 && !hasHeadlessWebViewAuthorization;

  String get displayText => (keyCount == 0 && cookieCount == 0)
      ? '无已存数据'
      : '$keyCount 项键值 · $cookieCount 条 Cookie';

  @override
  bool operator ==(Object other) =>
      other is SourceStorageUsageSummary &&
      other.keyCount == keyCount &&
      other.cookieCount == cookieCount &&
      other.hasHeadlessWebViewAuthorization == hasHeadlessWebViewAuthorization;

  @override
  int get hashCode =>
      Object.hash(keyCount, cookieCount, hasHeadlessWebViewAuthorization);
}

/// Remote update descriptor parsed from the YAML document hosted at a source
/// module's `updateUrl`.
class SourceRemoteUpdateManifest {
  final String? packageName;
  final String versionName;
  final int versionCode;
  final Uri downloadURL;
  final String? compatibleParserVersion;
  final String? sha256;
  final String? changelog;

  const SourceRemoteUpdateManifest({
    this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.downloadURL,
    this.compatibleParserVersion,
    this.sha256,
    this.changelog,
  });

  static final RegExp _sha256HexPattern = RegExp(r'^[0-9a-f]{64}$');

  /// Parses and validates a remote update YAML document.
  static SourceRemoteUpdateManifest parse({
    required String yamlText,
    required Uri baseUpdateURL,
  }) {
    final SourceValue rootValue;
    try {
      rootValue = SourceYAMLParser.parse(yamlText);
    } on SourceParserError catch (error) {
      throw SourceModuleError.invalidUpdateManifest(error.errorDescription);
    } catch (error) {
      throw SourceModuleError.invalidUpdateManifest(error.toString());
    }

    final dict = rootValue.objectValue;
    if (dict == null) {
      throw SourceModuleError.invalidUpdateManifest(
        '更新清单根节点必须是键值映射（YAML Mapping）。',
      );
    }

    final rawPkg = dict['packageName']?.stringValue?.trim();
    final packageName = (rawPkg != null && rawPkg.isNotEmpty) ? rawPkg : null;

    final versionName = dict['versionName']?.coercedStringValue?.trim();
    if (versionName == null || versionName.isEmpty) {
      throw SourceModuleError.invalidUpdateManifest('缺少有效的 versionName 字段。');
    }

    final versionCode = dict['versionCode']?.intValue;
    if (versionCode == null || versionCode < 1) {
      throw SourceModuleError.invalidUpdateManifest(
        'versionCode 必须为大于等于 1 的整数。',
      );
    }

    final rawDownload = dict['downloadUrl']?.coercedStringValue?.trim();
    final downloadURL = (rawDownload != null && rawDownload.isNotEmpty)
        ? SourceURLResolver.resolve(rawDownload, baseURL: baseUpdateURL)
        : null;
    final scheme = downloadURL?.scheme.toLowerCase();
    if (downloadURL == null || (scheme != 'http' && scheme != 'https')) {
      throw SourceModuleError.invalidUpdateManifest(
        '缺少有效的 http(s) downloadUrl 下载链接。',
      );
    }

    String? compatibleRange;
    final rawRange = dict['compatibleParserVersion']?.coercedStringValue
        ?.trim();
    if (rawRange != null && rawRange.isNotEmpty) {
      if (SourceVersionRange.tryParse(rawRange) == null) {
        throw SourceModuleError.invalidUpdateManifest(
          'compatibleParserVersion（$rawRange）版本范围格式无效。',
        );
      }
      compatibleRange = rawRange;
    }

    String? sha256;
    final rawHash = dict['sha256']?.coercedStringValue?.trim().toLowerCase();
    if (rawHash != null && rawHash.isNotEmpty) {
      if (!_sha256HexPattern.hasMatch(rawHash)) {
        throw SourceModuleError.invalidUpdateManifest(
          'sha256 字段必须是 64 位十六进制字符串。',
        );
      }
      sha256 = rawHash;
    }

    final rawLog = dict['changelog']?.coercedStringValue?.trim();
    final changelog = (rawLog != null && rawLog.isNotEmpty) ? rawLog : null;

    return SourceRemoteUpdateManifest(
      packageName: packageName,
      versionName: versionName,
      versionCode: versionCode,
      downloadURL: downloadURL,
      compatibleParserVersion: compatibleRange,
      sha256: sha256,
      changelog: changelog,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SourceRemoteUpdateManifest &&
      other.packageName == packageName &&
      other.versionName == versionName &&
      other.versionCode == versionCode &&
      other.downloadURL == downloadURL &&
      other.compatibleParserVersion == compatibleParserVersion &&
      other.sha256 == sha256 &&
      other.changelog == changelog;

  @override
  int get hashCode => Object.hash(
    packageName,
    versionName,
    versionCode,
    downloadURL,
    compatibleParserVersion,
    sha256,
    changelog,
  );
}

/// Result of checking `updateUrl` for an installed search source module.
sealed class SourceUpdateCheckResult {
  const SourceUpdateCheckResult();

  const factory SourceUpdateCheckResult.upToDate({
    required InstalledSourceRecord installed,
    required String remoteVersionName,
    required int remoteVersionCode,
  }) = SourceUpdateUpToDate;

  const factory SourceUpdateCheckResult.incompatibleParserVersion({
    required InstalledSourceRecord installed,
    required SourceRemoteUpdateManifest remoteManifest,
    required String currentParserVersion,
  }) = SourceUpdateIncompatibleParserVersion;

  const factory SourceUpdateCheckResult.updateAvailable({
    required InstalledSourceRecord installed,
    required SourceRemoteUpdateManifest remoteManifest,
  }) = SourceUpdateAvailable;
}

final class SourceUpdateUpToDate extends SourceUpdateCheckResult {
  final InstalledSourceRecord installed;
  final String remoteVersionName;
  final int remoteVersionCode;

  const SourceUpdateUpToDate({
    required this.installed,
    required this.remoteVersionName,
    required this.remoteVersionCode,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceUpdateUpToDate &&
      other.installed == installed &&
      other.remoteVersionName == remoteVersionName &&
      other.remoteVersionCode == remoteVersionCode;

  @override
  int get hashCode =>
      Object.hash(installed, remoteVersionName, remoteVersionCode);
}

final class SourceUpdateIncompatibleParserVersion
    extends SourceUpdateCheckResult {
  final InstalledSourceRecord installed;
  final SourceRemoteUpdateManifest remoteManifest;
  final String currentParserVersion;

  const SourceUpdateIncompatibleParserVersion({
    required this.installed,
    required this.remoteManifest,
    required this.currentParserVersion,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceUpdateIncompatibleParserVersion &&
      other.installed == installed &&
      other.remoteManifest == remoteManifest &&
      other.currentParserVersion == currentParserVersion;

  @override
  int get hashCode =>
      Object.hash(installed, remoteManifest, currentParserVersion);
}

final class SourceUpdateAvailable extends SourceUpdateCheckResult {
  final InstalledSourceRecord installed;
  final SourceRemoteUpdateManifest remoteManifest;

  const SourceUpdateAvailable({
    required this.installed,
    required this.remoteManifest,
  });

  @override
  bool operator ==(Object other) =>
      other is SourceUpdateAvailable &&
      other.installed == installed &&
      other.remoteManifest == remoteManifest;

  @override
  int get hashCode => Object.hash(installed, remoteManifest);
}
