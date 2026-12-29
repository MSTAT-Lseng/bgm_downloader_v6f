// BgmOnboarding
// Mandatory first-launch sheet. Only explicit completion can pop its route.

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'BgmOnboarding.dart';
import 'OnboardingInfoPage.dart';
import 'OnboardingPreferences.dart';
import 'OnboardingPresetModulesPage.dart';
import 'PresetModuleClient.dart';
import 'PresetModuleModels.dart';
import 'PresetModulesSheet.dart';

class OnboardingPage extends StatefulWidget {
  final OnboardingPreferences preferences;
  final PresetModuleClient? catalogClient;
  final InstalledPresetModulesProvider installedModulesProvider;
  final PresetModuleInstaller installModule;
  final VoidCallback? onDidInstallModules;

  const OnboardingPage({
    super.key,
    this.preferences = OnboardingPreferences.shared,
    this.catalogClient,
    required this.installedModulesProvider,
    required this.installModule,
    this.onDidInstallModules,
  });

  Future<bool?> show(BuildContext context) {
    return showModulesSheet<bool>(context, child: this, dismissible: false);
  }

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _pager = PageController();
  int _page = 0;
  bool _finishing = false;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _goTo(int page) {
    _pager.animateToPage(
      page,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      await widget.preferences.markCompleted();
    } catch (error) {
      BgmOnboarding.logger.e('Failed to save onboarding state', error: error);
      if (!mounted) return;
      setState(() => _finishing = false);
      await GlassDialog.show<void>(
        context: context,
        title: '无法保存引导状态',
        message: '请稍后重试。',
        actions: [
          GlassDialogAction(
            label: '好',
            isPrimary: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
      return;
    }
    if (!mounted) return;
    BgmOnboarding.logger.i('Onboarding completed');
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: false,
      child: SafeArea(
        top: false,
        child: AbsorbPointer(
          absorbing: _finishing,
          child: Column(
            children: [
              _topBar(context),
              Expanded(
                child: PageView(
                  controller: _pager,
                  scrollBehavior: const CupertinoScrollBehavior(),
                  onPageChanged: (page) => setState(() => _page = page),
                  // Mount page three immediately to prefetch its catalog and
                  // keep the selection while navigating back to the welcome.
                  allowImplicitScrolling: true,
                  scrollCacheExtent: const ScrollCacheExtent.viewport(2),
                  children: [
                    OnboardingInfoPage.welcome(
                      actions: OnboardingActionBar(
                        primary: '下一步',
                        onPrimary: () => _goTo(1),
                      ),
                    ),
                    OnboardingInfoPage.proxy(
                      actions: OnboardingActionBar(
                        primary: '下一步',
                        onPrimary: () => _goTo(2),
                        secondary: '上一步',
                        onSecondary: () => _goTo(0),
                      ),
                    ),
                    OnboardingPresetModulesPage(
                      preferences: widget.preferences,
                      catalogClient: widget.catalogClient,
                      installedModulesProvider: widget.installedModulesProvider,
                      installModule: widget.installModule,
                      onDidInstallModules: widget.onDidInstallModules,
                      onFinishOnboarding: _finish,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final blue = CupertinoColors.systemBlue.resolveFrom(context);
    return SizedBox(
      height: 48,
      width: double.infinity,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_page > 0)
            Positioned(
              left: 12,
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                foregroundColor: blue,
                onPressed: () => _goTo(_page - 1),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Icon(CupertinoIcons.chevron_left, size: 16),
                    Text('上一步', style: TextStyle(fontSize: 16)),
                  ],
                ),
              ),
            ),
          Semantics(
            label: '第 ${_page + 1} 页，共 3 页',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                for (var index = 0; index < 3; index++)
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: index == _page
                          ? blue
                          : CupertinoColors.tertiaryLabel.resolveFrom(context),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
