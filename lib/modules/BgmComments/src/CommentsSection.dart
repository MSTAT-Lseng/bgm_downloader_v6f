// BgmComments
// Embeddable comments (吐槽) panel: ONE vertical stack, no nested scroll views.
// Filter chips, comment cards and status/controls are all arranged in the same
// stack and grow naturally; the host page's scroll view scrolls the whole thing.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'BgmComments.dart';
import 'CommentCard.dart';
import 'CommentModels.dart';
import 'CommentsClient.dart';

/// Embeddable panel that lists a subject's 吐槽 with filtering and paging.
class CommentsSection extends StatefulWidget {
  final int subjectID;
  final CommentsClient? client;
  final DateTime Function()? dateProvider;
  final ValueChanged<Uri>? onOpenUserProfile;

  const CommentsSection({
    super.key,
    required this.subjectID,
    this.client,
    this.dateProvider,
    this.onOpenUserProfile,
  });

  @override
  CommentsSectionState createState() => CommentsSectionState();
}

enum _CommentsLoadState { idle, loading, loaded, failed }

/// State API used by the host detail page to trigger near-bottom paging.
class CommentsSectionState extends State<CommentsSection> {
  static const double _loadMoreThreshold = 80.0;

  late CommentsClient _client;
  final GlobalKey _panelKey = GlobalKey();
  CancelToken? _cancelToken;

