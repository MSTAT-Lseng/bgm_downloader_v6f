// BgmSettings
// Remote app-update manifest model and version comparison.

import 'package:flutter/services.dart';

import '../../BgmLogger/BgmLogger.dart';

/// Numeric components used for comparison, independent of display suffixes.
class AppVersion implements Comparable<AppVersion> {
  final int major;
  final int minor;
  final int patch;

  const AppVersion(this.major, [this.minor = 0, this.patch = 0]);

  static final _pattern = RegExp(
    r'^[vV]?([0-9]+)(?:\.([0-9]+))?(?:\.([0-9]+))?(?:[-+].*)?$',
  );

  static AppVersion? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    final major = int.tryParse(match[1]!);
    final minor = int.tryParse(match[2] ?? '0');
    final patch = int.tryParse(match[3] ?? '0');
    if (major == null || minor == null || patch == null) return null;
    return AppVersion(major, minor, patch);
  }

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

class AppUpdateManifest {
  final String version;
  final AppVersion parsedVersion;
  final int? build;
  final String? releaseNotes;
  final Uri downloadURL;

  const AppUpdateManifest._({
    required this.version,
    required this.parsedVersion,
    required this.build,
    required this.releaseNotes,
    required this.downloadURL,
  });

  factory AppUpdateManifest.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Expected an update manifest object');
    }
    final version = json['version'];
    final build = json['build'];
    final notes = json['releaseNotes'];
    final url = json['downloadURL'];
    final parsed = version is String ? AppVersion.tryParse(version) : null;
    final downloadURL = url is String ? Uri.tryParse(url.trim()) : null;
    if (version is! String ||
        parsed == null ||
        build is! int? ||
        notes is! String? ||
        downloadURL == null ||
        !isHttpURL(downloadURL)) {
      throw const FormatException('Invalid update manifest fields');
    }
    final trimmedNotes = notes?.trim();
    return AppUpdateManifest._(
      version: version.trim(),
      parsedVersion: parsed,
      build: build,
      releaseNotes: trimmedNotes == '' ? null : trimmedNotes,
      downloadURL: downloadURL,
    );
  }

  static bool isHttpURL(Uri url) =>
      (url.scheme == 'https' || url.scheme == 'http') && url.host.isNotEmpty;
}

class AppUpdateCheckResult {
  final AppUpdateManifest manifest;
  final bool updateAvailable;

  const AppUpdateCheckResult(this.manifest, {required this.updateAvailable});
}

AppUpdateCheckResult compareAppUpdate({
  required AppUpdateManifest manifest,
  required AppVersion currentVersion,
  int? currentBuild,
}) {
  final order = manifest.parsedVersion.compareTo(currentVersion);
  final remoteBuild = manifest.build;
  return AppUpdateCheckResult(
    manifest,
    updateAvailable:
        order > 0 ||
        (order == 0 &&
            remoteBuild != null &&
            currentBuild != null &&
            remoteBuild > currentBuild),
  );
}

/// The installed APK is the source of truth, including build-time overrides.
class InstalledAppVersion {
  static const _channel = MethodChannel('m20.bgm.downloader.v5/app_info');

  final String? version;
  final int? build;

  const InstalledAppVersion({this.version, this.build});

  static Future<InstalledAppVersion> read() async {
    try {
      final info = await _channel.invokeMapMethod<String, Object?>(
        'getInstalledAppVersion',
      );
      final version = (info?['versionName'] as String?)?.trim();
      return InstalledAppVersion(
        version: version == '' ? null : version,
        build: info?['versionCode'] as int?,
      );
    } on Exception catch (error) {
      BgmLogger.module('BgmSettings')
          .w('Cannot read installed app version', error: error);
      return const InstalledAppVersion();
    }
  }

  String get description => switch ((version, build)) {
    (final String name, final int code) => '$name（$code）',
    (final String name, null) => name,
    (null, final int code) => '构建 $code',
    (null, null) => '未知版本',
  };
}
