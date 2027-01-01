// BgmDownload
// Android MediaStore gallery save, SAF document save, and FileProvider sharing helpers.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'BgmDownload.dart';
import 'DownloadError.dart';
import 'DownloadModels.dart';
import 'HLSTSMuxer.dart';
import 'VideoStreamDownloader.dart';

enum PhotoVideoSaveStage { remuxing, saving }

final class PhotoVideoSaveProgress {
  final PhotoVideoSaveStage stage;
  final int percent;

  const PhotoVideoSaveProgress({required this.stage, required this.percent});
}

class PhotoVideoSavePermissionDeniedException implements Exception {
  const PhotoVideoSavePermissionDeniedException();

  @override
  String toString() => '没有相册存储权限。';
}

abstract final class PhotoVideoSaver {
  static const MethodChannel _filePickerChannel = MethodChannel(
    'm20.bgm.downloader.v5/file_picker',
  );
  static const MethodChannel _shareChannel = MethodChannel(
    'm20.bgm.downloader.v5/share',
  );

  /// Saves [source] to the device gallery without modifying the original file.
  /// Compatible MP4 files are inserted directly; transport streams are losslessly
  /// remuxed into a temporary MP4 copy first.
  static Future<void> save(
    File source, {
    required String displayName,
    required void Function(PhotoVideoSaveProgress progress) onProgress,
    DownloadCancellationToken? cancellationToken,
  }) async {
    final streamInfo = await HLSTSMuxer.probeTransportStream(source);
    final operationId = generateDownloadTaskId();
    cancellationToken?.setActiveNativeOperation(operationId);

    HLSTSMuxer.registerProgressHandler(operationId, (stage, percent) {
      final mapped = stage == 'saving'
          ? PhotoVideoSaveStage.saving
          : PhotoVideoSaveStage.remuxing;
      onProgress(
        PhotoVideoSaveProgress(stage: mapped, percent: percent.clamp(0, 100)),
      );
    });

    try {
      await HLSTSMuxer.mediaChannel.invokeMethod<bool>('saveVideoToGallery', {
        'sourcePath': source.path,
        'displayName': displayName,
        'isTransportStream': streamInfo != null,
        'syncOffset': streamInfo?.syncOffset ?? 0,
        'packetStride': streamInfo?.packetStride ?? HLSTSMuxer.tsPacketSize,
        'operationId': operationId,
      });
    } on PlatformException catch (error) {
      if (error.code == 'PERMISSION_DENIED') {
        throw const PhotoVideoSavePermissionDeniedException();
      }
      if (error.code == 'CANCELLED') {
        throw const DownloadCancelledException();
      }
      throw DownloadError.muxingFailed(error.message ?? error.code);
    } on MissingPluginException {
      throw const DownloadError.muxingFailed('当前平台不支持保存到相册');
    } finally {
      HLSTSMuxer.unregisterProgressHandler(operationId);
      cancellationToken?.setActiveNativeOperation(null);
    }
  }

  /// Opens the app's system settings screen so the user can grant storage access.
  static Future<bool> openAppSettings() async {
    try {
      return await HLSTSMuxer.mediaChannel.invokeMethod<bool>(
            'openAppSettings',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Opens Android's Storage Access Framework save picker and copies [source].
  /// Returns `true` when saved, `false` when cancelled by the user.
  static Future<bool> saveToSystemFiles(
    File source, {
    required String fileName,
    required String mimeType,
  }) async {
    try {
      return await _filePickerChannel.invokeMethod<bool>('saveFile', {
            'sourcePath': source.path,
            'fileName': fileName,
            'mimeType': mimeType,
          }) ??
          false;
    } on MissingPluginException {
      throw const DownloadError.fileOperationFailed('当前平台不支持保存到系统文件');
    } on PlatformException catch (error) {
      throw DownloadError.fileOperationFailed(error.message ?? error.code);
    }
  }

  /// Creates a friendly-named temporary hardlink/copy of [source] and invokes
  /// Android's share sheet via the existing `FileProvider` channel.
  static Future<bool> shareVideo(
    File source, {
    required String friendlyFileName,
    required String mimeType,
  }) async {
    final shareFile = await _prepareFriendlyShareFile(source, friendlyFileName);
    try {
      return await _shareChannel.invokeMethod<bool>('shareFile', {
            'path': shareFile.path,
            'mimeType': mimeType,
            'title': '分享视频',
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<File> _prepareFriendlyShareFile(
    File source,
    String fileName,
  ) async {
    Directory baseTemp;
    try {
      baseTemp = await getTemporaryDirectory();
    } catch (_) {
      baseTemp = Directory.systemTemp;
    }
    final shareDir = Directory(
      '${baseTemp.path}${Platform.pathSeparator}BgmDownloadShare',
    );
    try {
      if (await shareDir.exists()) {
        await shareDir.delete(recursive: true);
      }
    } catch (_) {}
    await shareDir.create(recursive: true);

    final target = File('${shareDir.path}${Platform.pathSeparator}$fileName');
    // Copy into cacheDir/BgmDownloadShare because FileProvider rejects symlinks
    // pointing across storage roots on modern Android versions.
    try {
      return await source.copy(target.path);
    } catch (error) {
      BgmDownload.logger.e(
        'Failed to stage video copy for sharing',
        error: error,
      );
      try {
        if (await target.exists()) await target.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static String friendlyFileNameFor(DownloadTaskRecord task, File sourceFile) {
    final path = sourceFile.path;
    final lastDot = path.lastIndexOf('.');
    final lastSep = path.lastIndexOf(Platform.pathSeparator);
    final rawExt = (lastDot > lastSep && lastDot < path.length - 1)
        ? path.substring(lastDot + 1)
        : 'mp4';
    final ext = rawExt.isEmpty ? 'mp4' : rawExt;
    final safeSeries = sanitizeFileName(task.seriesTitle);
    final safeEpisode = sanitizeFileName(task.episodeTitle);
    if (safeSeries.isNotEmpty && safeEpisode.isNotEmpty) {
      return '$safeSeries - $safeEpisode.$ext';
    }
    if (safeEpisode.isNotEmpty) return '$safeEpisode.$ext';
    if (safeSeries.isNotEmpty) return '$safeSeries.$ext';
    return '${task.id}.$ext';
  }

  static String sanitizeFileName(String raw) {
    final replaced = raw.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_');
    return replaced.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  }

  static String mimeTypeForExtension(String fileNameOrPath) {
    final dot = fileNameOrPath.lastIndexOf('.');
    final ext = dot >= 0 && dot < fileNameOrPath.length - 1
        ? fileNameOrPath.substring(dot + 1).toLowerCase()
        : 'mp4';
    return switch (ext) {
      'mp4' || 'm4v' => 'video/mp4',
      'mov' => 'video/quicktime',
      'webm' => 'video/webm',
      'mkv' => 'video/x-matroska',
      'flv' => 'video/x-flv',
      'ts' || 'm2ts' || 'mts' || 'm2t' || 'mp2t' => 'video/mp2t',
      _ => 'video/*',
    };
  }
}
