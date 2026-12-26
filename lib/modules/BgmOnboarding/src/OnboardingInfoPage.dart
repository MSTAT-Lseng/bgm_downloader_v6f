// BgmOnboarding
// Scrollable feature and network notices.

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

typedef _Highlight = ({
  IconData icon,
  CupertinoDynamicColor color,
  String title,
  String detail,
});

class OnboardingInfoPage extends StatelessWidget {
  final OnboardingHeader header;
  final List<_Highlight> _highlights;
  final Widget actions;

  const OnboardingInfoPage.welcome({super.key, required this.actions})
    : header = const OnboardingHeader(
        image: 'welcome_smile',
        title: '欢迎使用番剧下载',
        subtitle: '番剧下载是一个集合了多个网站的一站式看番软件，为你提供以下服务：',
      ),
      _highlights = const [
        (
          icon: CupertinoIcons.calendar,
          color: CupertinoColors.systemBlue,
          title: '番剧日历',
          detail: '查看正在放映的动漫与每周播出安排',
        ),
        (
          icon: CupertinoIcons.star_fill,
          color: CupertinoColors.systemOrange,
          title: '收藏管理',
          detail: '添加和管理番剧收藏，记录评分与观看状态',
        ),
        (
          icon: CupertinoIcons.globe,
          color: CupertinoColors.systemGreen,
          title: '搜索源',
          detail: '添加、删除或制作搜索源，将网站快速变成模块',
        ),
      ];

  const OnboardingInfoPage.proxy({super.key, required this.actions})
    : header = const OnboardingHeader(
        image: 'welcome_proxy',
        title: '使用网络代理',
        subtitle: '为确保各项功能正常使用，请留意以下网络环境提示：',
      ),
      _highlights = const [
        (
          icon: CupertinoIcons.wifi,
          color: CupertinoColors.systemBlue,
          title: '部分功能需代理访问',
          detail: '由于部分功能在国内因网络原因不可用，你可能需要使用科学上网方式访问',
        ),
        (
          icon: CupertinoIcons.arrow_2_circlepath,
          color: CupertinoColors.systemOrange,
          title: '按需切回国内网络',
          detail: '某些动漫网站仅允许中国大陆用户访问，遇到限制时请切换回国内网络环境',
        ),
        (
          icon: CupertinoIcons.info_circle,
          color: CupertinoColors.secondaryLabel,
          title: '代理配置说明',
          detail: '本软件暂不提供代理工具或配置教程，请自行准备并管理网络环境',
        ),
      ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ScrollConfiguration(
            behavior: const CupertinoScrollBehavior(),
            child: SingleChildScrollView(
              primary: false,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const SizedBox(height: 12),
                  for (final item in _highlights) ...[
                    const SizedBox(height: 12),
                    _highlightCard(context, item),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions,
      ],
    );
  }

  Widget _highlightCard(BuildContext context, _Highlight item) {
    final tint = item.color.resolveFrom(context);
    return GlassContainer.card(
      surfaceStyle: GlassSurfaceStyle.solid,
      color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
      shape: const LiquidRoundedSuperellipse(borderRadius: 14),
      padding: const EdgeInsets.all(14),
      child: Row(
        spacing: 14,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(item.icon, size: 20, color: tint),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: CupertinoColors.label.resolveFrom(context),
                  ),
                ),
                Text(
                  item.detail,
                  style: TextStyle(
                    fontSize: 15,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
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

class OnboardingHeader extends StatelessWidget {
  final String image;
  final String title;
  final String subtitle;
  final bool compact;

  const OnboardingHeader({
    super.key,
    required this.image,
    required this.title,
    required this.subtitle,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Image.asset(
          'lib/modules/BgmOnboarding/resources/$image.png',
          height: compact ? 112 : 196,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
        SizedBox(height: compact ? 8 : 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: CupertinoColors.label.resolveFrom(context),
          ),
        ),
        SizedBox(height: compact ? 4 : 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
      ],
    );
  }
}

class OnboardingActionBar extends StatelessWidget {
  final String primary;
  final VoidCallback? onPrimary;
  final String? secondary;
  final VoidCallback? onSecondary;

  const OnboardingActionBar({
    super.key,
    required this.primary,
    required this.onPrimary,
    this.secondary,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final blue = CupertinoColors.systemBlue.resolveFrom(context);
    Widget button(
      String label,
      VoidCallback? action, {
      bool prominent = false,
    }) {
      final fill = prominent ? blue : resolveGlassSolidWellColor(context);
      return Expanded(
        child: SizedBox(
          height: 50,
          child: Opacity(
            opacity: action == null ? 0.5 : 1,
            child: CupertinoButton(
              color: fill,
              disabledColor: fill,
              foregroundColor: prominent ? CupertinoColors.white : blue,
              borderRadius: BorderRadius.circular(16),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              onPressed: action,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: CupertinoColors.separator.resolveFrom(context),
            width: 0,
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        spacing: 12,
        children: [
          if (secondary != null) button(secondary!, onSecondary),
          button(primary, onPrimary, prominent: true),
        ],
      ),
    );
  }
}
