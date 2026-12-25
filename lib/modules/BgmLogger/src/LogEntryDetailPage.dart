// BgmLogger
// Detail screen showing complete metadata and full selectable text for a single
// log entry.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        MethodChannel,
        MissingPluginException,
        PlatformException;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, MaterialType, SelectableText;

import 'LogEntry.dart';
import 'LogEntryTile.dart';

/// Displays the full metadata and message body of a single [LogEntry] with copy
/// and share actions.
class LogEntryDetailPage extends StatefulWidget {
  static const String shareChannelName = 'm20.bgm.downloader.v5/share';

  final LogEntry entry;
  final Future<bool> Function(String text)? onShareText;

  const LogEntryDetailPage({super.key, required this.entry, this.onShareText});

  @override
  State<LogEntryDetailPage> createState() => _LogEntryDetailPageState();
}

class _LogEntryDetailPageState extends State<LogEntryDetailPage> {
  static const double _appBarToolbarHeight = 60.0;
  static const MethodChannel _shareChannel = MethodChannel(
    LogEntryDetailPage.shareChannelName,
  );

  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _handleCopy() async {
    await Clipboard.setData(ClipboardData(text: widget.entry.formattedDetail));
    if (!mounted) {
      return;
    }
    await GlassDialog.show<void>(
      context: context,
      title: '已复制到剪贴板',
      actions: <GlassDialogAction>[
        GlassDialogAction(
          label: '好',
          isPrimary: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Future<void> _handleShare() async {
    final detail = widget.entry.formattedDetail;
    bool shared = false;
    final customHandler = widget.onShareText;
    if (customHandler != null) {
      shared = await customHandler(detail);
    } else {
      try {
        shared =
            await _shareChannel.invokeMethod<bool>(
              'shareText',
              <String, String>{'text': detail, 'title': '分享日志'},
            ) ??
            false;
      } on MissingPluginException {
        shared = false;
      } on PlatformException {
        shared = false;
      }
    }

    if (!shared && mounted) {
      await GlassDialog.show<void>(
        context: context,
        title: '分享日志失败',
        message: '无法调起系统分享面板',
        actions: <GlassDialogAction>[
          GlassDialogAction(
            label: '好',
            isPrimary: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final backgroundColor = CupertinoColors.systemGroupedBackground.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final levelColor = entry.level.resolveBadgeColor(context);
    final mediaPadding = MediaQuery.paddingOf(context);

    return GlassScaffold(
      backgroundColor: backgroundColor,
      appBar: GlassAppBar(
        toolbarHeight: _appBarToolbarHeight,
        scrollController: _scrollController,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('日志详情'),
        actions: <Widget>[
          GlassIconButton(
            icon: const Icon(CupertinoIcons.doc_on_doc),
            semanticLabel: '复制日志',
            onPressed: () => unawaited(_handleCopy()),
          ),
          GlassIconButton(
            icon: const Icon(CupertinoIcons.share),
            semanticLabel: '分享日志',
            onPressed: () => unawaited(_handleShare()),
          ),
        ],
      ),
      body: Material(
        type: MaterialType.transparency,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: <Widget>[
            SliverToBoxAdapter(
              child: SizedBox(
                height: mediaPadding.top + _appBarToolbarHeight + 12.0,
              ),
            ),
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('基本信息'),
                children: <Widget>[
                  _MetadataRow(
                    title: '日志级别',
                    value: entry.level.displayName,
                    titleColor: secondaryLabel,
                    valueStyle: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: levelColor,
                    ),
                  ),
                  _MetadataRow(
                    title: '所属模块',
                    value: entry.module,
                    titleColor: secondaryLabel,
                    valueStyle: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 14,
                      color: labelColor,
                    ),
                  ),
                  _MetadataRow(
                    title: '记录时间',
                    value: entry.formattedTimestamp,
                    titleColor: secondaryLabel,
                    valueStyle: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 14,
                      color: labelColor,
                    ),
                  ),
                  _MetadataRow(
                    title: '文件位置',
                    value: entry.location,
                    titleColor: secondaryLabel,
                    valueStyle: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 14,
                      color: labelColor,
                    ),
                  ),
                  _MetadataRow(
                    title: '调用函数',
                    value: entry.function,
                    titleColor: secondaryLabel,
                    valueStyle: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 14,
                      color: labelColor,
                    ),
                  ),
                ],
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('日志内容（可长按选择）'),
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: SelectableText(
                      entry.message,
                      contextMenuBuilder: GlassEditMenu.adaptiveBuilder,
                      magnifierConfiguration:
                          GlassTextMagnifier.adaptiveConfiguration,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13.5,
                        height: 1.4,
                        color: labelColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(height: mediaPadding.bottom + 24.0),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetadataRow extends StatelessWidget {
  final String title;
  final String value;
  final Color titleColor;
  final TextStyle valueStyle;

  const _MetadataRow({
    required this.title,
    required this.value,
    required this.titleColor,
    required this.valueStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(title, style: TextStyle(fontSize: 13, color: titleColor)),
          const SizedBox(height: 3),
          Text(value, style: valueStyle),
        ],
      ),
    );
  }
}
