// BgmDownload
// Ephemeral HTTP downloader supporting direct video files and HLS (m3u8) streams with AES-128 decryption.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'DownloadError.dart';
import 'DownloadModels.dart';
import 'HLSPlaylistParser.dart';
import 'HLSTSMuxer.dart';

/// Cooperative cancellation handle shared across HTTP requests and native remuxing.
class DownloadCancellationToken {
  final CancelToken dioCancelToken = CancelToken();
  final List<void Function()> _listeners = <void Function()>[];
  bool _isCancelled = false;
  String? _activeNativeOperationId;

  bool get isCancelled => _isCancelled;

  void setActiveNativeOperation(String? operationId) {
    _activeNativeOperationId = operationId;
    if (_isCancelled && operationId != null) {
      unawaited(HLSTSMuxer.cancelNativeOperation(operationId));
    }
  }

  void addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    if (!dioCancelToken.isCancelled) {
      dioCancelToken.cancel('cancelled');
    }
    final nativeOp = _activeNativeOperationId;
    if (nativeOp != null) {
      unawaited(HLSTSMuxer.cancelNativeOperation(nativeOp));
    }
    final snapshot = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  void throwIfCancelled() {
    if (_isCancelled) {
      throw const DownloadCancelledException();
    }
  }
}

final class VideoDownloadProgress {
  final DownloadActivePhase phase;
  final double progress;
  final int downloadedBytes;
  final int? totalBytes;

  const VideoDownloadProgress({
    required this.phase,
    required this.progress,
    required this.downloadedBytes,
    this.totalBytes,
  });
}

final class VideoDownloadOutput {
  final File file;
  final String fileExtension;
  final int fileSize;

  const VideoDownloadOutput({
    required this.file,
    required this.fileExtension,
    required this.fileSize,
  });
}

class VideoStreamDownloader {
  static const int _maxSegmentConcurrency = 2;
  static const int _maxSegmentRetries = 2;
  static const int _maxMasterRedirects = 5;

  static final AesCbc _aes128Cbc = AesCbc.with128bits(
    macAlgorithm: MacAlgorithm.empty,
    paddingAlgorithm: PaddingAlgorithm.pkcs7,
  );

  Future<VideoDownloadOutput> download({
    required DownloadResolvedStream stream,
    required Directory destinationDirectory,
    required Directory tempDirectory,
    required String baseFileName,
    required void Function(VideoDownloadProgress progress) onProgress,
    DownloadCancellationToken? cancellationToken,
  }) async {
    final scheme = stream.url.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw DownloadError.invalidStreamURL(stream.url.toString());
    }

    await destinationDirectory.create(recursive: true);
    await tempDirectory.create(recursive: true);

