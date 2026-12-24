// BgmURLRewrite
// Add/edit sheet for a URL rewrite rule.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, TextInputFormatter;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'URLRewriteRule.dart';
import 'URLRewriteStore.dart';
import 'URLRewriteStoreError.dart';

/// Presents [URLRewriteRuleEditorSheet] inside a full-height solid modal sheet.
Future<bool?> showURLRewriteRuleEditorSheet(
  BuildContext context, {
  required URLRewriteStore store,
  URLRewriteRule? rule,
  VoidCallback? onSaved,
}) {
  return GlassModalSheet.show<bool>(
    context: context,
    initialState: GlassSheetState.full,
    detents: const <GlassSheetDetent>{GlassSheetDetent.large},
    surfaceStyle: GlassSurfaceStyle.solid,
    builder: (_) =>
        URLRewriteRuleEditorSheet(store: store, rule: rule, onSaved: onSaved),
  );
}

/// Form sheet body for creating or editing a [URLRewriteRule].
class URLRewriteRuleEditorSheet extends StatefulWidget {
  final URLRewriteStore store;
  final URLRewriteRule? rule;
  final VoidCallback? onSaved;

  const URLRewriteRuleEditorSheet({
    super.key,
    required this.store,
    this.rule,
    this.onSaved,
  });

  @override
  State<URLRewriteRuleEditorSheet> createState() =>
      _URLRewriteRuleEditorSheetState();
}

class _URLRewriteRuleEditorSheetState extends State<URLRewriteRuleEditorSheet> {
  static final RegExp _digitsOnlyPattern = RegExp(r'^\d+$');

  late final TextEditingController _nameController;
  late final TextEditingController _originalURLController;
  late final TextEditingController _replacementURLController;
  late final TextEditingController _versionController;

