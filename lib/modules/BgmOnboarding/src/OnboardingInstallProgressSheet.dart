// BgmOnboarding
// Non-dismissible progress popup for a single sequential installation batch.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show LinearProgressIndicator;

import 'BgmOnboarding.dart';
import 'OnboardingInfoPage.dart';
import 'PresetModuleModels.dart';

class OnboardingInstallProgressSheet extends StatefulWidget {
  final List<PresetModuleItem> modules;
  final PresetModuleInstaller installer;
  final VoidCallback? onAnyInstalled;
  final bool standalone;

  const OnboardingInstallProgressSheet({
    super.key,
    required this.modules,
    required this.installer,
    required this.standalone,
    this.onAnyInstalled,
  });

  /// True finishes the enclosing flow. False returns to module selection.
  Future<bool?> show(BuildContext context) {
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x73000000),
      pageBuilder: (_, _, _) => this,
    );
  }

  @override
  State<OnboardingInstallProgressSheet> createState() => _ProgressState();
}

class _ProgressState extends State<OnboardingInstallProgressSheet> {
  int _completed = 0;
  final _failures = <String>[];

  @override
  void initState() {
    super.initState();
    unawaited(_install());
  }

  Future<void> _install() async {
    for (final item in widget.modules) {
      try {
        await widget.installer(item);
        BgmOnboarding.logger.i(
          'Installed preset module ${item.package} v${item.versionName}',
        );
      } catch (error) {
        BgmOnboarding.logger.e(
          'Failed to install ${item.package}',
          error: error,
        );
        _failures.add('• ${item.name}：$error');
      }
      if (!mounted) return;
      setState(() => _completed++);
    }
    if (_completed > _failures.length) widget.onAnyInstalled?.call();
  }

  void _close(bool finish) {
    if (ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(finish);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.modules.length;
    final done = _completed == total;
    final failed = _failures.length;
    final success = _completed - failed;
    final blue = CupertinoColors.systemBlue.resolveFrom(context);
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    final (title, detail) = switch ((done, failed, success)) {
      (false, _, _) => (
        '正在安装推荐模块',
        '正在下载并安装：${widget.modules[_completed].name}',
      ),
      (true, 0, _) => ('安装完成', '已成功安装 $success 个推荐模块。'),
      (true, _, 0) => ('安装失败', '共 $failed 个模块安装失败，请检查网络或代理设置。'),
      _ => ('部分模块安装失败', '成功安装 $success 个，失败 $failed 个。'),
    };
    final finishLabel = failed == 0
        ? (widget.standalone ? '完成' : '开始使用')
        : (widget.standalone ? '关闭' : '完成进入');

    return PopScope<bool>(
      canPop: false,
      child: SafeArea(
        minimum: const EdgeInsets.all(24),
        child: Center(
          child: SingleChildScrollView(
            child: GlassContainer.card(
              width: 340,
              padding: EdgeInsets.zero,
              surfaceStyle: GlassSurfaceStyle.solid,
              shape: const LiquidRoundedSuperellipse(borderRadius: 18),
              color: CupertinoColors.secondarySystemGroupedBackground
                  .resolveFrom(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
                    child: Column(
                      spacing: 10,
                      children: [
                        if (!done)
                          const CupertinoActivityIndicator(radius: 16)
                        else
                          Icon(
                            failed == 0
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.exclamationmark_triangle_fill,
                            size: 42,
                            color:
                                (failed == 0
                                        ? CupertinoColors.systemGreen
                                        : success > 0
                                        ? CupertinoColors.systemOrange
                                        : CupertinoColors.systemRed)
                                    .resolveFrom(context),
                          ),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.label.resolveFrom(context),
                            ),
                          ),
                        ),
                        Text(
                          detail,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 15, color: secondary),
                        ),
                        TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            begin: 0,
                            end: _completed / total,
                          ),
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          builder: (context, progress, _) =>
                              LinearProgressIndicator(
                                value: progress,
                                color: blue,
                                backgroundColor: CupertinoColors
                                    .tertiarySystemFill
                                    .resolveFrom(context),
                                borderRadius: BorderRadius.circular(2),
                              ),
                        ),
                        Text(
                          '$_completed / $total',
                          style: TextStyle(fontSize: 13, color: secondary),
                        ),
                        if (done && failed > 0)
                          Container(
                            constraints: const BoxConstraints(maxHeight: 140),
                            width: double.infinity,
                            decoration: BoxDecoration(
                              color: CupertinoColors
                                  .tertiarySystemGroupedBackground
                                  .resolveFrom(context),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: SingleChildScrollView(
                              primary: false,
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                _failures.join('\n'),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: secondary,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (done)
                    OnboardingActionBar(
                      primary: finishLabel,
                      onPrimary: () => _close(true),
                      secondary: failed > 0 ? '返回重选' : null,
                      onSecondary: () => _close(false),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
