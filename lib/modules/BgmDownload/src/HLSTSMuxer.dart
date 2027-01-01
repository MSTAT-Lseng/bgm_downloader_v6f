// BgmDownload
// Transport stream probing, fake-header stripping, and Android MediaMuxer bridge.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'BgmDownload.dart';
import 'DownloadError.dart';
import 'DownloadModels.dart';

final class HLSMuxSegmentInput {
  final File file;
  final bool hasDiscontinuity;

  const HLSMuxSegmentInput({required this.file, this.hasDiscontinuity = false});
}

sealed class HLSMuxResult {
  File get file;

  const HLSMuxResult();
}

final class HLSMuxMp4 extends HLSMuxResult {
  @override
  final File file;

  const HLSMuxMp4(this.file);
}

final class HLSMuxTsFallback extends HLSMuxResult {
  @override
  final File file;

  const HLSMuxTsFallback(this.file);
}

final class TransportStreamInfo {
  final File file;
  final int syncOffset;
  final int packetStride;

  const TransportStreamInfo({
    required this.file,
    required this.syncOffset,
    required this.packetStride,
  });
}

abstract final class HLSTSMuxer {
  static const int tsPacketSize = 188;
  static const int probePacketCount = 5;
  static const int maxFakeHeaderScanBytes = 65536;
  static const String mediaChannelName = 'm20.bgm.downloader.v5/download_media';

  static const MethodChannel mediaChannel = MethodChannel(mediaChannelName);

  static final Map<String, void Function(String stage, int percent)>
  _progressHandlers = <String, void Function(String stage, int percent)>{};
  static bool _handlerInstalled = false;

