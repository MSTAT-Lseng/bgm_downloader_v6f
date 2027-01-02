// BgmFavorite
// Modal sheet editor for adding, updating, or removing a subject favorite.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmFavorite.dart';
import 'FavoriteModels.dart';
import 'FavoriteStore.dart';
import 'FavoriteStoreError.dart';

/// Presents [FavoriteEditorSheet] inside a half/large liquid glass modal sheet.
Future<bool?> showFavoriteEditorSheet(
  BuildContext context, {
  required int subjectID,
  String? subjectTitle,
  FavoriteEntry? existingEntry,
  FavoriteStore? store,
  ValueChanged<FavoriteEntry>? onDidSave,
  VoidCallback? onDidRemove,
}) {
  return GlassModalSheet.show<bool>(
    context: context,
    initialState: GlassSheetState.half,
    detents: const <GlassSheetDetent>{
      GlassSheetDetent.medium,
      GlassSheetDetent.large,
    },
    surfaceStyle: GlassSurfaceStyle.glass,
    expandedColor: CupertinoColors.systemBackground.color,
    expandedDarkColor: CupertinoColors.systemBackground.darkColor,
    builder: (sheetContext) {
      final brightness = GlassTheme.brightnessOf(sheetContext);
      return CupertinoTheme(
        data: CupertinoTheme.of(sheetContext).copyWith(brightness: brightness),
        child: InheritedGlassSurfaceStyle(
          surfaceStyle: GlassSurfaceStyle.solid,
          child: FavoriteEditorSheet(
            subjectID: subjectID,
            subjectTitle: subjectTitle,
            existingEntry: existingEntry,
            store: store,
            onDidSave: onDidSave,
            onDidRemove: onDidRemove,
          ),
        ),
      );
    },
  );
}

/// Sheet body allowing the user to pick a collection status, optional personal
/// rating (1–10), optional comment, or remove an existing favorite.
class FavoriteEditorSheet extends StatefulWidget {
  static const double horizontalInset = 16.0;
  static const double sectionSpacing = 20.0;

  final int subjectID;
  final String? subjectTitle;
  final FavoriteEntry? existingEntry;
  final FavoriteStore? store;
  final ValueChanged<FavoriteEntry>? onDidSave;
  final VoidCallback? onDidRemove;

  const FavoriteEditorSheet({
    super.key,
    required this.subjectID,
    this.subjectTitle,
    this.existingEntry,
    this.store,
    this.onDidSave,
    this.onDidRemove,
  });

  @override
  State<FavoriteEditorSheet> createState() => _FavoriteEditorSheetState();
}

