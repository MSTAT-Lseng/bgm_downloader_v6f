// BgmImportExport
// Coordinator driving export (share sheet) and import (file picker) from a host screen.

import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'BgmImportExport.dart';
import 'ImportExportError.dart';
import 'ImportExportModels.dart';
import 'ImportExportService.dart';

/// Hosts the import/export flow on top of [ImportExportService].
///
/// The coordinator owns Android's share sheet and document picker integration,
/// while the settings module only receives callbacks from the app layer.
class ImportExportCoordinator {
  static const String shareChannelName = 'm20.bgm.downloader.v5/share';
  static const String filePickerChannelName =
      'm20.bgm.downloader.v5/file_picker';

  static const MethodChannel _shareChannel = MethodChannel(shareChannelName);
  static const MethodChannel _filePickerChannel = MethodChannel(
    filePickerChannelName,
  );

  final ImportExportService _service;
  final void Function(ImportExportResult result)? onImportFinished;

  bool _isBusy = false;
  Future<void>? _busyDialogFuture;

  ImportExportCoordinator({ImportExportService? service, this.onImportFinished})
    : _service = service ?? ImportExportService();

  /// Exports all supported app data and opens Android's share sheet.
  Future<void> exportArchive(BuildContext context) async {
    if (!await _beginOperation(context, '正在导出数据…')) return;
    String? alertMessage;
    try {
      final archive = await _service.exportArchive();
      final shared = await _shareFile(archive);
      if (!shared) {
        alertMessage = '无法调起系统分享面板。';
      }
    } catch (error, stackTrace) {
      BgmImportExport.logger.e(
        'Export failed from Settings',
        error: error,
        stackTrace: stackTrace,
      );
      alertMessage = _errorMessage(error);
    } finally {
      await _endOperation();
    }
    if (alertMessage != null && context.mounted) {
      await _presentAlert(context, title: '导出失败', message: alertMessage);
    }
  }

  /// Opens Android's document picker and imports the selected payload.
  Future<void> importArchive(BuildContext context) async {
    if (_isBusy || !context.mounted) return;

    String? pickedPath;
    try {
      pickedPath = await _filePickerChannel.invokeMethod<String>(
        'pickZipFile',
        {'allowJson': true},
      );
    } on MissingPluginException {
      if (!context.mounted) return;
      await _presentAlert(
        context,
        title: '无法打开文件选择器',
        message: '当前平台不支持本地文件选择。',
      );
      return;
    } on PlatformException catch (error) {
      if (!context.mounted) return;
      await _presentAlert(
        context,
        title: '选择文件失败',
        message: error.message ?? error.code,
      );
      return;
    }

    if (pickedPath == null || pickedPath.isEmpty || !context.mounted) return;
    final pickedFile = File(pickedPath);
    if (!await _beginOperation(context, '正在导入数据…')) return;
    ImportExportResult? importedResult;
    String? alertTitle;
    String? alertMessage;
    try {
      importedResult = await _service.importPayload(from: pickedFile);
      alertTitle = importedResult.hasFailures ? '部分内容导入失败' : '导入完成';
      alertMessage = importedResult.summaryMessage;
    } catch (error, stackTrace) {
      BgmImportExport.logger.e(
        'Import failed from Settings (${pickedFile.path})',
        error: error,
        stackTrace: stackTrace,
      );
      alertTitle = '导入失败';
      alertMessage = _errorMessage(error);
    } finally {
      try {
        if (await pickedFile.exists()) await pickedFile.delete();
      } catch (error, stackTrace) {
        BgmImportExport.logger.w(
          'Failed to remove temporary picked import file',
          error: error,
          stackTrace: stackTrace,
        );
      }
      await _endOperation();
    }
    if (importedResult != null) onImportFinished?.call(importedResult);
    if (context.mounted) {
      await _presentAlert(context, title: alertTitle, message: alertMessage);
    }
  }

  Future<bool> _beginOperation(BuildContext context, String message) async {
    if (_isBusy || !context.mounted) return false;
    _isBusy = true;
    _lastNavigator = Navigator.of(context, rootNavigator: true);
    final dialogFuture = GlassDialog.show<void>(
      context: context,
      title: message,
      content: const Padding(
        padding: EdgeInsets.only(top: 8),
        child: CupertinoActivityIndicator(),
      ),
      actions: const <GlassDialogAction>[
        GlassDialogAction(label: '请稍候', onPressed: null),
      ],
    );
    _busyDialogFuture = dialogFuture;
    // Let the modal route enter the navigator before the operation starts.
    await Future<void>.delayed(Duration.zero);
    unawaited(dialogFuture);
    return true;
  }

  Future<void> _endOperation() async {
    if (!_isBusy) return;
    final dialogFuture = _busyDialogFuture;
    final navigator = _lastNavigator;
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
    }
    if (dialogFuture != null) await dialogFuture;
    _busyDialogFuture = null;
    _lastNavigator = null;
    _isBusy = false;
  }

  NavigatorState? _lastNavigator;

  Future<bool> _shareFile(File file) async {
    try {
      return await _shareChannel.invokeMethod<bool>(
            'shareFile',
            <String, String>{
              'path': file.path,
              'mimeType': 'application/zip',
              'title': '导出数据',
            },
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> _presentAlert(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    if (!context.mounted) return Future<void>.value();
    final navigator = Navigator.of(context, rootNavigator: true);
    return GlassDialog.show<void>(
      context: context,
      title: title,
      message: message,
      actions: <GlassDialogAction>[
        GlassDialogAction(
          label: '好',
          isPrimary: true,
          onPressed: () => navigator.pop(),
        ),
      ],
    );
  }

  static String _errorMessage(Object error) {
    if (error is ImportExportError) return error.errorDescription;
    return error.toString();
  }
}