  static void ensureProgressHandlerInstalled() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    mediaChannel.setMethodCallHandler((call) async {
      if (call.method != 'onProgress') return;
      final args = call.arguments;
      if (args is! Map) return;
      final opId = args['operationId'];
      final stage = args['stage'];
      final percent = args['percent'];
      if (opId is String && stage is String && percent is num) {
        _progressHandlers[opId]?.call(stage, percent.toInt());
      }
    });
  }

  static void registerProgressHandler(
    String operationId,
    void Function(String stage, int percent) handler,
  ) {
    ensureProgressHandlerInstalled();
    _progressHandlers[operationId] = handler;
  }

  static void unregisterProgressHandler(String operationId) {
    _progressHandlers.remove(operationId);
  }

  static Future<void> cancelNativeOperation(String operationId) async {
    try {
      await mediaChannel.invokeMethod<void>('cancelOperation', {
        'operationId': operationId,
      });
    } on MissingPluginException {
      // Ignore on unsupported hosts/tests.
    } on PlatformException {
      // Ignore cancellation errors.
    }
  }

  static bool looksLikeFMP4(Uint8List data) {
    if (data.length < 8) return false;
    final boxType = String.fromCharCodes(data.sublist(4, 8));
    return boxType == 'ftyp' || boxType == 'styp' || boxType == 'moof';
  }

  static int? findTSSyncOffset(
    Uint8List data, {
    int packetStride = tsPacketSize,
  }) {
    if (packetStride < tsPacketSize || data.length <= packetStride) {
      return null;
    }
    final maxScan = data.length - tsPacketSize;
    final limit = maxFakeHeaderScanBytes < maxScan
        ? maxFakeHeaderScanBytes
        : maxScan;
    final calcRequired = (data.length - 1) ~/ packetStride + 1;
    final required = calcRequired < 3 ? calcRequired : 3;

    for (var offset = 0; offset <= limit; offset++) {
      if (data[offset] != 0x47) continue;
      if (offset + (required - 1) * packetStride >= data.length) break;
      final available = (data.length - offset - 1) ~/ packetStride + 1;
      final checks = available < probePacketCount
          ? available
          : probePacketCount;
      var matched = true;
      for (var i = 1; i < checks; i++) {
        if (data[offset + i * packetStride] != 0x47) {
          matched = false;
          break;
        }
      }
      if (matched) return offset;
    }
    return null;
  }

  static Future<TransportStreamInfo?> probeTransportStream(File file) async {
    final headerCap =
        maxFakeHeaderScanBytes + probePacketCount * (tsPacketSize + 4);
    final header = await _readLeadingBytes(file, headerCap);
    if (looksLikeFMP4(header)) return null;
    for (final stride in const <int>[tsPacketSize, tsPacketSize + 4]) {
      final offset = findTSSyncOffset(header, packetStride: stride);
      if (offset != null) {
        return TransportStreamInfo(
          file: file,
          syncOffset: offset,
          packetStride: stride,
        );
      }
    }
    return null;
  }

  static Future<HLSMuxResult> remux({
    File? initSegmentFile,
    required List<HLSMuxSegmentInput> segments,
    required Directory outputDirectory,
    required String baseName,
    void Function(double fraction)? onProgress,
    bool Function()? isCancelled,
    void Function(String operationId)? onOperationStarted,
  }) async {
    if (isCancelled?.call() == true) {
      throw const DownloadCancelledException();
    }
    if (segments.isEmpty) {
      throw const DownloadError.muxingFailed('没有可封装的视频分片');
    }

    final mp4File = File(
      '${outputDirectory.path}${Platform.pathSeparator}$baseName.mp4',
    );
    final tsFile = File(
      '${outputDirectory.path}${Platform.pathSeparator}$baseName.ts',
    );
    await _deleteIfExists(mp4File);
    await _deleteIfExists(tsFile);

    bool isFMP4;
    if (initSegmentFile != null) {
      isFMP4 = true;
    } else {
      final probe = await _readLeadingBytes(segments.first.file, 64);
      isFMP4 = looksLikeFMP4(probe);
    }

    final operationId = generateDownloadTaskId();
    onOperationStarted?.call(operationId);
    registerProgressHandler(operationId, (_, percent) {
      onProgress?.call((percent / 100.0).clamp(0.0, 1.0));
    });

    try {
      await mediaChannel.invokeMethod<String>('remuxHLS', {
        'initSegmentPath': initSegmentFile?.path,
        'segments': [
          for (final seg in segments)
            {'path': seg.file.path, 'hasDiscontinuity': seg.hasDiscontinuity},
        ],
        'isFmp4': isFMP4,
        'outputPath': mp4File.path,
        'operationId': operationId,
      });
      if (isCancelled?.call() == true) {
        await _deleteIfExists(mp4File);
        throw const DownloadCancelledException();
      }
      if (await mp4File.exists() && await mp4File.length() > 0) {
        onProgress?.call(1.0);
        return HLSMuxMp4(mp4File);
      }
    } on PlatformException catch (error) {
      await _deleteIfExists(mp4File);
      if (error.code == 'CANCELLED' || isCancelled?.call() == true) {
        throw const DownloadCancelledException();
      }
      BgmDownload.logger.w(
        'Native HLS remux failed (${error.code}), using fallback: ${error.message}',
      );
    } on MissingPluginException {
      await _deleteIfExists(mp4File);
    } finally {
      unregisterProgressHandler(operationId);
    }

    if (isCancelled?.call() == true) {
      throw const DownloadCancelledException();
    }

    if (isFMP4) {
      await _concatenateRawFiles(
        initFile: initSegmentFile,
        segments: segments,
        outputFile: mp4File,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      return HLSMuxMp4(mp4File);
    }

    await concatenateStrippedTS(
      segments: segments,
      outputFile: tsFile,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    return HLSMuxTsFallback(tsFile);
  }

  /// Remuxes a standalone TS/M2TS file into MP4 using bounded reads and the
  /// Android native MediaMuxer bridge. Leaves [stream.file] unmodified.
  static Future<void> remuxTransportStream(
    TransportStreamInfo stream,
    File outputFile, {
    required FutureOr<void> Function(int percent) onProgress,
    bool Function()? isCancelled,
    void Function(String operationId)? onOperationStarted,
  }) async {
    if (isCancelled?.call() == true) {
      throw const DownloadCancelledException();
    }
    final size = await stream.file.length();
    var position = stream.syncOffset;
    var hasVideoTrack = false;
    var lastPercent = 0;

    final raf = await stream.file.open();
    try {
      await raf.setPosition(position);
      int? pmtPid;
      final chunkBytes = stream.packetStride * 2048;
      while (position < size) {
        if (isCancelled?.call() == true) {
          throw const DownloadCancelledException();
        }
        final remaining = size - position;
        final toRead = remaining < chunkBytes ? remaining : chunkBytes;
        final chunk = await raf.read(toRead);
        if (chunk.isEmpty) break;
        final scan = _scanTransportChunk(chunk, stream.packetStride, pmtPid);
        pmtPid = scan.pmtPid;
        if (scan.hasVideoTrack) {
          hasVideoTrack = true;
        }
        position += chunk.length;
        final percent = ((position * 99) ~/ (size > 0 ? size : 1)).clamp(0, 99);
        if (percent > lastPercent) {
          lastPercent = percent;
          await onProgress(percent);
        }
      }
    } finally {
      await raf.close();
    }

    if (!hasVideoTrack) {
      await _deleteIfExists(outputFile);
      throw const DownloadError.muxingFailed('未找到可封装的视频轨道');
    }

    final operationId = generateDownloadTaskId();
    onOperationStarted?.call(operationId);
    registerProgressHandler(operationId, (_, percent) {
      final clamped = percent.clamp(0, 99);
      if (clamped > lastPercent) {
        lastPercent = clamped;
        unawaited(Future.value(onProgress(clamped)));
      }
    });

    try {
      await mediaChannel.invokeMethod<String>('remuxHLS', {
        'initSegmentPath': null,
        'segments': [
          {'path': stream.file.path, 'hasDiscontinuity': false},
        ],
        'isFmp4': false,
        'outputPath': outputFile.path,
        'operationId': operationId,
      });
      await onProgress(100);
    } on PlatformException catch (error) {
      await _deleteIfExists(outputFile);
      if (error.code == 'CANCELLED' || isCancelled?.call() == true) {
        throw const DownloadCancelledException();
      }
      throw DownloadError.muxingFailed(error.message ?? error.code);
    } on MissingPluginException {
      await _deleteIfExists(outputFile);
      throw const DownloadError.muxingFailed('当前平台不支持视频封装');
    } finally {
      unregisterProgressHandler(operationId);
    }
  }

  static Future<void> concatenateStrippedTS({
    required List<HLSMuxSegmentInput> segments,
    required File outputFile,
    void Function(double fraction)? onProgress,
    bool Function()? isCancelled,
  }) async {
    await outputFile.parent.create(recursive: true);
    final sink = outputFile.openWrite();
    try {
      for (var i = 0; i < segments.length; i++) {
        if (isCancelled?.call() == true) {
          throw const DownloadCancelledException();
        }
        final raw = await segments[i].file.readAsBytes();
        final syncOffset = findTSSyncOffset(raw);
        if (syncOffset != null && syncOffset > 0) {
          sink.add(Uint8List.sublistView(raw, syncOffset));
        } else {
          sink.add(raw);
        }
        onProgress?.call((i + 1) / segments.length);
      }
      await sink.flush();
    } catch (_) {
      await sink.close();
      await _deleteIfExists(outputFile);
      rethrow;
    }
    await sink.close();
  }

  static Future<void> _concatenateRawFiles({
    File? initFile,
    required List<HLSMuxSegmentInput> segments,
    required File outputFile,
    void Function(double fraction)? onProgress,
    bool Function()? isCancelled,
  }) async {
    await outputFile.parent.create(recursive: true);
    final sink = outputFile.openWrite();
    try {
      if (initFile != null && await initFile.exists()) {
        await sink.addStream(initFile.openRead());
      }
      for (var i = 0; i < segments.length; i++) {
        if (isCancelled?.call() == true) {
          throw const DownloadCancelledException();
        }
        await sink.addStream(segments[i].file.openRead());
        onProgress?.call((i + 1) / segments.length);
      }
      await sink.flush();
    } catch (_) {
      await sink.close();
      await _deleteIfExists(outputFile);
      rethrow;
    }
    await sink.close();
  }

  static Future<Uint8List> _readLeadingBytes(File file, int count) async {
    final raf = await file.open();
    try {
      return await raf.read(count);
    } finally {
      await raf.close();
    }
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static ({int? pmtPid, bool hasVideoTrack}) _scanTransportChunk(
    Uint8List data,
    int packetStride,
    int? currentPmtPid,
  ) {
    var pmtPid = currentPmtPid;
    var hasVideo = false;
    var offset = 0;
    final count = data.length;

    while (offset + tsPacketSize <= count) {
      if (data[offset] != 0x47) {
        offset += 1;
        continue;
      }
      final b1 = data[offset + 1];
      final b2 = data[offset + 2];
      final b3 = data[offset + 3];
      final payloadUnitStart = (b1 & 0x40) != 0;
      final pid = ((b1 & 0x1F) << 8) | b2;
      final adaptation = (b3 >> 4) & 0x03;
      var payloadStart = offset + 4;
      final packetEnd = offset + tsPacketSize;
      if (adaptation == 0 || adaptation == 2) {
        offset += packetStride;
        continue;
      }
      if (adaptation == 3) {
        if (payloadStart >= packetEnd) {
          offset += packetStride;
          continue;
        }
        payloadStart += 1 + data[payloadStart];
        if (payloadStart >= packetEnd) {
          offset += packetStride;
          continue;
        }
      }

      if (pid == 0x0000) {
        var idx = payloadStart;
        if (payloadUnitStart && idx < packetEnd) {
          idx += 1 + data[idx];
        }
        if (idx + 8 <= packetEnd && data[idx] == 0x00) {
          final sectionLength = ((data[idx + 1] & 0x0F) << 8) | data[idx + 2];
          final end = (idx + 3 + sectionLength - 4).clamp(idx, packetEnd);
          var pos = idx + 8;
          while (pos + 4 <= end) {
            final programNumber = (data[pos] << 8) | data[pos + 1];
            final programPid = ((data[pos + 2] & 0x1F) << 8) | data[pos + 3];
            if (programNumber != 0) {
              pmtPid = programPid;
              break;
            }
            pos += 4;
          }
        }
      } else if (pmtPid != null && pid == pmtPid) {
        var idx = payloadStart;
        if (payloadUnitStart && idx < packetEnd) {
          idx += 1 + data[idx];
        }
        if (idx + 12 <= packetEnd && data[idx] == 0x02) {
          final sectionLength = ((data[idx + 1] & 0x0F) << 8) | data[idx + 2];
          final programInfoLen =
              ((data[idx + 10] & 0x0F) << 8) | data[idx + 11];
          final end = (idx + 3 + sectionLength - 4).clamp(idx, packetEnd);
          var pos = idx + 12 + programInfoLen;
          while (pos + 5 <= end) {
            final streamType = data[pos];
            final esInfoLen = ((data[pos + 3] & 0x0F) << 8) | data[pos + 4];
            if (streamType == 0x1B || streamType == 0x24) {
              hasVideo = true;
              return (pmtPid: pmtPid, hasVideoTrack: true);
            }
            pos += 5 + esInfoLen;
          }
        }
      }
      offset += packetStride;
    }
    return (pmtPid: pmtPid, hasVideoTrack: hasVideo);
  }
}
