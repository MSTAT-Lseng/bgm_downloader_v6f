// BgmSearch
// Result list page for a Bangumi keyword search.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmSearch.dart';
import 'SearchClient.dart';
import 'SearchImageLoader.dart';
import 'SearchModels.dart';
import 'SearchResultTile.dart';

/// Displays one keyword's results. The host handles subject navigation.
class SearchResultsPage extends StatefulWidget {
  final String keyword;
  final SearchClient? client;
  final SearchImageLoader? imageLoader;
  final ValueChanged<SearchSubject>? onSelectSubject;

  const SearchResultsPage({
    super.key,
    required this.keyword,
    this.client,
    this.imageLoader,
    this.onSelectSubject,
  });

  @override
  State<SearchResultsPage> createState() => _SearchResultsPageState();
}

class _SearchResultsPageState extends State<SearchResultsPage> {
  static const _toolbarHeight = 60.0;
  final _scrollController = ScrollController(keepScrollOffset: false);
  final _results = <SearchSubject>[];
  final _subjectIDs = <int>{};
  late final _defaultClient = SearchClient();
  CancelToken? _request;
  String? _errorMessage;
  bool _hasMore = true;

  String get _keyword => widget.keyword.trim();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_loadMoreIfNeeded);
    unawaited(_loadPage());
  }

  @override
  void didUpdateWidget(SearchResultsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyword.trim() == _keyword &&
        oldWidget.client == widget.client) {
      return;
    }
    _request?.cancel();
    _request = null;
    _results.clear();
    _subjectIDs.clear();
    _hasMore = true;
    unawaited(_loadPage());
  }

  @override
  void dispose() {
    _request?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _loadMoreIfNeeded() {
    if (_results.isEmpty ||
        _errorMessage != null ||
        !_scrollController.hasClients) {
      return;
    }
    if (_scrollController.position.extentAfter < SearchResultTile.rowHeight) {
      unawaited(_loadPage());
    }
  }

  Future<void> _loadPage() async {
    if (_request != null || !_hasMore) return;

    final token = CancelToken();
    final offset = _results.length;
    setState(() {
      _request = token;
      _errorMessage = null;
    });

    try {
      final page = await (widget.client ?? _defaultClient).searchSubjects(
        _keyword,
        offset: offset,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _request = null;
        for (final subject in page.data) {
          if (_subjectIDs.add(subject.id)) _results.add(subject);
        }
        _hasMore = _results.length > offset && _results.length < page.total;
      });
      // A short page may already show its last row without a scroll event.
      if (_hasMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadMoreIfNeeded();
        });
      }
    } catch (error, stackTrace) {
      if (!mounted || token.isCancelled) return;
      BgmSearch.logger.e(
        'Failed to load search results at offset $offset',
        error: error,
        stackTrace: stackTrace,
      );
      setState(() {
        _request = null;
        _errorMessage = error is SearchClientError
            ? error.message
            : '搜索失败，请稍后重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final insets = padding.copyWith(top: padding.top + _toolbarHeight);
    return GlassScaffold(
      backgroundColor: CupertinoColors.systemBackground.resolveFrom(context),
      appBar: GlassAppBar(
        toolbarHeight: _toolbarHeight,
        scrollController: _scrollController,
        leading: GlassIconButton(
          icon: const Icon(CupertinoIcons.back),
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(_keyword, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Material(
        type: MaterialType.transparency,
        child: _results.isEmpty
            ? Padding(padding: insets, child: _buildStatus(context))
            : _buildResults(insets),
      ),
    );
  }

  Widget _buildStatus(BuildContext context) {
    if (_request != null) {
      return const Center(child: CupertinoActivityIndicator(radius: 12));
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _errorMessage ?? 'Bangumi 上没有找到“$_keyword”相关的番剧',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              _buildRetryButton(isFooter: false),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildResults(EdgeInsets insets) {
    final showFooter = _request != null || _errorMessage != null;
    return ListView.separated(
      controller: _scrollController,
      padding: insets,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      itemCount: _results.length + (showFooter ? 1 : 0),
      separatorBuilder: (context, index) => index == _results.length - 1
          ? const SizedBox.shrink()
          : const GlassDivider(indent: SearchResultTile.separatorInset),
      itemBuilder: (context, index) {
        if (index == _results.length) {
          return SizedBox(
            height: 56,
            child: Center(
              child: _request != null
                  ? const CupertinoActivityIndicator()
                  : _buildRetryButton(isFooter: true),
            ),
          );
        }
        final subject = _results[index];
        final onSelect = widget.onSelectSubject;
        return SearchResultTile(
          key: ValueKey(subject.id),
          subject: subject,
          imageLoader: widget.imageLoader ?? SearchImageLoader.shared,
          onTap: onSelect == null ? null : () => onSelect(subject),
        );
      },
    );
  }

  Widget _buildRetryButton({required bool isFooter}) {
    return GlassButton.custom(
      onTap: () => unawaited(_loadPage()),
      size: GlassButtonSize.medium,
      style: isFooter ? GlassButtonStyle.filled : GlassButtonStyle.prominent,
      surfaceStyle: GlassSurfaceStyle.solid,
      child: Text(isFooter ? '加载失败，点击重试' : '重试'),
    );
  }
}