  List<BangumiComment> _comments = <BangumiComment>[];
  CommentInterestType _filter = CommentInterestType.all;
  int _currentPage = 1;
  int _totalPages = 1;
  _CommentsLoadState _state = _CommentsLoadState.idle;
  String? _errorMessage;
  int _requestSerial = 0;

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? CommentsClient();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _state == _CommentsLoadState.idle) {
        unawaited(_load(reset: true));
      }
    });
  }

  @override
  void didUpdateWidget(covariant CommentsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.client != oldWidget.client) {
      _client = widget.client ?? CommentsClient();
      _cancelCurrentRequest();
      _resetToIdle();
    }
    if (widget.subjectID != oldWidget.subjectID) {
      _cancelCurrentRequest();
      _resetToIdle();
    }
  }

  @override
  void dispose() {
    _cancelCurrentRequest();
    super.dispose();
  }

  /// Loads the first page on first visibility and the next page near the host
  /// scroll view's bottom. The host must keep the comments panel in that same
  /// scroll view, with no nested scrolling inside this widget.
  void loadMoreIfNeeded(ScrollController scrollController) {
    if (!mounted) return;
    if (_state == _CommentsLoadState.idle) {
      unawaited(_load(reset: true));
      return;
    }
    if (_state != _CommentsLoadState.loaded ||
        _comments.isEmpty ||
        _currentPage >= _totalPages ||
        !scrollController.hasClients) {
      return;
    }
    final position = scrollController.position;
    if (position.maxScrollExtent - position.pixels > _loadMoreThreshold) {
      return;
    }
    unawaited(_load(reset: false));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: _panelKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildFilters(context),
        for (final comment in _comments)
          CommentCard(
            key: ValueKey<Object?>(comment.commentID ?? comment),
            comment: comment,
            onOpenUserProfile: widget.onOpenUserProfile,
          ),
        _buildFooter(context),
      ],
    );
  }

  Widget _buildFilters(BuildContext context) {
    final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    final primaryColor = CupertinoTheme.of(context).primaryColor;
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Row(
        spacing: 8,
        children: <Widget>[
          for (final type in CommentInterestType.values)
            Expanded(
              child: GlassToggle.button(
                value: _filter == type,
                onChanged: (_) => _handleFilterChanged(type),
                label: type.displayName,
                activeColor: primaryColor.withValues(
                  alpha: isDark ? 0.24 : 0.14,
                ),
                activeForegroundColor: primaryColor,
                foregroundColor: secondaryLabel,
                labelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: _filter == type
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
                padding: const EdgeInsets.all(4),
                minHeight: 30,
                surfaceStyle: GlassSurfaceStyle.solid,
                semanticsInMutuallyExclusiveGroup: true,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final primaryColor = CupertinoTheme.of(context).primaryColor;
    switch (_state) {
      case _CommentsLoadState.idle:
        return const SizedBox.shrink();
      case _CommentsLoadState.loading:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const CupertinoActivityIndicator(radius: 10),
              if (_comments.isEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  '加载中…',
                  style: TextStyle(fontSize: 13, color: secondaryLabel),
                ),
              ],
            ],
          ),
        );
      case _CommentsLoadState.loaded:
        if (_comments.isEmpty) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Text(
              '暂无吐槽',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: secondaryLabel),
            ),
          );
        }
        if (_currentPage >= _totalPages) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Text(
              '没有更多了',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: secondaryLabel),
            ),
          );
        }
        return const SizedBox.shrink();
      case _CommentsLoadState.failed:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '加载失败：${_errorMessage ?? '未知错误'}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: secondaryLabel),
              ),
              const SizedBox(height: 8),
              GlassButton(
                icon: const Icon(CupertinoIcons.refresh),
                label: '重试',
                onTap: _handleRetry,
                iconColor: primaryColor,
                surfaceStyle: GlassSurfaceStyle.solid,
              ),
            ],
          ),
        );
    }
  }

  void _handleFilterChanged(CommentInterestType next) {
    if (next == _filter) return;
    BgmComments.logger.v(
      'Switched comment filter for subject ${widget.subjectID} to ${next.value}',
    );
    setState(() => _filter = next);
    unawaited(_load(reset: true));
  }

  void _handleRetry() {
    if (_state != _CommentsLoadState.failed) return;
    unawaited(_load(reset: _comments.isEmpty));
  }

  Future<void> _load({required bool reset}) async {
    if (!mounted) return;
    if (!reset &&
        (_state == _CommentsLoadState.loading || _currentPage >= _totalPages)) {
      return;
    }

    _cancelCurrentRequest();
    final token = CancelToken();
    final serial = ++_requestSerial;
    _cancelToken = token;
    final targetPage = reset ? 1 : _currentPage + 1;
    if (reset) {
      setState(() {
        _comments = <BangumiComment>[];
        _currentPage = 1;
        _totalPages = 1;
        _errorMessage = null;
        _state = _CommentsLoadState.loading;
      });
    } else {
      setState(() {
        _errorMessage = null;
        _state = _CommentsLoadState.loading;
      });
    }

    try {
      final result = await _client.fetchPage(
        subjectID: widget.subjectID,
        page: targetPage,
        interestType: _filter,
        now: widget.dateProvider?.call() ?? DateTime.now(),
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || serial != _requestSerial) return;
      setState(() {
        if (reset) {
          _comments = result.comments;
        } else {
          _comments = <BangumiComment>[..._comments, ...result.comments];
        }
        _currentPage = result.pageInfo.page;
        _totalPages = result.pageInfo.totalPages;
        _state = _CommentsLoadState.loaded;
      });
    } catch (error, stackTrace) {
      if (!mounted || token.isCancelled || serial != _requestSerial) return;
      BgmComments.logger.e(
        'Failed to load comments for subject ${widget.subjectID} page $targetPage',
        error: error,
        stackTrace: stackTrace,
      );
      setState(() {
        _errorMessage = error.toString();
        _state = _CommentsLoadState.failed;
      });
    } finally {
      if (identical(_cancelToken, token)) {
        _cancelToken = null;
      }
    }
  }

  void _cancelCurrentRequest() {
    _requestSerial++;
    final token = _cancelToken;
    _cancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel('CommentsSection request cancelled');
    }
  }

  void _resetToIdle() {
    if (!mounted) return;
    setState(() {
      _comments = <BangumiComment>[];
      _currentPage = 1;
      _totalPages = 1;
      _errorMessage = null;
      _state = _CommentsLoadState.idle;
    });
  }
}
