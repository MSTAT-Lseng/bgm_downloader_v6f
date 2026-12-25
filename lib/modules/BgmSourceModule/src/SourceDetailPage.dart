// BgmSourceModule
// Inset-grouped detail screen for inspecting and maintaining an installed source.

import 'dart:async';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        MethodChannel,
        MissingPluginException,
        PlatformException;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../BgmSourceParser/BgmSourceParser.dart';
import 'BgmSourceModule.dart';
import 'SourceIconLoader.dart';
import 'SourceModuleModels.dart';
import 'SourceModuleStore.dart';
import 'SourceUpdateClient.dart';

/// Inset-grouped detail screen showing all 12 basic properties, three-stage
/// capability status, official website links, remote update checking, Cookie
/// verification entry, persistent storage cleanup, and module uninstallation.
class SourceDetailPage extends StatefulWidget {
  static const String externalUrlChannelName =
      'm20.bgm.downloader.v5/external_url';

  final InstalledSourceRecord record;
  final SourceModuleStore store;
  final SourceUpdateClient? updateClient;
  final SourceIconLoader? iconLoader;
  final ValueChanged<InstalledSourceRecord>? onDidUpdateRecord;
  final ValueChanged<String>? onDidUninstall;

  const SourceDetailPage({
    super.key,
    required this.record,
    required this.store,
    this.updateClient,
    this.iconLoader,
    this.onDidUpdateRecord,
    this.onDidUninstall,
  });

  @override
  State<SourceDetailPage> createState() => _SourceDetailPageState();
}

class _SourceDetailPageState extends State<SourceDetailPage> {
  static const double _appBarToolbarHeight = 60.0;
  static const MethodChannel _externalUrlChannel = MethodChannel(
    SourceDetailPage.externalUrlChannelName,
  );

  final ScrollController _scrollController = ScrollController();

  late InstalledSourceRecord _record;
  late SourceUpdateClient _updateClient;
  late SourceIconLoader _iconLoader;

  SourceStorageUsageSummary _storageSummary = const SourceStorageUsageSummary(
    keyCount: 0,
    cookieCount: 0,
  );
  Uint8List? _iconBytes;
  bool _isCheckingUpdate = false;

