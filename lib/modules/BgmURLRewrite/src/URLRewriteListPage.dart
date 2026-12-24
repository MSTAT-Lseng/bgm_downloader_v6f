// BgmURLRewrite
// Management list screen for URL rewrite rules.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, MaterialType, ReorderableDelayedDragStartListener;

import 'URLRewriteRule.dart';
import 'URLRewriteRuleEditorSheet.dart';
import 'URLRewriteStore.dart';
import 'URLRewriteStoreError.dart';

/// Displays stored URL rewrite rules in match priority order with add, edit,
/// drag-to-reorder, and swipe-to-delete actions.
class URLRewriteListPage extends StatefulWidget {
  final URLRewriteStore? store;

  const URLRewriteListPage({super.key, this.store});

  @override
  State<URLRewriteListPage> createState() => _URLRewriteListPageState();
}

class _URLRewriteListPageState extends State<URLRewriteListPage> {
  static const double _appBarToolbarHeight = 60.0;

  late URLRewriteStore _store;
  StreamSubscription<void>? _changeSubscription;
  final ScrollController _scrollController = ScrollController();

  List<URLRewriteRule> _rules = <URLRewriteRule>[];

  @override
  void initState() {
    super.initState();
    _attachStore(widget.store ?? URLRewriteStore.shared);
    _reloadRules();
  }

  @override
  void didUpdateWidget(URLRewriteListPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextStore = widget.store ?? URLRewriteStore.shared;
    if (!identical(nextStore, _store)) {
      _detachStore();
      _attachStore(nextStore);
      _reloadRules();
    }
  }

  @override
  void dispose() {
    _detachStore();
    _scrollController.dispose();
    super.dispose();
  }

  void _attachStore(URLRewriteStore store) {
    _store = store;
    _changeSubscription = _store.onDidChange.listen((_) {
      if (mounted) {
        _reloadRules();
      }
    });
  }

  void _detachStore() {
    unawaited(_changeSubscription?.cancel());
    _changeSubscription = null;
  }

  void _reloadRules() {
    final nextRules = _store.listRules();
    if (!mounted) {
      _rules = nextRules;
      return;
    }
    setState(() => _rules = nextRules);
  }

  Future<void> _presentEditor({URLRewriteRule? rule}) async {
    await showURLRewriteRuleEditorSheet(
      context,
      store: _store,
      rule: rule,
      onSaved: _reloadRules,
    );
  }

  void _handleReorder(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) {
      return;
    }
    try {
      _store.moveRule(from: oldIndex, to: newIndex);
      _reloadRules();
    } on URLRewriteStoreError catch (error) {
      _reloadRules();
      unawaited(_presentErrorDialog(title: '排序失败', message: error.message));
    } catch (error) {
      _reloadRules();
      unawaited(_presentErrorDialog(title: '排序失败', message: error.toString()));
    }
  }

  void _handleDelete(URLRewriteRule rule) {
    try {
      _store.deleteRule(rule.id);
      _reloadRules();
    } on URLRewriteStoreError catch (error) {
      _reloadRules();
      unawaited(_presentErrorDialog(title: '删除失败', message: error.message));
    } catch (error) {
      _reloadRules();
      unawaited(_presentErrorDialog(title: '删除失败', message: error.toString()));
    }
  }

  Future<void> _presentErrorDialog({
    required String title,
    required String message,
  }) {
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

  @override
  Widget build(BuildContext context) {
    final backgroundColor = CupertinoColors.systemGroupedBackground.resolveFrom(
      context,
    );
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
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
        title: const Text('URL 重写'),
        actions: <Widget>[
          GlassIconButton(
            icon: const Icon(CupertinoIcons.add),
            semanticLabel: '新增规则',
            onPressed: () => unawaited(_presentEditor()),
          ),
        ],
      ),
      body: Material(
        type: MaterialType.transparency,
        child: GlassSwipeActionScope(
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
              if (_rules.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      '暂无重写规则',
                      style: TextStyle(fontSize: 16, color: secondaryLabel),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverToBoxAdapter(
                    child: GlassReorderableList.grouped(
                      surfaceStyle: GlassSurfaceStyle.solid,
                      dividerIndent: 16.0,
                      dividerEndIndent: 16.0,
                      itemCount: _rules.length,
                      onReorderItem: _handleReorder,
                      itemBuilder: (context, index) {
                        final rule = _rules[index];
                        return ReorderableDelayedDragStartListener(
                          key: ValueKey<String>(rule.id),
                          index: index,
                          child: GlassListTile(
                            title: Text(rule.name),
                            subtitle: Text(
                              rule.originalURLPattern,
                              style: TextStyle(
                                fontSize: 13,
                                color: secondaryLabel,
                              ),
                            ),
                            trailing: GlassListTile.chevron,
                            onTap: () => unawaited(_presentEditor(rule: rule)),
                            trailingSwipeActions: rule.isBuiltIn
                                ? null
                                : <GlassSwipeAction>[
                                    GlassSwipeAction(
                                      icon: const Icon(CupertinoIcons.trash),
                                      label: const Text('删除'),
                                      isDestructive: true,
                                      onTap: () => _handleDelete(rule),
                                    ),
                                  ],
                            onDismissed: rule.isBuiltIn
                                ? null
                                : () => _handleDelete(rule),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: SizedBox(height: mediaPadding.bottom + 24.0),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
