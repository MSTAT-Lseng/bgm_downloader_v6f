// App
// Bridges Android system proxy settings into dart:io HttpOverrides so Dio and
// HttpClient follow system proxy configuration and live proxy updates.

import 'dart:io';

import 'package:flutter/services.dart';

import '../modules/BgmLogger/BgmLogger.dart';

/// Immutable snapshot of an Android system HTTP proxy configuration.
class SystemProxyConfig {
  final String host;
  final int port;
  final List<String> exclusionList;

  SystemProxyConfig({
    required this.host,
    required this.port,
    Iterable<String> exclusionList = const <String>[],
  }) : exclusionList = List<String>.unmodifiable(
         exclusionList
             .map((entry) => entry.trim())
             .where((entry) => entry.isNotEmpty),
       );

  /// Parses a platform-channel payload into a [SystemProxyConfig], returning
  /// `null` when absent or invalid.
  static SystemProxyConfig? fromMap(Map<Object?, Object?>? map) {
    if (map == null) {
      return null;
    }

    final rawHost = map['host'];
    if (rawHost is! String) {
      return null;
    }
    final host = rawHost.trim();
    if (host.isEmpty) {
      return null;
    }

    final rawPort = map['port'];
    final int? port = switch (rawPort) {
      int value => value,
      num value => value.toInt(),
      String value => int.tryParse(value.trim()),
      _ => null,
    };
    if (port == null || port <= 0) {
      return null;
    }

    final rawExclusions = map['exclusionList'];
    final exclusions = <String>[];
    if (rawExclusions is List) {
      for (final item in rawExclusions) {
        if (item is String) {
          final trimmed = item.trim();
          if (trimmed.isNotEmpty) {
            exclusions.add(trimmed);
          }
        }
      }
    }

    return SystemProxyConfig(host: host, port: port, exclusionList: exclusions);
  }

  /// Proxy `host:port` authority with brackets added for bare IPv6 literals.
  String get authority {
    if (host.contains(':') && !host.startsWith('[')) {
      return '[$host]:$port';
    }
    return '$host:$port';
  }

  /// Returns `true` when [uri] matches an entry in [exclusionList].
  bool shouldBypass(Uri uri) {
    final targetHost = _stripIpv6Brackets(uri.host.toLowerCase());
    if (targetHost.isEmpty) {
      return true;
    }

    for (final rawRule in exclusionList) {
      final rule = _stripIpv6Brackets(rawRule.trim().toLowerCase());
      if (rule.isEmpty) {
        continue;
      }
      if (rule == '*') {
        return true;
      }
      if (rule.startsWith('*.')) {
        final suffix = rule.substring(1); // '.domain'
        final bareDomain = suffix.substring(1);
        if (targetHost == bareDomain || targetHost.endsWith(suffix)) {
          return true;
        }
        continue;
      }
      if (rule.startsWith('.')) {
        final bareDomain = rule.substring(1);
        if (targetHost == bareDomain || targetHost.endsWith(rule)) {
          return true;
        }
        continue;
      }
      if (rule.endsWith('*')) {
        final prefix = rule.substring(0, rule.length - 1);
        if (targetHost.startsWith(prefix)) {
          return true;
        }
        continue;
      }
      if (targetHost == rule) {
        return true;
      }
    }

    return false;
  }

  /// Resolves the PAC-style directive returned to [HttpClient.findProxy].
  String resolveProxy(Uri uri) =>
      shouldBypass(uri) ? 'DIRECT' : 'PROXY $authority';

  static String _stripIpv6Brackets(String value) {
    if (value.startsWith('[') && value.endsWith(']') && value.length >= 2) {
      return value.substring(1, value.length - 1);
    }
    return value;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! SystemProxyConfig ||
        other.host != host ||
        other.port != port ||
        other.exclusionList.length != exclusionList.length) {
      return false;
    }
    for (var i = 0; i < exclusionList.length; i++) {
      if (other.exclusionList[i] != exclusionList[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(host, port, Object.hashAll(exclusionList));

  @override
  String toString() =>
      'SystemProxyConfig(authority: $authority, exclusions: $exclusionList)';
}

/// Global [HttpOverrides] forwarding all `dart:io` [HttpClient] proxy lookups
/// to the latest [SystemProxyConfig], falling back to environment variables.
class SystemProxyOverrides extends HttpOverrides {
  SystemProxyConfig? _currentConfig;

  SystemProxyConfig? get currentConfig => _currentConfig;

  void updateConfig(SystemProxyConfig? config) {
    _currentConfig = config;
  }

  String resolveProxy(Uri uri) {
    final config = _currentConfig;
    if (config != null) {
      return config.resolveProxy(uri);
    }
    return HttpClient.findProxyFromEnvironment(uri);
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    // Close over `this` so cached HttpClient instances (such as Dio's
    // IOHttpClientAdapter) observe live system proxy updates immediately.
    client.findProxy = resolveProxy;
    return client;
  }
}

/// Manages synchronizing Android's system proxy into [HttpOverrides.global].
abstract final class SystemProxyManager {
  static const String channelName = 'm20.bgm.downloader.v5/system_proxy';
  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  static final BgmLogger _logger = BgmLogger.module('App');

  static SystemProxyOverrides? _overrides;
  static MethodChannel? _activeChannel;

  static SystemProxyConfig? get currentConfig => _overrides?.currentConfig;

  /// Installs [SystemProxyOverrides] as [HttpOverrides.global], registers the
  /// live proxy-change handler on Android, and fetches the initial proxy.
  static Future<void> install({
    MethodChannel? channel,
    bool? isAndroidOverride,
  }) async {
    final overrides = _overrides ??= SystemProxyOverrides();
    HttpOverrides.global = overrides;

    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    if (!isAndroid) {
      overrides.updateConfig(null);
      return;
    }

    final resolvedChannel = channel ?? _defaultChannel;
    _activeChannel = resolvedChannel;
    resolvedChannel.setMethodCallHandler(_handlePlatformCall);

    await refresh();
  }

  /// Queries the Android platform channel for the current system proxy.
  static Future<void> refresh() async {
    final channel = _activeChannel;
    if (channel == null) {
      return;
    }
    try {
      final map = await channel.invokeMapMethod<Object?, Object?>(
        'getSystemProxy',
      );
      _applyConfig(SystemProxyConfig.fromMap(map));
    } on MissingPluginException {
      // Ignore when running without the Android embedding (e.g. unit tests).
    } on PlatformException catch (error, stackTrace) {
      _logger.w(
        'Failed to read Android system proxy',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  static Future<Object?> _handlePlatformCall(MethodCall call) async {
    if (call.method == 'onSystemProxyChanged') {
      final args = call.arguments;
      final map = args is Map ? args : null;
      _applyConfig(SystemProxyConfig.fromMap(map));
    }
    return null;
  }

  static void _applyConfig(SystemProxyConfig? config) {
    final overrides = _overrides;
    if (overrides == null || config == overrides.currentConfig) {
      return;
    }
    overrides.updateConfig(config);
    if (config != null) {
      _logger.i(
        'System proxy enabled: ${config.authority}'
        ' (exclusions=${config.exclusionList.length})',
      );
    } else {
      _logger.i('System proxy cleared; using direct/environment routing');
    }
  }

  /// Clears installed channel handlers and global overrides for tests.
  static void resetForTesting() {
    _activeChannel?.setMethodCallHandler(null);
    _activeChannel = null;
    _overrides = null;
    HttpOverrides.global = null;
  }
}
