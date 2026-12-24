// BgmCalendar
// Entry page for the calendar tab, displaying weekly broadcast cards
// ordered starting from the current system weekday.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dio/dio.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmCalendar.dart';
import 'CalendarClient.dart';
import 'CalendarImageLoader.dart';
import 'CalendarModels.dart';
import 'CalendarOrdering.dart';
import 'CalendarSubjectCard.dart';
import 'CalendarWeekdayHeader.dart';

/// Coordinates the calendar page's scroll controller and search bar visibility
/// with the hosting app shell's [GlassAppBar].
class CalendarPageController extends ChangeNotifier {
  final ScrollController scrollController = ScrollController();

  bool _isSearchVisible = false;

  bool get isSearchVisible => _isSearchVisible;

  void openSearch() {
    if (_isSearchVisible) {
      return;
    }
    _isSearchVisible = true;
    notifyListeners();
  }

  void closeSearch() {
    if (!_isSearchVisible) {
      return;
    }
    _isSearchVisible = false;
    notifyListeners();
  }

  void toggleSearch() {
    _isSearchVisible = !_isSearchVisible;
    notifyListeners();
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }
}

/// Entry widget for the Bangumi calendar tab.
class CalendarPage extends StatefulWidget {
  static const int columnCount = 3;
  static const double horizontalInset = 12.0;
  static const double interItemSpacing = 8.0;
  static const double lineSpacing = 10.0;
  static const double defaultToolbarHeight = 60.0;