class _FavoriteEditorSheetState extends State<FavoriteEditorSheet> {
  late final FavoriteStore _store;
  late final TextEditingController _commentController;
  late FavoriteStatus _selectedStatus;
  int? _selectedRating;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? FavoriteStore();
    _selectedStatus = widget.existingEntry?.status ?? FavoriteStatus.wish;
    _selectedRating = widget.existingEntry?.rating;
    _commentController = TextEditingController(
      text: widget.existingEntry?.comment ?? '',
    );
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    if (_isSubmitting) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _isSubmitting = true);

    final trimmedComment = _commentController.text.trim();
    final comment = trimmedComment.isEmpty ? null : trimmedComment;

    try {
      final saved = await _store.addOrUpdateFavorite(
        subjectID: widget.subjectID,
        status: _selectedStatus,
        rating: _selectedRating,
        comment: comment,
      );
      if (!mounted) {
        return;
      }
      setState(() => _isSubmitting = false);
      widget.onDidSave?.call(saved);
      Navigator.of(context).pop(true);
    } catch (error, stackTrace) {
      BgmFavorite.logger.e(
        'Failed to save favorite for subject ${widget.subjectID}',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) {
        return;
      }
      setState(() => _isSubmitting = false);
      await _presentError(error);
    }
  }

  Future<void> _handleRemove() async {
    if (_isSubmitting) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _isSubmitting = true);

    try {
      await _store.removeFavorite(widget.subjectID);
      if (!mounted) {
        return;
      }
      setState(() => _isSubmitting = false);
      widget.onDidRemove?.call();
      Navigator.of(context).pop(true);
    } catch (error, stackTrace) {
      BgmFavorite.logger.e(
        'Failed to remove favorite for subject ${widget.subjectID}',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) {
        return;
      }
      setState(() => _isSubmitting = false);
      await _presentError(error);
    }
  }

  Future<void> _presentError(Object error) {
    final raw = error is FavoriteStoreError
        ? error.message
        : error.toString().trim();
    return GlassDialog.show<void>(
      context: context,
      title: '操作失败',
      message: raw.isEmpty ? '请稍后重试' : raw,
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
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final mediaQuery = MediaQuery.of(context);
    final scrollProvider = ScrollControllerProvider.of(context);
    final trimmedTitle = widget.subjectTitle?.trim() ?? '';

    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: <Widget>[
          _buildHeader(labelColor),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusScope.of(context).unfocus(),
              child: ListView(
                controller: scrollProvider?.controller,
                physics: scrollProvider?.physics,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  FavoriteEditorSheet.horizontalInset,
                  16,
                  FavoriteEditorSheet.horizontalInset,
                  mediaQuery.viewInsets.bottom +
                      mediaQuery.padding.bottom +
                      24.0,
                ),
                children: <Widget>[
                  if (trimmedTitle.isNotEmpty) ...<Widget>[
                    Text(
                      trimmedTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: secondaryLabel,
                      ),
                    ),
                    const SizedBox(height: FavoriteEditorSheet.sectionSpacing),
                  ],
                  _buildStatusSection(context),
                  const SizedBox(height: FavoriteEditorSheet.sectionSpacing),
                  _buildRatingSection(context),
                  const SizedBox(height: FavoriteEditorSheet.sectionSpacing),
                  _buildCommentSection(context),
                  if (widget.existingEntry != null) ...<Widget>[
                    const SizedBox(height: FavoriteEditorSheet.sectionSpacing),
                    _buildRemoveButton(context),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(Color labelColor) {
    return Padding(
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
                  widget.existingEntry == null ? '收藏番剧' : '编辑收藏',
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
                shape: const LiquidRoundedSuperellipse(borderRadius: 22),
                stretch: 0.15,
                enabled: !_isSubmitting,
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
                shape: const LiquidRoundedSuperellipse(borderRadius: 22),
                stretch: 0.15,
                enabled: !_isSubmitting,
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
    );
  }

  Widget _buildStatusSection(BuildContext context) {
    final statuses = FavoriteStatus.values;
    final unselectedBg = CupertinoColors.secondarySystemFill.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildSectionHeader(context, '收藏状态'),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            for (var i = 0; i < statuses.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: _buildSelectionChip(
                  label: statuses[i].displayName,
                  selected: statuses[i] == _selectedStatus,
                  selectedColor: statuses[i].accentColor.resolveFrom(context),
                  unselectedColor: unselectedBg,
                  unselectedTextColor: labelColor,
                  fontSize: 13.5,
                  onTap: () => setState(() => _selectedStatus = statuses[i]),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildRatingSection(BuildContext context) {
    final selectedRating = _selectedRating;
    final orange = CupertinoColors.systemOrange.resolveFrom(context);
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final primaryColor = CupertinoTheme.of(context).primaryColor;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _buildSectionHeader(context, '个人评分'),
            const Spacer(),
            Text(
              selectedRating != null ? '★ $selectedRating / 10' : '未评分',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selectedRating != null ? orange : secondaryLabel,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            if (selectedRating != null) ...<Widget>[
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: '清除评分',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _selectedRating = null),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(6, 2, 0, 2),
                    child: Text(
                      '清除',
                      style: TextStyle(fontSize: 13.5, color: primaryColor),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        _buildRatingRow(context, start: 1, end: 5),
        const SizedBox(height: 8),
        _buildRatingRow(context, start: 6, end: 10),
      ],
    );
  }

  Widget _buildRatingRow(
    BuildContext context, {
    required int start,
    required int end,
  }) {
    final orange = CupertinoColors.systemOrange.resolveFrom(context);
    final unselectedBg = CupertinoColors.secondarySystemFill.resolveFrom(
      context,
    );
    final labelColor = CupertinoColors.label.resolveFrom(context);

    return Row(
      children: <Widget>[
        for (var score = start; score <= end; score++) ...<Widget>[
          if (score > start) const SizedBox(width: 8),
          Expanded(
            child: _buildSelectionChip(
              label: '$score',
              selected: _selectedRating == score,
              selectedColor: orange,
              unselectedColor: unselectedBg,
              unselectedTextColor: labelColor,
              fontSize: 14,
              tabularFigures: true,
              onTap: () => setState(() {
                _selectedRating = _selectedRating == score ? null : score;
              }),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSelectionChip({
    required String label,
    required bool selected,
    required Color selectedColor,
    required Color unselectedColor,
    required Color unselectedTextColor,
    required double fontSize,
    bool tabularFigures = false,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? selectedColor : unselectedColor,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? CupertinoColors.white : unselectedTextColor,
              fontFeatures: tabularFigures
                  ? const <FontFeature>[FontFeature.tabularFigures()]
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCommentSection(BuildContext context) {
    final containerBg = CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final separatorColor = CupertinoColors.separator.resolveFrom(context);
    final labelColor = CupertinoColors.label.resolveFrom(context);
    final placeholderColor = CupertinoColors.placeholderText.resolveFrom(
      context,
    );
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final borderWidth = dpr > 0.0 ? 1.0 / dpr : 0.5;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildSectionHeader(context, '简评'),
        const SizedBox(height: 10),
        Container(
          height: 108,
          decoration: BoxDecoration(
            color: containerBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: separatorColor, width: borderWidth),
          ),
          child: CupertinoTextField(
            controller: _commentController,
            placeholder: '添加简评（可选）',
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(),
            style: TextStyle(fontSize: 15, color: labelColor),
            placeholderStyle: TextStyle(fontSize: 15, color: placeholderColor),
            contextMenuBuilder: GlassEditMenu.adaptiveBuilder,
            magnifierConfiguration: GlassTextMagnifier.adaptiveConfiguration,
          ),
        ),
      ],
    );
  }

  Widget _buildRemoveButton(BuildContext context) {
    final red = CupertinoColors.systemRed.resolveFrom(context);
    return Opacity(
      opacity: _isSubmitting ? 0.5 : 1.0,
      child: Semantics(
        button: true,
        enabled: !_isSubmitting,
        label: '取消收藏',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _isSubmitting ? null : () => unawaited(_handleRemove()),
          child: Container(
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: red.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(CupertinoIcons.trash, size: 15, color: red),
                const SizedBox(width: 6),
                Text(
                  '取消收藏',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: red,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: CupertinoColors.label.resolveFrom(context),
      ),
    );
  }
}