  @override
  void initState() {
    super.initState();
    _record = widget.record;
    _updateClient = widget.updateClient ?? SourceUpdateClient();
    _iconLoader = widget.iconLoader ?? SourceIconLoader.shared;
    _iconBytes = _iconLoader.cachedBytes(_record);
    unawaited(_refreshState());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _refreshState() async {
    try {
      final latest = await widget.store.sourceForPackageName(
        _record.packageName,
      );
      if (latest != null) {
        _record = latest;
      }
      _iconBytes ??= await _iconLoader.loadIcon(_record, widget.store);
      _storageSummary = await widget.store.storageUsage(_record.packageName);
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _refreshStorageUsage() async {
    try {
      final usage = await widget.store.storageUsage(_record.packageName);
      if (mounted) {
        setState(() => _storageSummary = usage);
      }
    } catch (_) {}
  }

  Future<void> _copyPackageName() async {
    await Clipboard.setData(ClipboardData(text: _record.packageName));
    if (!mounted) return;
    await _presentNotice(title: '已复制包名', message: _record.packageName);
  }

  Future<void> _handleEnabledChanged(bool next) async {
    final previous = _record.isEnabled;
    setState(() => _record.isEnabled = next);
    try {
      final updated = await widget.store.setEnabled(
        isEnabled: next,
        packageName: _record.packageName,
      );
      if (!mounted) return;
      setState(() => _record = updated);
      widget.onDidUpdateRecord?.call(updated);
    } catch (error) {
      if (!mounted) return;
      setState(() => _record.isEnabled = previous);
      await _presentNotice(title: '更新状态失败', message: error.toString());
    }
  }

  Future<void> _presentCookieVerification() async {
    try {
      final session = await widget.store.makeSession(_record.packageName);
      final challenge = session.makeCookieChallenge();
      if (!mounted) return;
      final succeeded = await showSourceCookieVerificationPage(
        context,
        session: session,
        challenge: challenge,
      );
      await _refreshStorageUsage();
      if (succeeded && mounted) {
        await _presentNotice(title: '验证已完成', message: 'Cookie 已保存至该搜索源的持久化存储。');
      }
    } catch (error) {
      BgmSourceModule.logger.e(
        "Failed to start cookie verification for '${_record.packageName}'",
        error: error,
      );
      if (mounted) {
        await _presentNotice(
          title: '无法启动 Cookie 验证',
          message: error.toString(),
        );
      }
    }
  }

  Future<void> _openExternalURL(Uri url) async {
    BgmSourceModule.logger.v('Opening external source URL: $url');
    var opened = false;
    try {
      opened =
          await _externalUrlChannel.invokeMethod<bool>(
            'openExternalUrl',
            <String, Object>{'url': url.toString()},
          ) ??
          false;
    } on MissingPluginException {
      opened = false;
    } on PlatformException {
      opened = false;
    }
    if (!opened && mounted) {
      BgmSourceModule.logger.e('Failed to open external source URL: $url');
      await _presentNotice(title: '无法打开链接', message: url.toString());
    }
  }

  Future<void> _performUpdateCheck() async {
    if (_isCheckingUpdate || _record.updateURL == null) return;
    setState(() => _isCheckingUpdate = true);
    final currentRecord = _record;
    try {
      final result = await _updateClient.checkForUpdate(currentRecord);
      if (!mounted) return;
      setState(() => _isCheckingUpdate = false);
      switch (result) {
        case SourceUpdateUpToDate(:final remoteVersionName):
          await _presentNotice(
            title: '已是最新版本',
            message:
                '当前版本 v${currentRecord.versionName}（远程版本 v$remoteVersionName）无需更新。',
          );
        case SourceUpdateIncompatibleParserVersion(
          :final remoteManifest,
          :final currentParserVersion,
        ):
          await _presentNotice(
            title: '发现新版本但解析器不兼容',
            message:
                '远程新版本 v${remoteManifest.versionName} 要求解析器版本范围 ${remoteManifest.compatibleParserVersion ?? ''}，当前应用内置引擎版本为 v$currentParserVersion，请先更新应用。',
          );
        case SourceUpdateAvailable(:final remoteManifest):
          await _promptApplyUpdate(remoteManifest);
      }
    } catch (error) {
      BgmSourceModule.logger.e(
        "Update check failed in detail view for '${currentRecord.packageName}'",
        error: error,
      );
      if (mounted) {
        setState(() => _isCheckingUpdate = false);
        await _presentNotice(title: '检查更新失败', message: error.toString());
      }
    }
  }

  Future<void> _promptApplyUpdate(
    SourceRemoteUpdateManifest remoteManifest,
  ) async {
    var message =
        '发现新版本 v${remoteManifest.versionName}（版本代码 ${remoteManifest.versionCode}）。';
    final changelog = remoteManifest.changelog;
    if (changelog != null && changelog.isNotEmpty) {
      message += '\n\n更新说明：\n$changelog';
    }
    await GlassDialog.show<void>(
      context: context,
      title: '发现可用更新',
      message: message,
      actions: <GlassDialogAction>[
        GlassDialogAction(
          label: '稍后',
          onPressed: () => Navigator.of(context).pop(),
        ),
        GlassDialogAction(
          label: '立即更新',
          isPrimary: true,
          onPressed: () {
            Navigator.of(context).pop();
            unawaited(_applyRemoteUpdate(remoteManifest));
          },
        ),
      ],
    );
  }

  Future<void> _applyRemoteUpdate(
    SourceRemoteUpdateManifest remoteManifest,
  ) async {
    setState(() => _isCheckingUpdate = true);
    final pkgName = _record.packageName;
    try {
      final outcome = await _updateClient.performUpdate(
        packageName: pkgName,
        remoteManifest: remoteManifest,
        store: widget.store,
      );
      _iconLoader.invalidate(pkgName);
      final updatedIcon = await _iconLoader.loadIcon(
        outcome.record,
        widget.store,
      );
      if (!mounted) return;
      setState(() {
        _record = outcome.record;
        _iconBytes = updatedIcon;
        _isCheckingUpdate = false;
      });
      widget.onDidUpdateRecord?.call(outcome.record);
      await _presentNotice(
        title: '更新成功',
        message:
            '搜索源“${outcome.record.name}”已更新至 v${outcome.record.versionName}。',
      );
    } catch (error) {
      BgmSourceModule.logger.e(
        "Remote update failed in detail view for '$pkgName'",
        error: error,
      );
      if (mounted) {
        setState(() => _isCheckingUpdate = false);
        await _presentNotice(title: '更新失败', message: error.toString());
      }
    }
  }

  Future<void> _confirmClearStorage() async {
    if (_storageSummary.isEmpty) return;
    await showGlassConfirmationDialog<void>(
      context: context,
      title: '清空持久化数据',
      message: '确定要清空“${_record.name}”保存的所有键值数据与 Cookie 吗？此操作不可撤销。',
      cancelLabel: '取消',
      actions: <GlassConfirmationDialogAction>[
        GlassConfirmationDialogAction(
          label: '清空数据',
          isDestructive: true,
          onPressed: () => unawaited(_performClearStorage()),
        ),
      ],
    );
  }

  Future<void> _performClearStorage() async {
    try {
      await widget.store.clearPersistentData(_record.packageName);
      if (!mounted) return;
      setState(
        () => _storageSummary = const SourceStorageUsageSummary(
          keyCount: 0,
          cookieCount: 0,
        ),
      );
      await _presentNotice(title: '已清空', message: '该搜索源的持久化存储与 Cookie 已清空。');
    } catch (error) {
      if (mounted) {
        await _presentNotice(title: '清空失败', message: error.toString());
      }
    }
  }

  Future<void> _confirmUninstall() async {
    await showGlassConfirmationDialog<void>(
      context: context,
      title: '卸载搜索源',
      message: '确定要卸载“${_record.name}”吗？卸载后将一并删除该模块压缩包及其保存的所有持久化数据与 Cookie。',
      cancelLabel: '取消',
      actions: <GlassConfirmationDialogAction>[
        GlassConfirmationDialogAction(
          label: '卸载',
          isDestructive: true,
          onPressed: () => unawaited(_performUninstall()),
        ),
      ],
    );
  }

  Future<void> _performUninstall() async {
    final pkgName = _record.packageName;
    try {
      await widget.store.uninstall(pkgName);
      _iconLoader.invalidate(pkgName);
      if (!mounted) return;
      widget.onDidUninstall?.call(pkgName);
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        await _presentNotice(title: '卸载失败', message: error.toString());
      }
    }
  }

  Future<void> _presentNotice({
    required String title,
    required String message,
  }) async {
    if (!mounted) return;
    await GlassDialog.show<void>(
      context: context,
      title: title,
      message: message,
      actions: <GlassDialogAction>[
        GlassDialogAction(
          label: '好',
          isPrimary: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = CupertinoColors.systemGroupedBackground.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);
    final systemBlue = CupertinoColors.systemBlue.resolveFrom(context);
    final systemGreen = CupertinoColors.systemGreen.resolveFrom(context);
    final systemOrange = CupertinoColors.systemOrange.resolveFrom(context);
    final systemRed = CupertinoColors.systemRed.resolveFrom(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final caps = _record.capabilities;
    final isSigned = _record.signatureMode != SourceSignatureMode.unsigned;
    final hasUpdateURL = _record.updateURL != null;
    final intro = _record.description.trim();

    return GlassScaffold(
      backgroundColor: bgColor,
      appBar: GlassAppBar(
        toolbarHeight: _appBarToolbarHeight,
        scrollController: _scrollController,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(_record.name, maxLines: 1, overflow: TextOverflow.ellipsis),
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
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 48,
                            height: 48,
                            child: ColoredBox(
                              color: CupertinoColors.secondarySystemBackground
                                  .resolveFrom(context),
                              child: _iconBytes != null
                                  ? Image.memory(
                                      _iconBytes!,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                    )
                                  : Center(
                                      child: Icon(
                                        CupertinoIcons.cube_box_fill,
                                        size: 24,
                                        color: systemBlue,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                _record.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w600,
                                  color: labelColor,
                                ),
                              ),
                              if (intro.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 4),
                                Text(
                                  intro,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: secondaryLabel,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  _kvRow(
                    label: '包名',
                    value: _record.packageName,
                    labelColor: labelColor,
                    valueColor: secondaryLabel,
                    onTap: () => unawaited(_copyPackageName()),
                  ),
                  _kvRow(
                    label: '开发者',
                    value: _record.developer,
                    labelColor: labelColor,
                    valueColor: secondaryLabel,
                  ),
                  _kvRow(
                    label: '模块版本',
                    value: _record.versionName,
                    labelColor: labelColor,
                    valueColor: secondaryLabel,
                  ),
                  _kvRow(
                    label: '兼容解析器版本',
                    value: _record.compatibleParserVersion,
                    labelColor: labelColor,
                    valueColor: _record.isCompatible()
                        ? secondaryLabel
                        : systemRed,
                  ),
                  _kvRow(
                    label: '签名信息',
                    value: _record.signatureMode.displayName,
                    labelColor: labelColor,
                    valueColor: secondaryLabel,
                    trailingIcon: isSigned
                        ? Icon(
                            CupertinoIcons.checkmark_shield,
                            size: 20,
                            color: systemGreen,
                          )
                        : Icon(
                            CupertinoIcons.xmark,
                            size: 18,
                            color: systemRed,
                          ),
                  ),
                  GlassListTile(
                    title: Text(
                      '启用此搜索源',
                      style: TextStyle(fontSize: 16, color: labelColor),
                    ),
                    trailing: GlassSwitch(
                      value: _record.isEnabled,
                      onChanged: (v) => unawaited(_handleEnabledChanged(v)),
                    ),
                  ),
                ],
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('功能支持'),
                children: <Widget>[
                  _capabilityRow(
                    title: '原生搜索',
                    supported: caps.supportsNativeSearch,
                    labelColor: labelColor,
                    yesColor: systemGreen,
                    noColor: secondaryLabel,
                  ),
                  _capabilityRow(
                    title: '需要 Cookie 验证',
                    supported:
                        caps.supportsNativeSearch &&
                        caps.requiresCookieVerification,
                    labelColor: labelColor,
                    yesColor: systemGreen,
                    noColor: secondaryLabel,
                  ),
                  if (caps.requiresCookieVerification)
                    GlassListTile(
                      leading: Icon(
                        CupertinoIcons.checkmark_shield,
                        color: systemBlue,
                      ),
                      title: Text(
                        '前往 Cookie 安全验证',
                        style: TextStyle(fontSize: 16, color: systemBlue),
                      ),
                      trailing: GlassListTile.chevron,
                      onTap: () => unawaited(_presentCookieVerification()),
                    ),
                  _capabilityRow(
                    title: '原生选集',
                    supported:
                        caps.supportsNativeSearch &&
                        caps.supportsNativeEpisodes,
                    labelColor: labelColor,
                    yesColor: systemGreen,
                    noColor: secondaryLabel,
                  ),
                  _capabilityRow(
                    title: '原生视频解析',
                    supported:
                        caps.supportsNativeSearch &&
                        caps.supportsNativeEpisodes &&
                        caps.supportsNativeVideo,
                    labelColor: labelColor,
                    yesColor: systemGreen,
                    noColor: secondaryLabel,
                  ),
                ],
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('网站与更新'),
                children: <Widget>[
                  _linkRow(
                    title: '搜索源官方网站',
                    icon: CupertinoIcons.compass,
                    url: _record.homepageURL,
                    labelColor: labelColor,
                    secondaryLabel: secondaryLabel,
                    tertiaryLabel: tertiaryLabel,
                    accentColor: systemBlue,
                  ),
                  _linkRow(
                    title: '开发者官方网站',
                    icon: CupertinoIcons.person_crop_circle,
                    url: _record.developerURL,
                    labelColor: labelColor,
                    secondaryLabel: secondaryLabel,
                    tertiaryLabel: tertiaryLabel,
                    accentColor: systemBlue,
                  ),
                  _kvRow(
                    label: '检测更新 URL',
                    value: hasUpdateURL ? '已配置' : '未配置',
                    labelColor: labelColor,
                    valueColor: secondaryLabel,
                    trailingIcon: hasUpdateURL
                        ? Icon(
                            CupertinoIcons.checkmark,
                            size: 18,
                            color: systemGreen,
                          )
                        : Icon(
                            CupertinoIcons.xmark,
                            size: 18,
                            color: systemRed,
                          ),
                  ),
                  GlassListTile(
                    leading: Icon(
                      CupertinoIcons.arrow_2_circlepath,
                      color: (hasUpdateURL && !_isCheckingUpdate)
                          ? systemBlue
                          : secondaryLabel,
                    ),
                    title: Text(
                      _isCheckingUpdate ? '正在检查更新…' : '检查更新',
                      style: TextStyle(
                        fontSize: 16,
                        color: (hasUpdateURL && !_isCheckingUpdate)
                            ? systemBlue
                            : secondaryLabel,
                      ),
                    ),
                    trailing: _isCheckingUpdate
                        ? const CupertinoActivityIndicator()
                        : null,
                    onTap: (hasUpdateURL && !_isCheckingUpdate)
                        ? () => unawaited(_performUpdateCheck())
                        : null,
                  ),
                ],
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverToBoxAdapter(
              child: GlassGroupedSection(
                surfaceStyle: GlassSurfaceStyle.solid,
                header: const Text('存储与维护'),
                children: <Widget>[
                  GlassListTile(
                    title: Text(
                      '持久化存储占用',
                      style: TextStyle(fontSize: 16, color: labelColor),
                    ),
                    subtitle: Text(
                      _storageSummary.displayText,
                      style: TextStyle(fontSize: 14, color: secondaryLabel),
                    ),
                  ),
                  GlassListTile(
                    leading: Icon(
                      CupertinoIcons.trash_slash,
                      color: _storageSummary.isEmpty
                          ? secondaryLabel
                          : systemOrange,
                    ),
                    title: Text(
                      '清空持久化数据与 Cookie',
                      style: TextStyle(
                        fontSize: 16,
                        color: _storageSummary.isEmpty
                            ? secondaryLabel
                            : systemOrange,
                      ),
                    ),
                    onTap: _storageSummary.isEmpty
                        ? null
                        : () => unawaited(_confirmClearStorage()),
                  ),
                  GlassListTile(
                    leading: Icon(CupertinoIcons.trash, color: systemRed),
                    title: Text(
                      '卸载此搜索源',
                      style: TextStyle(fontSize: 16, color: systemRed),
                    ),
                    onTap: () => unawaited(_confirmUninstall()),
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

  Widget _kvRow({
    required String label,
    required String value,
    required Color labelColor,
    required Color valueColor,
    Widget? trailingIcon,
    VoidCallback? onTap,
  }) {
    return GlassListTile(
      title: Row(
        children: <Widget>[
          Text(label, style: TextStyle(fontSize: 16, color: labelColor)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15.5, color: valueColor),
            ),
          ),
        ],
      ),
      trailing: trailingIcon,
      onTap: onTap,
    );
  }

  Widget _capabilityRow({
    required String title,
    required bool supported,
    required Color labelColor,
    required Color yesColor,
    required Color noColor,
  }) {
    return GlassListTile(
      title: Text(title, style: TextStyle(fontSize: 16, color: labelColor)),
      trailing: Icon(
        supported ? CupertinoIcons.checkmark : CupertinoIcons.xmark,
        size: 18,
        color: supported ? yesColor : noColor,
      ),
    );
  }

  Widget _linkRow({
    required String title,
    required IconData icon,
    required Uri? url,
    required Color labelColor,
    required Color secondaryLabel,
    required Color tertiaryLabel,
    required Color accentColor,
  }) {
    return GlassListTile(
      leading: Icon(icon, color: url != null ? accentColor : secondaryLabel),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 16,
          color: url != null ? labelColor : secondaryLabel,
        ),
      ),
      subtitle: Text(
        url != null ? url.toString() : '未提供',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13.5,
          color: url != null ? secondaryLabel : tertiaryLabel,
        ),
      ),
      trailing: url != null ? GlassListTile.chevron : null,
      onTap: url != null ? () => unawaited(_openExternalURL(url)) : null,
    );
  }
}