    final token = cancellationToken ?? DownloadCancellationToken();
    final dio = _createEphemeralDio();
    final partFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}$baseFileName.part',
    );
    await _deleteIfExists(partFile);

    try {
      final probe = await _streamInitialResource(
        dio: dio,
        stream: stream,
        partFile: partFile,
        onProgress: onProgress,
        token: token,
      );

      if (probe.isHLSPlaylist) {
        final playlistBytes = await partFile.readAsBytes();
        await _deleteIfExists(partFile);
        final playlistText = _decodeText(playlistBytes);
        return await _downloadHLS(
          initialText: playlistText,
          baseURL: probe.finalURL,
          stream: stream,
          dio: dio,
          destinationDirectory: destinationDirectory,
          tempDirectory: tempDirectory,
          baseFileName: baseFileName,
          onProgress: onProgress,
          token: token,
        );
      }

      if (probe.expectedLength > 0 &&
          probe.bytesWritten != probe.expectedLength) {
        await _deleteIfExists(partFile);
        throw DownloadError.incompleteDownload(
          received: probe.bytesWritten,
          expected: probe.expectedLength,
        );
      }
      if (probe.bytesWritten <= 0) {
        await _deleteIfExists(partFile);
        throw const DownloadError.emptyResponse();
      }

      final ext = _inferFileExtension(
        responseURL: probe.finalURL,
        mimeType: probe.mimeType,
        suggestedFilename: probe.suggestedFilename,
      );
      final finalFile = File(
        '${destinationDirectory.path}${Platform.pathSeparator}$baseFileName.$ext',
      );
      await _moveReplacing(partFile, finalFile);
      onProgress(
        VideoDownloadProgress(
          phase: DownloadActivePhase.downloading,
          progress: 1.0,
          downloadedBytes: probe.bytesWritten,
          totalBytes: probe.bytesWritten,
        ),
      );
      return VideoDownloadOutput(
        file: finalFile,
        fileExtension: ext,
        fileSize: probe.bytesWritten,
      );
    } finally {
      token.setActiveNativeOperation(null);
      dio.close(force: true);
    }
  }

  Dio _createEphemeralDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 30),
        followRedirects: true,
        maxRedirects: 10,
        validateStatus: (_) => true,
        responseType: ResponseType.stream,
      ),
    );
  }

  Future<_InitialProbeResult> _streamInitialResource({
    required Dio dio,
    required DownloadResolvedStream stream,
    required File partFile,
    required void Function(VideoDownloadProgress progress) onProgress,
    required DownloadCancellationToken token,
  }) async {
    token.throwIfCancelled();
    final rewritten = URLRewriteCenter.rewrite(stream.url);
    final headers = _buildHeaders(originalURL: stream.url, stream: stream);

    final Response<ResponseBody> response;
    try {
      response = await dio.getUri<ResponseBody>(
        rewritten,
        options: Options(headers: headers, responseType: ResponseType.stream),
        cancelToken: token.dioCancelToken,
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || token.isCancelled) {
        throw const DownloadCancelledException();
      }
      throw DownloadError.networkFailure(error.message ?? error.toString());
    }

    final statusCode = response.statusCode ?? 0;
    if (statusCode < 200 || statusCode >= 300) {
      await _drainQuietly(response.data);
      throw DownloadError.httpStatus(statusCode);
    }

    final contentType = response.headers.value('content-type')?.toLowerCase();
    if (contentType != null && contentType.contains('text/html')) {
      await _drainQuietly(response.data);
      throw const DownloadError.invalidHTMLResponse();
    }

    final body = response.data;
    if (body == null) {
      throw const DownloadError.emptyResponse();
    }

    final expectedLength = _parseContentLength(response.headers);
    final suggestedFilename = _parseSuggestedFilename(response.headers);
    final leading = BytesBuilder(copy: false);
    var didValidateLeading = false;
    var bytesWritten = 0;

    final sink = partFile.openWrite();
    try {
      await for (final chunk in body.stream) {
        token.throwIfCancelled();
        if (!didValidateLeading) {
          final remaining = 256 - leading.length;
          if (remaining > 0) {
            final take = chunk.length < remaining ? chunk.length : remaining;
            leading.add(chunk.sublist(0, take));
          }
          if (leading.length >= 64) {
            didValidateLeading = true;
            final head = leading.toBytes();
            if (_isHTML(head) && !HLSPlaylistParser.isPlaylist(head)) {
              throw const DownloadError.invalidHTMLResponse();
            }
          }
        }
        sink.add(chunk);
        bytesWritten += chunk.length;
        final ratio = expectedLength > 0
            ? (bytesWritten / expectedLength).clamp(0.0, 1.0)
            : 0.0;
        onProgress(
          VideoDownloadProgress(
            phase: DownloadActivePhase.downloading,
            progress: ratio,
            downloadedBytes: bytesWritten,
            totalBytes: expectedLength > 0 ? expectedLength : null,
          ),
        );
      }
      await sink.flush();
    } on DioException catch (error) {
      await sink.close();
      await _deleteIfExists(partFile);
      if (CancelToken.isCancel(error) || token.isCancelled) {
        throw const DownloadCancelledException();
      }
      throw DownloadError.networkFailure(error.message ?? error.toString());
    } catch (_) {
      await sink.close();
      await _deleteIfExists(partFile);
      rethrow;
    }
    await sink.close();

    final head = leading.toBytes();
    final isHLS = HLSPlaylistParser.isPlaylist(head);
    if (!didValidateLeading && _isHTML(head) && !isHLS) {
      await _deleteIfExists(partFile);
      throw const DownloadError.invalidHTMLResponse();
    }

    return _InitialProbeResult(
      finalURL: response.realUri,
      mimeType: contentType,
      suggestedFilename: suggestedFilename,
      expectedLength: expectedLength,
      bytesWritten: bytesWritten,
      isHLSPlaylist: isHLS,
    );
  }

  Future<VideoDownloadOutput> _downloadHLS({
    required String initialText,
    required Uri baseURL,
    required DownloadResolvedStream stream,
    required Dio dio,
    required Directory destinationDirectory,
    required Directory tempDirectory,
    required String baseFileName,
    required void Function(VideoDownloadProgress progress) onProgress,
    required DownloadCancellationToken token,
  }) async {
    final (segments, initMap) = await _resolveMediaPlaylist(
      initialText: initialText,
      baseURL: baseURL,
      stream: stream,
      dio: dio,
      depth: 0,
      token: token,
    );

    final segmentsDir = Directory(
      '${tempDirectory.path}${Platform.pathSeparator}segments-${generateDownloadTaskId()}',
    );
    await segmentsDir.create(recursive: true);

    try {
      File? initSegmentFile;
      if (initMap != null) {
        final initData = await _fetchDataWithRetry(
          dio: dio,
          url: initMap.uri,
          byteRange: initMap.byteRange,
          stream: stream,
          token: token,
        );
        final localInit = File(
          '${segmentsDir.path}${Platform.pathSeparator}init.mp4',
        );
        await localInit.writeAsBytes(initData, flush: true);
        initSegmentFile = localInit;
      }

      final keyCache = <Uri, Uint8List>{};
      final keyInFlight = <Uri, Future<Uint8List>>{};
      final muxInputs = List<HLSMuxSegmentInput?>.filled(segments.length, null);
      var completedSegments = 0;
      var completedBytes = 0;
      var nextIndex = 0;
      Object? firstError;
      StackTrace? firstStack;

      Future<void> worker() async {
        while (true) {
          if (firstError != null || token.isCancelled) return;
          if (nextIndex >= segments.length) return;
          final idx = nextIndex++;
          final segment = segments[idx];
          try {
            var rawData = await _fetchDataWithRetry(
              dio: dio,
              url: segment.uri,
              byteRange: segment.byteRange,
              stream: stream,
              token: token,
            );
            final key = segment.key;
            if (key != null &&
                key.method == HLSKeyMethod.aes128 &&
                key.uri != null) {
              final keyBytes = await _fetchKey(
                dio: dio,
                url: key.uri!,
                cache: keyCache,
                inFlight: keyInFlight,
                stream: stream,
                token: token,
              );
              final iv = key.resolvedIV(segment.sequenceNumber);
              rawData = await _decryptAES128CBC(
                data: rawData,
                key: keyBytes,
                iv: iv,
              );
            }
            token.throwIfCancelled();
            final paddedIdx = idx.toString().padLeft(6, '0');
            final segFile = File(
              '${segmentsDir.path}${Platform.pathSeparator}seg-$paddedIdx.bin',
            );
            await segFile.writeAsBytes(rawData, flush: true);
            muxInputs[idx] = HLSMuxSegmentInput(
              file: segFile,
              hasDiscontinuity: segment.hasDiscontinuity,
            );
            completedSegments += 1;
            completedBytes += rawData.length;
            final ratio = completedSegments / segments.length;
            onProgress(
              VideoDownloadProgress(
                phase: DownloadActivePhase.downloading,
                progress: (ratio * 0.92).clamp(0.0, 0.92),
                downloadedBytes: completedBytes,
              ),
            );
          } catch (error, stack) {
            firstError ??= error;
            firstStack ??= stack;
            if (!token.isCancelled) {
              token.dioCancelToken.cancel('segment failed');
            }
            return;
          }
        }
      }

      final workerCount = segments.length < _maxSegmentConcurrency
          ? segments.length
          : _maxSegmentConcurrency;
      await Future.wait(
        List<Future<void>>.generate(workerCount, (_) => worker()),
      );

      if (firstError != null) {
        Error.throwWithStackTrace(firstError!, firstStack!);
      }
      token.throwIfCancelled();

      final orderedInputs = muxInputs.whereType<HLSMuxSegmentInput>().toList(
        growable: false,
      );
      onProgress(
        VideoDownloadProgress(
          phase: DownloadActivePhase.remuxing,
          progress: 0.92,
          downloadedBytes: completedBytes,
          totalBytes: completedBytes,
        ),
      );

      final muxResult = await HLSTSMuxer.remux(
        initSegmentFile: initSegmentFile,
        segments: orderedInputs,
        outputDirectory: destinationDirectory,
        baseName: baseFileName,
        isCancelled: () => token.isCancelled,
        onOperationStarted: token.setActiveNativeOperation,
        onProgress: (fraction) {
          final combined = 0.92 + (fraction.clamp(0.0, 1.0) * 0.08);
          onProgress(
            VideoDownloadProgress(
              phase: DownloadActivePhase.remuxing,
              progress: combined,
              downloadedBytes: completedBytes,
              totalBytes: completedBytes,
            ),
          );
        },
      );

      final outputFile = muxResult.file;
      final ext = muxResult is HLSMuxMp4 ? 'mp4' : 'ts';
      final finalSize = await outputFile.length();
      return VideoDownloadOutput(
        file: outputFile,
        fileExtension: ext,
        fileSize: finalSize > 0 ? finalSize : completedBytes,
      );
    } finally {
      try {
        if (await segmentsDir.exists()) {
          await segmentsDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  Future<(List<HLSSegment>, HLSInitMap?)> _resolveMediaPlaylist({
    required String initialText,
    required Uri baseURL,
    required DownloadResolvedStream stream,
    required Dio dio,
    required int depth,
    required DownloadCancellationToken token,
  }) async {
    if (depth >= _maxMasterRedirects) {
      throw const DownloadError.invalidPlaylist('主播放列表重定向层级过深');
    }
    final parsed = HLSPlaylistParser.parse(text: initialText, baseURL: baseURL);
    return switch (parsed) {
      HLSMediaPlaylist(:final segments, :final initMap) => (segments, initMap),
      HLSMasterPlaylist(:final variants) => () async {
        final best = variants.reduce(
          (a, b) => b.bandwidth > a.bandwidth ? b : a,
        );
        final (variantData, finalURL) = await _fetchRawData(
          dio: dio,
          url: best.uri,
          byteRange: null,
          stream: stream,
          token: token,
        );
        return _resolveMediaPlaylist(
          initialText: _decodeText(variantData),
          baseURL: finalURL,
          stream: stream,
          dio: dio,
          depth: depth + 1,
          token: token,
        );
      }(),
    };
  }

  Future<Uint8List> _fetchKey({
    required Dio dio,
    required Uri url,
    required Map<Uri, Uint8List> cache,
    required Map<Uri, Future<Uint8List>> inFlight,
    required DownloadResolvedStream stream,
    required DownloadCancellationToken token,
  }) async {
    final cached = cache[url];
    if (cached != null) return cached;
    final existing = inFlight[url];
    if (existing != null) return existing;

    final future = () async {
      try {
        final keyData = await _fetchDataWithRetry(
          dio: dio,
          url: url,
          byteRange: null,
          stream: stream,
          token: token,
        );
        if (keyData.length != 16) {
          throw DownloadError.keyFetchFailed('密钥长度无效（${keyData.length} 字节）');
        }
        cache[url] = keyData;
        return keyData;
      } on DownloadCancelledException {
        rethrow;
      } on DownloadError catch (error) {
        throw DownloadError.keyFetchFailed(error.message);
      } finally {
        inFlight.remove(url);
      }
    }();
    inFlight[url] = future;
    return future;
  }

  Future<Uint8List> _fetchDataWithRetry({
    required Dio dio,
    required Uri url,
    required HLSByteRange? byteRange,
    required DownloadResolvedStream stream,
    required DownloadCancellationToken token,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt <= _maxSegmentRetries; attempt++) {
      token.throwIfCancelled();
      try {
        final (data, _) = await _fetchRawData(
          dio: dio,
          url: url,
          byteRange: byteRange,
          stream: stream,
          token: token,
        );
        return data;
      } on DownloadCancelledException {
        rethrow;
      } catch (error) {
        lastError = error;
        if (attempt < _maxSegmentRetries) {
          await Future<void>.delayed(
            Duration(milliseconds: 300 * (attempt + 1)),
          );
        }
      }
    }
    if (lastError is Exception) throw lastError;
    throw DownloadError.networkFailure(lastError?.toString() ?? '分片下载失败');
  }

  Future<(Uint8List, Uri)> _fetchRawData({
    required Dio dio,
    required Uri url,
    required HLSByteRange? byteRange,
    required DownloadResolvedStream stream,
    required DownloadCancellationToken token,
  }) async {
    token.throwIfCancelled();
    final rewritten = URLRewriteCenter.rewrite(url);
    final headers = _buildHeaders(originalURL: url, stream: stream);
    if (byteRange != null) {
      final start = byteRange.offset ?? 0;
      final end = start + byteRange.length - 1;
      headers['Range'] = 'bytes=$start-$end';
    }

    final Response<List<int>> response;
    try {
      response = await dio.getUri<List<int>>(
        rewritten,
        options: Options(headers: headers, responseType: ResponseType.bytes),
        cancelToken: token.dioCancelToken,
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || token.isCancelled) {
        throw const DownloadCancelledException();
      }
      throw DownloadError.networkFailure(error.message ?? error.toString());
    }

    final statusCode = response.statusCode ?? 0;
    if (statusCode < 200 || statusCode >= 300) {
      throw DownloadError.httpStatus(statusCode);
    }
    final raw = response.data;
    if (raw == null || raw.isEmpty) {
      throw const DownloadError.emptyResponse();
    }
    final data = raw is Uint8List ? raw : Uint8List.fromList(raw);
    final contentType = response.headers.value('content-type');
    if (_looksLikeHTMLResponse(contentType, data)) {
      throw const DownloadError.invalidHTMLResponse();
    }
    return (data, response.realUri);
  }

  Map<String, String> _buildHeaders({
    required Uri originalURL,
    required DownloadResolvedStream stream,
  }) {
    final headers = <String, String>{};
    var hasCookie = false;
    for (final entry in stream.headers.entries) {
      headers[entry.key] = entry.value;
      if (entry.key.toLowerCase() == 'cookie') {
        hasCookie = true;
      }
    }
    if (!hasCookie) {
      final cookieHeader = stream.cookieProvider?.call(originalURL);
      if (cookieHeader != null && cookieHeader.isNotEmpty) {
        headers['Cookie'] = cookieHeader;
      }
    }
    return headers;
  }

  static Future<Uint8List> _decryptAES128CBC({
    required Uint8List data,
    required Uint8List key,
    required Uint8List iv,
  }) async {
    if (key.length != 16 || iv.length != 16) {
      throw const DownloadError.decryptionFailed('密钥或 IV 长度无效');
    }
    if (data.isEmpty || data.length % 16 != 0) {
      throw const DownloadError.decryptionFailed('密文长度无效');
    }
    try {
      final secretBox = SecretBox(data, nonce: iv, mac: Mac.empty);
      final clearBytes = await _aes128Cbc.decrypt(
        secretBox,
        secretKey: SecretKey(key),
      );
      return Uint8List.fromList(clearBytes);
    } catch (error) {
      throw DownloadError.decryptionFailed(error.toString());
    }
  }

  static bool _looksLikeHTMLResponse(
    String? contentType,
    Uint8List leadingData,
  ) {
    if (contentType != null &&
        contentType.toLowerCase().contains('text/html')) {
      return true;
    }
    return _isHTML(leadingData);
  }

  static bool _isHTML(Uint8List data) {
    if (data.isEmpty) return false;
    final prefixCount = data.length < 128 ? data.length : 128;
    final lowered = _decodeText(data.sublist(0, prefixCount))
        .trim()
        .toLowerCase();
    return lowered.startsWith('<!doctype html') || lowered.startsWith('<html');
  }

  static int _parseContentLength(Headers headers) {
    final raw = headers.value(HttpHeaders.contentLengthHeader);
    return raw != null ? (int.tryParse(raw.trim()) ?? -1) : -1;
  }

  static String? _parseSuggestedFilename(Headers headers) {
    final disposition = headers.value('content-disposition');
    if (disposition == null || disposition.isEmpty) return null;
    final utf8Match = RegExp(r"filename\*\s*=\s*(?:UTF-8''|utf-8'')([^;]+)")
        .firstMatch(disposition);
    if (utf8Match != null) {
      final raw = utf8Match.group(1)?.trim();
      if (raw != null && raw.isNotEmpty) {
        try {
          return Uri.decodeComponent(raw);
        } catch (_) {
          return raw;
        }
      }
    }
    final plainMatch = RegExp(r'filename\s*=\s*"?([^";]+)"?')
        .firstMatch(disposition);
    return plainMatch?.group(1)?.trim();
  }

  static String _inferFileExtension({
    required Uri responseURL,
    required String? mimeType,
    required String? suggestedFilename,
  }) {
    const supported = <String>{'mp4', 'mov', 'mkv', 'flv', 'webm', 'ts', 'm4v'};
    if (suggestedFilename != null && suggestedFilename.contains('.')) {
      final ext = suggestedFilename.split('.').last.toLowerCase();
      if (supported.contains(ext)) return ext;
    }
    final path = responseURL.path;
    if (path.contains('.')) {
      final ext = path.split('.').last.toLowerCase();
      if (supported.contains(ext)) return ext;
    }
    final mime = mimeType?.toLowerCase();
    if (mime != null) {
      if (mime.contains('quicktime')) return 'mov';
      if (mime.contains('webm')) return 'webm';
      if (mime.contains('matroska')) return 'mkv';
      if (mime.contains('x-flv')) return 'flv';
      if (mime.contains('mp2t')) return 'ts';
    }
    return 'mp4';
  }

  static String _decodeText(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }

  static Future<void> _drainQuietly(ResponseBody? body) async {
    if (body == null) return;
    try {
      await body.stream.drain<void>();
    } catch (_) {}
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static Future<void> _moveReplacing(File source, File destination) async {
    await _deleteIfExists(destination);
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      await source.copy(destination.path);
      await _deleteIfExists(source);
    }
  }
}

final class _InitialProbeResult {
  final Uri finalURL;
  final String? mimeType;
  final String? suggestedFilename;
  final int expectedLength;
  final int bytesWritten;
  final bool isHLSPlaylist;

  const _InitialProbeResult({
    required this.finalURL,
    required this.mimeType,
    required this.suggestedFilename,
    required this.expectedLength,
    required this.bytesWritten,
    required this.isHLSPlaylist,
  });
}
