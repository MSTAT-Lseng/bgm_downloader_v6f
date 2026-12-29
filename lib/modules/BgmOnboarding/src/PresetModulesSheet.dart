// BgmOnboarding
// Dismissible entry point for the Sources tab, independent of first launch.

import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'OnboardingPreferences.dart';
import 'OnboardingPresetModulesPage.dart';
import 'PresetModuleClient.dart';
import 'PresetModuleModels.dart';

Future<T?> showModulesSheet<T>(
  BuildContext context, {
  required Widget child,
  required bool dismissible,
}) {
  const height = 0.94;
  return GlassModalSheet.show<T>(
    context: context,
    initialState: GlassSheetState.full,
    detents: const {GlassSheetDetent.large},
    fullSize: height,
    bottomBorderRadius: 0,
    surfaceStyle: GlassSurfaceStyle.solid,
    expandedColor: CupertinoColors.white,
    expandedDarkColor: CupertinoColors.black,
    isDismissible: dismissible,
    dismissible: dismissible,
    minDetentResistance: dismissible ? null : 0,
    showDragIndicator: dismissible,
    barrierLabel: dismissible ? '关闭' : '首次启动引导',
    dragIndicatorSemanticLabel: '拖动关闭',
    dragIndicatorSemanticHint: '向下滑动关闭',
    builder: (context) {
      final padding = MediaQuery.paddingOf(context);
      final topGap = MediaQuery.sizeOf(context).height * (1 - height);
      // The full sheet extends below the viewport by the system inset.
      // Ignore any further translation during drag-to-dismiss.
      final submerged =
          GlassModalSheetStateProvider.of(context)?.submergedBottom ?? 0.0;
      return Padding(
        padding: EdgeInsets.only(
          top: math.max(0, padding.top - topGap),
          bottom: math.min(submerged, padding.bottom),
        ),
        child: child,
      );
    },
  );
}

class PresetModulesSheet extends StatelessWidget {
  final OnboardingPreferences preferences;
  final PresetModuleClient? catalogClient;
  final InstalledPresetModulesProvider installedModulesProvider;
  final PresetModuleInstaller installModule;
  final VoidCallback? onDidInstallModules;

  const PresetModulesSheet({
    super.key,
    this.preferences = OnboardingPreferences.shared,
    this.catalogClient,
    required this.installedModulesProvider,
    required this.installModule,
    this.onDidInstallModules,
  });

  Future<void> show(BuildContext context) {
    return showModulesSheet<void>(context, child: this, dismissible: true);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 12, right: 12),
              child: CupertinoButton(
                minimumSize: const Size(64, 44),
                padding: EdgeInsets.zero,
                foregroundColor: CupertinoColors.systemBlue.resolveFrom(
                  context,
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('关闭', style: TextStyle(fontSize: 16)),
              ),
            ),
          ),
          Expanded(
            child: OnboardingPresetModulesPage(
              preferences: preferences,
              catalogClient: catalogClient,
              installedModulesProvider: installedModulesProvider,
              installModule: installModule,
              onDidInstallModules: onDidInstallModules,
            ),
          ),
        ],
      ),
    );
  }
}
