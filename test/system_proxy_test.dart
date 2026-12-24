// App
// Unit tests for Android system proxy parsing, exclusion matching, and live
// HttpOverrides bridging.

import 'dart:io';

import 'package:bgm_downloader/app/SystemProxy.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(SystemProxyManager.channelName);
  const codec = StandardMethodCodec();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SystemProxyManager.resetForTesting();
  });

  test('SystemProxyConfig.fromMap parses IPv4, IPv6, and string ports', () {
    final ipv4 = SystemProxyConfig.fromMap(<Object?, Object?>{
      'host': ' 192.168.1.10 ',
      'port': 7890,
      'exclusionList': <Object?>[' localhost ', '', '127.0.0.1'],
    });
    expect(ipv4, isNotNull);
    expect(ipv4!.authority, '192.168.1.10:7890');
    expect(ipv4.exclusionList, <String>['localhost', '127.0.0.1']);

    final ipv6 = SystemProxyConfig.fromMap(<Object?, Object?>{
      'host': '::1',
      'port': '8888',
    });
    expect(ipv6, isNotNull);
    expect(ipv6!.authority, '[::1]:8888');

    expect(SystemProxyConfig.fromMap(null), isNull);
    expect(SystemProxyConfig.fromMap(<Object?, Object?>{'host': ''}), isNull);
    expect(
      SystemProxyConfig.fromMap(<Object?, Object?>{
        'host': '1.2.3.4',
        'port': 0,
      }),
      isNull,
    );
  });

  test('SystemProxyConfig.resolveProxy handles exclusion rules', () {
    final config = SystemProxyConfig(
      host: '127.0.0.1',
      port: 7890,
      exclusionList: <String>[
        'localhost',
        '127.0.0.1',
        '*.example.com',
        '.corp.local',
        '192.168.*',
        '[::1]',
      ],
    );

    expect(config.resolveProxy(Uri.parse('https://localhost/api')), 'DIRECT');
    expect(
      config.resolveProxy(Uri.parse('https://127.0.0.1:8080/a')),
      'DIRECT',
    );
    expect(config.resolveProxy(Uri.parse('https://api.example.com')), 'DIRECT');
    expect(config.resolveProxy(Uri.parse('https://example.com')), 'DIRECT');
    expect(config.resolveProxy(Uri.parse('https://a.corp.local')), 'DIRECT');
    expect(config.resolveProxy(Uri.parse('http://192.168.31.2')), 'DIRECT');
    expect(config.resolveProxy(Uri.parse('http://[::1]:8080')), 'DIRECT');
    expect(
      config.resolveProxy(Uri.parse('https://api.bgm.tv/calendar')),
      'PROXY 127.0.0.1:7890',
    );

    final bypassAll = SystemProxyConfig(
      host: '127.0.0.1',
      port: 7890,
      exclusionList: const <String>['*'],
    );
    expect(bypassAll.resolveProxy(Uri.parse('https://api.bgm.tv')), 'DIRECT');
  });

  test('SystemProxyOverrides reflects live config updates', () {
    final overrides = SystemProxyOverrides();
    final target = Uri.parse('https://api.bgm.tv/calendar');

    expect(
      overrides.resolveProxy(target),
      HttpClient.findProxyFromEnvironment(target),
    );

    overrides.updateConfig(SystemProxyConfig(host: '10.0.2.2', port: 8888));
    expect(overrides.resolveProxy(target), 'PROXY 10.0.2.2:8888');

    overrides.updateConfig(null);
    expect(
      overrides.resolveProxy(target),
      HttpClient.findProxyFromEnvironment(target),
    );
  });

  test(
    'SystemProxyManager installs initial proxy and handles live updates',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getSystemProxy') {
              return <String, Object>{
                'host': '127.0.0.1',
                'port': 7890,
                'exclusionList': <String>['localhost'],
              };
            }
            return null;
          });

      await SystemProxyManager.install(
        channel: channel,
        isAndroidOverride: true,
      );

      final overrides = HttpOverrides.current! as SystemProxyOverrides;
      expect(
        overrides.resolveProxy(Uri.parse('https://api.bgm.tv/calendar')),
        'PROXY 127.0.0.1:7890',
      );
      expect(
        overrides.resolveProxy(Uri.parse('https://localhost/test')),
        'DIRECT',
      );

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            SystemProxyManager.channelName,
            codec.encodeMethodCall(
              const MethodCall('onSystemProxyChanged', <String, Object>{
                'host': '10.0.2.2',
                'port': 9090,
                'exclusionList': <String>[],
              }),
            ),
            (_) {},
          );
      expect(
        overrides.resolveProxy(Uri.parse('https://api.bgm.tv/calendar')),
        'PROXY 10.0.2.2:9090',
      );

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            SystemProxyManager.channelName,
            codec.encodeMethodCall(
              const MethodCall('onSystemProxyChanged', null),
            ),
            (_) {},
          );
      expect(SystemProxyManager.currentConfig, isNull);
    },
  );

  test(
    'SystemProxyManager ignores MissingPluginException gracefully',
    () async {
      await SystemProxyManager.install(
        channel: channel,
        isAndroidOverride: true,
      );
      expect(HttpOverrides.current, isA<SystemProxyOverrides>());
      expect(SystemProxyManager.currentConfig, isNull);
    },
  );
}
