// BgmSettings
// Version ordering and the Android update manifest contract.

import 'dart:convert';
import 'dart:typed_data';

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmSettings/BgmSettings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const _manifest = {
  'version': '6.0.1',
  'build': 6011,
  'downloadURL': 'https://example.org/update.apk',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses numeric versions and ignores display prefixes and suffixes', () {
    expect(AppVersion.tryParse('  V6.10-beta+1 '), const AppVersion(6, 10, 0));
    expect(AppVersion.tryParse('v6+6010'), const AppVersion(6, 0, 0));
    for (final invalid in ['', 'v', '-1', '6.', '6..1', '6.1.0.2', '6.x']) {
      expect(AppVersion.tryParse(invalid), isNull, reason: invalid);
    }
  });

  test('compares builds only for equal versions with two known codes', () {
    bool newer(String version, int? build, {int? installedBuild = 6010}) {
      return compareAppUpdate(
        manifest: AppUpdateManifest.fromJson({
          ..._manifest,
          'version': version,
          'build': build,
        }),
        currentVersion: const AppVersion(6, 9),
        currentBuild: installedBuild,
      ).updateAvailable;
    }

    expect(newer('6.10', 1), isTrue);
    expect(newer('6.8.99', 10000), isFalse);
    expect(newer('v6.9.0', 6011), isTrue);
    expect(newer('6.9', 6010), isFalse);
    expect(newer('6.9', null), isFalse);
    expect(newer('6.9', 6011, installedBuild: null), isFalse);
  });

  test('rejects malformed fields and non-web download links', () {
    for (final change in [
      {'version': 'invalid'},
      {'build': '6011'},
      {'releaseNotes': 42},
      {'downloadURL': '/update.apk'},
      {'downloadURL': 'https:///update.apk'},
      {'downloadURL': 'file:///update.apk'},
    ]) {
      expect(
        () => AppUpdateManifest.fromJson({..._manifest, ...change}),
        throwsFormatException,
      );
    }
    final minimal = AppUpdateManifest.fromJson({
      'version': '7',
      'releaseNotes': '  ',
      'downloadURL': 'https://example.org/download',
    });
    expect(AppUpdateAlert.message(minimal), '服务器上发布了新版本，是否前往下载？');
  });

  test(
    'shares overlapping requests and uses the Android URL rewrite hook',
    () async {
      final rewrite = _Rewrite();
      URLRewriteCenter.install(rewrite);
      addTearDown(() => URLRewriteCenter.install(null));
      var requests = 0;
      final dio = Dio()
        ..httpClientAdapter = _Adapter((options) {
          requests++;
          expect(
            options.uri,
            Uri.parse('https://mirror.example.org/android.json'),
          );
          expect(options.headers['Accept'], 'application/json');
          expect(options.headers['User-Agent'], contains('Android'));
          return ResponseBody.fromString(jsonEncode(_manifest), 200);
        });
      final client = AppUpdateClient(dio: dio);
      final results = await Future.wait([
        client.checkForUpdate(currentVersion: '6.0.1', currentBuild: 6010),
        client.checkForUpdate(currentVersion: '6.0.1', currentBuild: 6011),
      ]);
      expect(requests, 1);
      expect(results.first.updateAvailable, isTrue);
      expect(results.last.updateAvailable, isFalse);
    },
  );

  test(
    'rejects failed HTTP responses, invalid JSON and oversized bodies',
    () async {
      for (final (response, reason) in [
        (ResponseBody.fromString('unavailable', 503), 'HTTP 503'),
        (ResponseBody.fromString('{', 200), '格式不正确'),
        (ResponseBody.fromString(' ' * (64 * 1024 + 1), 200), '过大'),
      ]) {
        final dio = Dio()..httpClientAdapter = _Adapter((_) => response);
        await expectLater(
          AppUpdateClient(dio: dio).checkForUpdate(currentVersion: '6'),
          throwsA(
            isA<AppUpdateError>().having(
              (e) => e.message,
              'message',
              contains(reason),
            ),
          ),
        );
      }
    },
  );
}

class _Rewrite implements URLRewriting {
  @override
  Uri rewrittenURL(Uri url) {
    expect(
      url.toString(),
      'https://mstat.top/bgm_downloader/update_v6/android.json',
    );
    return Uri.parse('https://mirror.example.org/android.json');
  }
}

class _Adapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions) handler;

  _Adapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);

  @override
  void close({bool force = false}) {}
}