  bool get _isBuiltIn => widget.rule?.isBuiltIn == true;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    _nameController = TextEditingController(text: rule?.name ?? '');
    _originalURLController = TextEditingController(
      text: rule?.originalURLPattern ?? '',
    );
    _replacementURLController = TextEditingController(
      text: rule?.replacementURL ?? '',
    );
    _versionController = TextEditingController(
      text: rule == null ? '1' : rule.version.toString(),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _originalURLController.dispose();
    _replacementURLController.dispose();
    _versionController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    final nameText = _nameController.text;
    final originalText = _originalURLController.text;
    final replacementText = _replacementURLController.text;
    final versionText = _versionController.text.trim();

    if (!_digitsOnlyPattern.hasMatch(versionText)) {
      await _presentAlert(title: '保存失败', message: '版本必须为纯数字');
      return;
    }
    final version = int.tryParse(versionText);
    if (version == null) {
      await _presentAlert(title: '保存失败', message: '版本必须为纯数字');
      return;
    }

    try {
      final existingRule = widget.rule;
      if (existingRule != null) {
        widget.store.updateRule(
          id: existingRule.id,
          name: nameText,
          originalURLPattern: originalText,
          replacementURL: replacementText,
          version: version,
        );
      } else {
        widget.store.addRule(
          name: nameText,
          originalURLPattern: originalText,
          replacementURL: replacementText,
          version: version,
        );
      }
      widget.onSaved?.call();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on URLRewriteStoreError catch (error) {
      if (mounted) {
        await _presentAlert(title: '保存失败', message: error.message);
      }
    } catch (error) {
      if (mounted) {
        await _presentAlert(title: '保存失败', message: error.toString());
      }
    }
  }

  Future<void> _presentAlert({required String title, required String message}) {
    return GlassDialog.show<void>(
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

  Widget _buildField({
    required TextEditingController controller,
    required bool locked,
    TextInputType? keyboardType,
    bool digitsOnly = false,
    String? clearSemanticLabel,
  }) {
    final textColor = locked
        ? CupertinoColors.secondaryLabel.resolveFrom(context)
        : CupertinoColors.label.resolveFrom(context);

    if (locked) {
      return CupertinoTextField(
        controller: controller,
        enabled: false,
        keyboardType: keyboardType,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.none,
        inputFormatters: digitsOnly
            ? <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly]
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        // Non-null empty decoration prevents CupertinoTextField from painting
        // its default tertiarySystemFill disabled background behind text.
        decoration: const BoxDecoration(),
        style: TextStyle(fontSize: 16, height: 1.2, color: textColor),
      );
    }

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final showClear = value.text.isNotEmpty;
        return GlassTextField(
          controller: controller,
          enabled: true,
          color: const Color(0x00000000),
          keyboardType: keyboardType,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.none,
          inputFormatters: digitsOnly
              ? <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly]
              : null,
          textStyle: TextStyle(fontSize: 16, color: textColor),
          suffixIcon: showClear
              ? Icon(
                  CupertinoIcons.clear_circled_solid,
                  size: 18,
                  color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                )
              : null,
          suffixSemanticLabel: clearSemanticLabel,
          onSuffixTap: showClear ? controller.clear : null,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final mediaQuery = MediaQuery.of(context);
    final scrollProvider = ScrollControllerProvider.of(context);
    final originalFooter = _isBuiltIn
        ? '支持正则表达式\n内置规则不可修改名称、原始 URL 和版本'
        : '支持正则表达式';

    return Material(
      type: MaterialType.transparency,
      child: ColoredBox(
        color: CupertinoColors.systemGroupedBackground.resolveFrom(context),
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
              child: SizedBox(
                height: 48.0,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 96),
                        child: Text(
                          widget.rule == null ? '新增规则' : '编辑规则',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: labelColor,
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: GlassButton.custom(
                        surfaceStyle: GlassSurfaceStyle.glass,
                        useOwnLayer: true,
                        quality: GlassQuality.premium,
                        style: GlassButtonStyle.filled,
                        height: 44.0,
                        shape: const LiquidRoundedSuperellipse(
                          borderRadius: 22,
                        ),
                        stretch: 0.15,
                        onTap: () => Navigator.of(context).maybePop(false),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          child: Text(
                            '取消',
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w500,
                              color: labelColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: GlassButton.custom(
                        surfaceStyle: GlassSurfaceStyle.glass,
                        useOwnLayer: true,
                        quality: GlassQuality.premium,
                        style: GlassButtonStyle.prominent,
                        height: 44.0,
                        shape: const LiquidRoundedSuperellipse(
                          borderRadius: 22,
                        ),
                        stretch: 0.15,
                        onTap: () => unawaited(_handleSave()),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 18),
                          child: Text(
                            '保存',
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollProvider?.controller,
                physics: scrollProvider?.physics,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  0,
                  8,
                  0,
                  mediaQuery.viewInsets.bottom +
                      mediaQuery.padding.bottom +
                      24.0,
                ),
                children: <Widget>[
                  GlassGroupedSection(
                    surfaceStyle: GlassSurfaceStyle.solid,
                    header: const Text('名称'),
                    children: <Widget>[
                      _buildField(
                        controller: _nameController,
                        locked: _isBuiltIn,
                        clearSemanticLabel: '清空名称',
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GlassGroupedSection(
                    surfaceStyle: GlassSurfaceStyle.solid,
                    header: const Text('原始 URL'),
                    footer: Text(originalFooter),
                    children: <Widget>[
                      _buildField(
                        controller: _originalURLController,
                        locked: _isBuiltIn,
                        keyboardType: TextInputType.url,
                        clearSemanticLabel: '清空原始 URL',
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GlassGroupedSection(
                    surfaceStyle: GlassSurfaceStyle.solid,
                    header: const Text('替换 URL'),
                    footer: const Text('支持 \$1 等捕获组引用，留空表示不进行替换'),
                    children: <Widget>[
                      _buildField(
                        controller: _replacementURLController,
                        locked: false,
                        keyboardType: TextInputType.url,
                        clearSemanticLabel: '清空替换 URL',
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GlassGroupedSection(
                    surfaceStyle: GlassSurfaceStyle.solid,
                    header: const Text('版本'),
                    footer: const Text('仅限纯数字'),
                    children: <Widget>[
                      _buildField(
                        controller: _versionController,
                        locked: _isBuiltIn,
                        keyboardType: TextInputType.number,
                        digitsOnly: true,
                        clearSemanticLabel: '清空版本',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