  /// Filters [days] by case-insensitive substring match against each
  /// subject's [CalendarSubject.displayTitle] or [CalendarSubject.name],
  /// dropping days with no matches.
  static List<CalendarDay> filterDays(List<CalendarDay> days, String keyword) {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return days;
    }
    final query = trimmed.toLowerCase();
    final filtered = <CalendarDay>[];
    for (final day in days) {
      final items = day.items
          .where(
            (subject) =>
                subject.displayTitle.toLowerCase().contains(query) ||
                subject.name.toLowerCase().contains(query),
          )
          .toList(growable: false);
      if (items.isNotEmpty) {
        filtered.add(CalendarDay(weekday: day.weekday, items: items));
      }
    }
    return filtered;
  }

  final CalendarClient? client;
  final CalendarImageLoader? imageLoader;
  final DateTime Function()? dateProvider;
  final ValueChanged<CalendarSubject>? onSelectSubject;
  final ValueChanged<String>? onSearchKeyword;
  final CalendarPageController? controller;
  final double? topInset;
  final double? bottomInset;

  const CalendarPage({
    super.key,
    this.client,
    this.imageLoader,
    this.dateProvider,
    this.onSelectSubject,
    this.onSearchKeyword,
    this.controller,
    this.topInset,
    this.bottomInset,
  });

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  late CalendarClient _client;
  late CalendarImageLoader _imageLoader;
  late DateTime Function() _dateProvider;
  late CalendarPageController _controller;
  late bool _ownsController;
  late bool _lastSearchVisible;

  final TextEditingController _searchTextController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  List<CalendarDay> _days = const <CalendarDay>[];
  List<CalendarDay> _displayedDays = const <CalendarDay>[];
  String _searchKeyword = '';
  String _lastSubmittedKeyword = '';
  DateTime _lastSubmittedAt = DateTime.fromMillisecondsSinceEpoch(0);
  CancelToken? _loadCancelToken;
  int _searchRevealGeneration = 0;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? CalendarClient();
    _imageLoader = widget.imageLoader ?? CalendarImageLoader.shared;
    _dateProvider = widget.dateProvider ?? DateTime.now;
    _attachController(widget.controller);
    unawaited(_loadCalendar(isUserRefresh: false));
  }

  @override
  void didUpdateWidget(CalendarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.client != oldWidget.client) {
      _client = widget.client ?? CalendarClient();
    }
    if (widget.imageLoader != oldWidget.imageLoader) {
      _imageLoader = widget.imageLoader ?? CalendarImageLoader.shared;
    }
    if (widget.dateProvider != oldWidget.dateProvider) {
      _dateProvider = widget.dateProvider ?? DateTime.now;
    }
    if (!identical(widget.controller, oldWidget.controller)) {
      _detachController();
      _attachController(widget.controller);
    }
  }

  @override
  void dispose() {
    _cancelLoad();
    _detachController();
    _searchTextController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _attachController(CalendarPageController? external) {
    _ownsController = external == null;
    _controller = external ?? CalendarPageController();
    _lastSearchVisible = _controller.isSearchVisible;
    _controller.addListener(_handleControllerChanged);
  }

  void _detachController() {
    _controller.removeListener(_handleControllerChanged);
    if (_ownsController) {
      _controller.dispose();
    }
  }

  void _handleControllerChanged() {
    final visible = _controller.isSearchVisible;
    if (visible == _lastSearchVisible) {
      return;
    }
    _lastSearchVisible = visible;
    final generation = ++_searchRevealGeneration;

    if (visible) {
      _lastSubmittedKeyword = '';
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_revealAndFocusSearch(generation));
      });
      return;
    }

    _searchFocusNode.unfocus();
    _lastSubmittedKeyword = '';
    _searchTextController.clear();
    setState(() {
      _searchKeyword = '';
      _displayedDays = _days;
    });
  }

  Future<void> _revealAndFocusSearch(int generation) async {
    if (!mounted ||
        !_controller.isSearchVisible ||
        generation != _searchRevealGeneration) {
      return;
    }
    final scrollController = _controller.scrollController;
    if (scrollController.hasClients && scrollController.offset > 0) {
      await scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted ||
        !_controller.isSearchVisible ||
        generation != _searchRevealGeneration) {
      return;
    }
    _searchFocusNode.requestFocus();
  }

  void _handleSearchChanged(String rawText) {
    // Some third-party input methods insert a line break instead of sending the
    // return action; treat it as a submission.
    if (rawText.contains('\n') || rawText.contains('\r')) {
      final cleaned = rawText.replaceAll('\n', '').replaceAll('\r', '');
      _searchTextController.value = TextEditingValue(
        text: cleaned,
        selection: TextSelection.collapsed(offset: cleaned.length),
      );
      final keyword = cleaned.trim();
      if (keyword.isEmpty) {
        return;
      }
      if (keyword != _searchKeyword) {
        setState(() {
          _searchKeyword = keyword;
          _displayedDays = CalendarPage.filterDays(_days, _searchKeyword);
        });
      }
      Future<void>.microtask(() {
        if (mounted) {
          _submitSearch(keyword);
        }
      });
      return;
    }

    final keyword = rawText.trim();
    if (keyword == _searchKeyword) {
      return;
    }
    setState(() {
      _searchKeyword = keyword;
      _displayedDays = CalendarPage.filterDays(_days, _searchKeyword);
    });
  }

  void _submitSearch(String keyword) {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final now = DateTime.now();
    if (trimmed == _lastSubmittedKeyword &&
        now.difference(_lastSubmittedAt) < const Duration(seconds: 1)) {
      return;
    }
    _lastSubmittedKeyword = trimmed;
    _lastSubmittedAt = now;

    BgmCalendar.logger.i('Submitting calendar search keyword "$trimmed"');
    _controller.closeSearch();
    BgmCalendar.logger.i('Forwarding search keyword "$trimmed" to the host');
    widget.onSearchKeyword?.call(trimmed);
  }

  void _cancelLoad() {
    final token = _loadCancelToken;
    _loadCancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel('CalendarPage load cancelled');
    }
  }

  Future<void> _loadCalendar({required bool isUserRefresh}) async {
    BgmCalendar.logger.v('Loading calendar (isUserRefresh=$isUserRefresh)');
    _cancelLoad();
    final token = CancelToken();
    _loadCancelToken = token;

    if (mounted) {
      setState(() {
        if (!isUserRefresh && _days.isEmpty) {
          _isLoading = true;
        }
        _errorMessage = null;
      });
    }

    try {
      final fetched = await _client.fetchCalendar(cancelToken: token);
      if (!mounted || token.isCancelled) {
        return;
      }

      final ordered = CalendarOrdering.orderedDays(
        fetched,
        startingFrom: _dateProvider(),
      );
      _loadCancelToken = null;
      setState(() {
        _days = ordered;
        _displayedDays = CalendarPage.filterDays(ordered, _searchKeyword);
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (error, stackTrace) {
      if (!mounted ||
          token.isCancelled ||
          (error is DioException && error.type == DioExceptionType.cancel)) {
        return;
      }
      _loadCancelToken = null;
      BgmCalendar.logger.e(
        'CalendarPage failed to load calendar',
        error: error,
        stackTrace: stackTrace,
      );

      final message = error is CalendarClientError
          ? error.message
          : error.toString().trim();
      setState(() {
        _isLoading = false;
        if (_days.isEmpty) {
          _errorMessage = message.isEmpty ? '加载失败，请稍后重试' : message;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Material supplies the ambient text style. Without it Text falls back to
    // the red monospace error style (48px, w900, yellow double underline).
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final mediaPadding = MediaQuery.paddingOf(context);
          final effectiveTopInset =
              widget.topInset ??
              (mediaPadding.top + CalendarPage.defaultToolbarHeight);
          final effectiveBottomInset =
              widget.bottomInset ?? (mediaPadding.bottom + 86);

          final totalHorizontalPadding =
              CalendarPage.horizontalInset * 2 +
              CalendarPage.interItemSpacing * (CalendarPage.columnCount - 1);
          final itemWidth =
              ((constraints.maxWidth - totalHorizontalPadding) /
                      CalendarPage.columnCount)
                  .floorToDouble()
                  .clamp(1.0, double.infinity);
          final textScaleFactor = MediaQuery.textScalerOf(context).scale(1.0);
          final itemHeight = CalendarSubjectCard.cardHeightForWidth(
            itemWidth,
            textScaleFactor: textScaleFactor,
          );
          final coverTargetSize = Size(
            itemWidth,
            (itemWidth * CalendarSubjectCard.coverAspectRatio).ceilToDouble(),
          );

          final showInitialLoading = _isLoading && _days.isEmpty;
          final showError = _errorMessage != null && _days.isEmpty;
          final showSearchHint =
              !showError &&
              !_isLoading &&
              _searchKeyword.isNotEmpty &&
              _displayedDays.isEmpty;
          final showEmpty =
              !showError &&
              !_isLoading &&
              _searchKeyword.isEmpty &&
              _days.isEmpty;

          return Stack(
            children: <Widget>[
              CustomScrollView(
                controller: _controller.scrollController,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: <Widget>[
                  SliverToBoxAdapter(
                    child: SizedBox(height: effectiveTopInset),
                  ),
                  CupertinoSliverRefreshControl(
                    onRefresh: () => _loadCalendar(isUserRefresh: true),
                  ),
                  if (_controller.isSearchVisible)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: GlassSearchBar(
                          controller: _searchTextController,
                          focusNode: _searchFocusNode,
                          placeholder: '搜索番剧名称',
                          showsCancelButton: true,
                          cancelButtonAlwaysVisible: true,
                          useOwnLayer: true,
                          surfaceStyle: GlassSurfaceStyle.solid,
                          onChanged: _handleSearchChanged,
                          onSubmitted: _submitSearch,
                          onCancel: _controller.closeSearch,
                        ),
                      ),
                    ),
                  for (final day in _displayedDays) ...<Widget>[
                    SliverToBoxAdapter(
                      child: CalendarWeekdayHeader(
                        title: day.weekday.displayTitle,
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                      sliver: SliverGrid(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final subject = day.items[index];
                          return CalendarSubjectCard(
                            key: ValueKey<int>(subject.id),
                            subject: subject,
                            imageLoader: _imageLoader,
                            coverTargetSize: coverTargetSize,
                            onTap: widget.onSelectSubject == null
                                ? null
                                : () => widget.onSelectSubject!(subject),
                          );
                        }, childCount: day.items.length),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: CalendarPage.columnCount,
                          crossAxisSpacing: CalendarPage.interItemSpacing,
                          mainAxisSpacing: CalendarPage.lineSpacing,
                          mainAxisExtent: itemHeight,
                        ),
                      ),
                    ),
                  ],
                  SliverToBoxAdapter(
                    child: SizedBox(height: effectiveBottomInset),
                  ),
                ],
              ),
              if (showInitialLoading ||
                  showError ||
                  showSearchHint ||
                  showEmpty)
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      effectiveTopInset,
                      24,
                      effectiveBottomInset,
                    ),
                    child: Center(
                      child: showInitialLoading
                          ? const CupertinoActivityIndicator(radius: 12)
                          : showError
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  _errorMessage!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: CupertinoColors.secondaryLabel
                                        .resolveFrom(context),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                GlassButton.custom(
                                  onTap: () => unawaited(
                                    _loadCalendar(isUserRefresh: false),
                                  ),
                                  size: GlassButtonSize.medium,
                                  style: GlassButtonStyle.prominent,
                                  useOwnLayer: true,
                                  child: const Text('重试'),
                                ),
                              ],
                            )
                          : Text(
                              showSearchHint ? '键入回车可以获得更多搜索结果' : '暂无放送数据',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
