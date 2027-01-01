// BgmDownload tests covering HLS parsing, transport stream probing, and queue behavior.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:bgm_downloader/modules/BgmDownload/BgmDownload.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({'BgmLogger.loggingEnabled': false});

  test('parses master playlist variants and resolves relative URLs', () {
    const m3u8 = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1920x1080
high/index.m3u8
''';
    final parsed = HLSPlaylistParser.parse(
      text: m3u8,
      baseURL: Uri.parse('https://example.com/videos/master.m3u8'),
    );

    expect(parsed, isA<HLSMasterPlaylist>());
    final variants = (parsed as HLSMasterPlaylist).variants;
    expect(variants, hasLength(2));
    expect(variants[1].bandwidth, 2400000);
    expect(
      variants[1].uri.toString(),
      'https://example.com/videos/high/index.m3u8',
    );
  });

  test('parses media playlist with AES-128 keys, init map, byte range, and discontinuity', () {
    const m3u8 = '''
#EXTM3U
#EXT-X-MEDIA-SEQUENCE:5
#EXT-X-MAP:URI="init.mp4"
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXT-X-BYTERANGE:100@20
#EXTINF:4.0,
seg0.ts
#EXT-X-KEY:METHOD=AES-128,URI="enc2.key",IV=0x0000000000000000000000000000000A
#EXT-X-DISCONTINUITY
#EXTINF:4.0,
seg1.ts
#EXT-X-ENDLIST
''';
    final parsed = HLSPlaylistParser.parse(
      text: m3u8,
      baseURL: Uri.parse('https://example.com/stream/index.m3u8'),
    );

    expect(parsed, isA<HLSMediaPlaylist>());
    final media = parsed as HLSMediaPlaylist;
    expect(
      media.initMap?.uri.toString(),
      'https://example.com/stream/init.mp4',
    );
    expect(media.segments, hasLength(2));
    expect(media.segments[0].sequenceNumber, 5);
    expect(
      media.segments[0].byteRange,
      const HLSByteRange(length: 100, offset: 20),
    );
    expect(
      media.segments[0].key?.uri.toString(),
      'https://example.com/stream/enc.key',
    );
    expect(
      media.segments[0].key?.resolvedIV(5),
      Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5]),
    );
    expect(media.segments[1].hasDiscontinuity, isTrue);
    expect(
      media.segments[1].key?.resolvedIV(6),
      Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10]),
    );
  });

  test('rejects live playlist and unsupported DRM', () {
    const live = '''
#EXTM3U
#EXTINF:4.0,
live0.ts
''';
    expect(
      () => HLSPlaylistParser.parse(
        text: live,
        baseURL: Uri.parse('https://example.com/live.m3u8'),
      ),
      throwsA(const DownloadError.liveStreamUnsupported()),
    );

    const drm = '''
#EXTM3U
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="license"
#EXTINF:4.0,
seg0.ts
#EXT-X-ENDLIST
''';
    expect(
      () => HLSPlaylistParser.parse(
        text: drm,
        baseURL: Uri.parse('https://example.com/drm.m3u8'),
      ),
      throwsA(const DownloadError.unsupportedDRM('SAMPLE-AES')),
    );
  });

  test('transport stream probing and missing-video rejection', () async {
    final temp = await Directory.systemTemp.createTemp('bgm_ts_test_');
    addTearDown(() => temp.delete(recursive: true));

    Uint8List nullPackets(int count, {int timestampBytes = 0}) {
      final builder = BytesBuilder(copy: false);
      final packet = Uint8List(timestampBytes + 188);
      packet[timestampBytes] = 0x47;
      packet[timestampBytes + 1] = 0x1F;
      packet[timestampBytes + 2] = 0xFF;
      packet[timestampBytes + 3] = 0x10;
      packet.fillRange(timestampBytes + 4, packet.length, 0xFF);
      for (var i = 0; i < count; i++) {
        builder.add(packet);
      }
      return builder.toBytes();
    }

    final prefixedFile = File('${temp.path}/prefixed.mp4');
    final prefix = utf8.encode('prefix');
    await prefixedFile.writeAsBytes([...prefix, ...nullPackets(5)]);
    final prefixed = await HLSTSMuxer.probeTransportStream(prefixedFile);
    expect(prefixed, isNotNull);
    expect(prefixed!.syncOffset, prefix.length);
    expect(prefixed.packetStride, 188);

    final m2tsFile = File('${temp.path}/sample.m2ts');
    await m2tsFile.writeAsBytes(nullPackets(5, timestampBytes: 4));
    final m2ts = await HLSTSMuxer.probeTransportStream(m2tsFile);
    expect(m2ts, isNotNull);
    expect(m2ts!.syncOffset, 4);
    expect(m2ts.packetStride, 192);

    final mp4File = File('${temp.path}/real.mp4');
    await mp4File.writeAsBytes([
      0,
      0,
      0,
      16,
      ...utf8.encode('ftypisom'),
      0,
      0,
      0,
      0,
      ...nullPackets(5),
    ]);
    expect(await HLSTSMuxer.probeTransportStream(mp4File), isNull);

    final nullTs = File('${temp.path}/empty_video.ts');
    final nullData = nullPackets(1000);
    await nullTs.writeAsBytes(nullData);
    final info = await HLSTSMuxer.probeTransportStream(nullTs);
    expect(info, isNotNull);
    final output = File('${temp.path}/out.mp4');
    final progress = <int>[];
    await expectLater(
      HLSTSMuxer.remuxTransportStream(info!, output, onProgress: progress.add),
      throwsA(isA<DownloadError>()),
    );
    expect(progress, isNotEmpty);
    expect(progress, isNot(contains(100)));
    expect(await nullTs.readAsBytes(), nullData);
  });

  test('manager deduplicates, maps failures, and recovers interrupted tasks', () async {
    final temp = await Directory.systemTemp.createTemp('bgm_dl_mgr_');
    addTearDown(() => temp.delete(recursive: true));

    final prefs = PlaybackPreferences();
    addTearDown(prefs.dispose);
    await prefs.prepare();
    await prefs.update(maxConcurrentDownloads: ConcurrentDownloadLimit.one);

    final ep1 = DownloadCatalogEpisode(
      title: '第1集',
      playPageURL: Uri.parse('https://example.com/ep1'),
    );
    final ep2 = DownloadCatalogEpisode(
      title: '第2集',
      playPageURL: Uri.parse('https://example.com/ep2'),
    );

    final manager = DownloadManager(
      rootDirectory: temp,
      playbackPreferences: prefs,
      streamResolver: (_, url) async {
        if (url.pathSegments.last == 'ep1') {
          return const DownloadStreamRequiresWebView();
        }
        return const DownloadStreamUnresolved();
      },
    );
    addTearDown(manager.dispose);
    await manager.prepare();

    manager.enqueueBatch(
      seriesTitle: '测试番剧',
      sourcePackageName: 'com.example.src',
      sourceName: '示例源',
      lineTitle: '线路1',
      episodes: [ep1, ep2],
    );
    manager.enqueueBatch(
      seriesTitle: '测试番剧',
      sourcePackageName: 'com.example.src',
      sourceName: '示例源',
      lineTitle: '线路1',
      episodes: [ep1],
    );

    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(manager.tasks, hasLength(2));
    for (final task in manager.tasks) {
      expect(task.state.isFailed, isTrue);
    }

    // Seed an active task on disk and confirm startup recovery marks it failed.
    final seedFile = File('${temp.path}/tasks.json');
    await seedFile.writeAsString(
      jsonEncode([
        DownloadTaskRecord(
          seriesTitle: '中断番剧',
          episodeTitle: '第1集',
          lineTitle: '线路1',
          sourcePackageName: 'com.example.src',
          sourceName: '示例源',
          playPageURL: Uri.parse('https://example.com/interrupted'),
          state: const DownloadTaskDownloading(
            phase: DownloadActivePhase.downloading,
            progress: 0.4,
            downloadedBytes: 1024,
          ),
        ).toJson(),
      ]),
    );

    final recovered = DownloadManager(
      rootDirectory: temp,
      playbackPreferences: prefs,
    );
    addTearDown(recovered.dispose);
    await recovered.prepare();
    expect(recovered.tasks, hasLength(1));
    expect(recovered.tasks.single.state, isA<DownloadTaskFailed>());
  });
}
