// BgmFavorite
// Entry page for the favorites tab, displaying a filterable single-column list
// of locally stored favorites with asynchronous metadata loading.

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import 'BgmFavorite.dart';
import 'FavoriteCoverImageLoader.dart';
import 'FavoriteModels.dart';
import 'FavoriteStatusFilterBar.dart';
import 'FavoriteStore.dart';
import 'FavoriteStoreError.dart';
import 'FavoriteSubjectTile.dart';

/// Resolves display metadata (title, cover URL, etc.) for a Bangumi subject ID.
typedef FavoriteMetadataLoader = Future<FavoriteSubjectMetadata> Function(
  int subjectID,
);

/// Coordinates the favorites page's scroll controller, reload signal, and
/// persistent metadata cache across tab switches with the hosting app shell.
class FavoritesPageController extends ChangeNotifier {
  final ScrollController scrollController = ScrollController();
  final Map<int, FavoriteSubjectMetadata> _metadataCache =
      <int, FavoriteSubjectMetadata>{};

  int _reloadVersion = 0;

  /// Current reload counter; increments on every [reloadFavorites] call.
  int get reloadVersion => _reloadVersion;

  /// Unmodifiable snapshot of cached subject metadata keyed by subject ID.
  Map<int, FavoriteSubjectMetadata> get cachedMetadata =>
      Map<int, FavoriteSubjectMetadata>.unmodifiable(_metadataCache);

  /// Returns cached display metadata for [subjectID], or `null` when missing.
  FavoriteSubjectMetadata? metadataFor(int subjectID) =>
      _metadataCache[subjectID];

  /// Requests the attached [FavoritesPage] to reload from its [FavoriteStore].
  void reloadFavorites() {
    _reloadVersion++;
    notifyListeners();
  }

  /// Pre-warms or updates cached subject display metadata for [subjectID].
  void updateCachedMetadata(FavoriteSubjectMetadata metadata, int subjectID) {
    _metadataCache[subjectID] = metadata;
    notifyListeners();
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }
}

/// Entry widget for the Bangumi favorites tab.
class FavoritesPage extends StatefulWidget {
  static const double defaultToolbarHeight = 60.0;

  final FavoriteStore? store;
  final FavoriteMetadataLoader? metadataLoader;
  final FavoriteCoverImageLoader? imageLoader;
  final void Function(FavoriteEntry entry, FavoriteSubjectMetadata? metadata)?
  onSelectFavorite;
  final FavoritesPageController? controller;
  final double? topInset;
  final double? bottomInset;

  const FavoritesPage({
    super.key,
    this.store,
    this.metadataLoader,
    this.imageLoader,
    this.onSelectFavorite,
    this.controller,
    this.topInset,
    this.bottomInset,
  });

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  late FavoriteStore _store;
  late FavoriteCoverImageLoader _imageLoader;
  late FavoritesPageController _controller;
  late bool _ownsController;
  late int _lastReloadVersion;

  List<FavoriteEntry> _allEntries = const <FavoriteEntry>[];
  List<FavoriteEntry> _filteredEntries = const <FavoriteEntry>[];
  Map<FavoriteFilter, int> _filterCounts = const <FavoriteFilter, int>{};
  FavoriteFilter _selectedFilter = const FavoriteFilter.all();

  final Set<int> _failedMetadataIDs = <int>{};
  final Set<int> _inFlightMetadataIDs = <int>{};

  int _loadGeneration = 0;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? FavoriteStore();
    _imageLoader = widget.imageLoader ?? FavoriteCoverImageLoader.shared;
    _attachController(widget.controller);
    unawaited(_loadFavorites(isUserRefresh: false, showLoadingIndicator: true));
  }

  @override
  void didUpdateWidget(FavoritesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.store != oldWidget.store) {
      _store = widget.store ?? FavoriteStore();
      unawaited(
        _loadFavorites(isUserRefresh: false, showLoadingIndicator: false),
      );
    }
    if (widget.imageLoader != oldWidget.imageLoader) {
      _imageLoader = widget.imageLoader ?? FavoriteCoverImageLoader.shared;
    }
    if (!identical(widget.controller, oldWidget.controller)) {
      _detachController();
      _attachController(widget.controller);
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _detachController();
    super.dispose();
  }

  void _attachController(FavoritesPageController? external) {
    _ownsController = external == null;
    _controller = external ?? FavoritesPageController();
    _lastReloadVersion = _controller.reloadVersion;
    _controller.addListener(_handleControllerChanged);
  }

  void _detachController() {
    _controller.removeListener(_handleControllerChanged);
    if (_ownsController) {
      _controller.dispose();
    }
  }

  void _handleControllerChanged() {
    _failedMetadataIDs.removeWhere(_controller.cachedMetadata.containsKey);
    if (_controller.reloadVersion != _lastReloadVersion) {
      _lastReloadVersion = _controller.reloadVersion;
      unawaited(
        _loadFavorites(isUserRefresh: false, showLoadingIndicator: false),
      );
      return;
    }
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _handlePullToRefresh() {
    _failedMetadataIDs.clear();
    return _loadFavorites(isUserRefresh: true, showLoadingIndicator: false);
  }

  void _handleRetryTapped() {
    _failedMetadataIDs.clear();
    unawaited(_loadFavorites(isUserRefresh: false, showLoadingIndicator: true));
  }

  Future<void> _loadFavorites({
    required bool isUserRefresh,
    required bool showLoadingIndicator,
  }) async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        if (showLoadingIndicator && !isUserRefresh && _allEntries.isEmpty) {
          _isLoading = true;
        }
        _errorMessage = null;
      });
    }

    try {
      final entries = await _store.listFavorites();
      if (!mounted || generation != _loadGeneration) {
        return;
      }

      BgmFavorite.logger.v(
        'Loaded ${entries.length} favorites (isUserRefresh=$isUserRefresh)',
      );
      setState(() {
        _allEntries = entries;
        _filterCounts = _computeFilterCounts(entries);
        _filteredEntries = _selectedFilter.filter(entries);
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (error, stackTrace) {
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      BgmFavorite.logger.e(
        'Failed to load favorites list',
        error: error,
        stackTrace: stackTrace,
      );

      final rawMessage = error is FavoriteStoreError
          ? error.message
          : error.toString().trim();
      setState(() {
        _isLoading = false;
        if (_allEntries.isEmpty) {
          _errorMessage = rawMessage.isEmpty ? '加载收藏失败，请稍后重试' : rawMessage;
        }
      });
    }
  }

  Map<FavoriteFilter, int> _computeFilterCounts(List<FavoriteEntry> entries) {
    final counts = <FavoriteFilter, int>{
      const FavoriteFilter.all(): entries.length,
    };
    for (final entry in entries) {
      final key = FavoriteFilter.status(entry.status);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }

  void _applyFilter(FavoriteFilter filter) {
    setState(() {
      _selectedFilter = filter;
      _filteredEntries = filter.filter(_allEntries);
    });
    if (_filteredEntries.isNotEmpty &&
        _controller.scrollController.hasClients) {
      _controller.scrollController.jumpTo(0.0);
    }
  }

  void _requestMetadataIfNeeded(int subjectID) {
    final loader = widget.metadataLoader;
    if (loader == null ||
        _controller.metadataFor(subjectID) != null ||
        _failedMetadataIDs.contains(subjectID) ||
        _inFlightMetadataIDs.contains(subjectID)) {
      return;
    }
    _inFlightMetadataIDs.add(subjectID);
    unawaited(_fetchMetadata(loader, subjectID));
  }

  Future<void> _fetchMetadata(
    FavoriteMetadataLoader loader,
    int subjectID,
  ) async {
    try {
      final metadata = await loader(subjectID);
      _inFlightMetadataIDs.remove(subjectID);
      if (!mounted) {
        return;
      }
      _controller.updateCachedMetadata(metadata, subjectID);
    } catch (error, stackTrace) {
      _inFlightMetadataIDs.remove(subjectID);
      BgmFavorite.logger.w(
        'Failed to resolve metadata for favorited subject $subjectID',
        error: error,
        stackTrace: stackTrace,
      );
      _failedMetadataIDs.add(subjectID);
      if (mounted) {
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaPadding = MediaQuery.paddingOf(context);
    final effectiveTopInset =
        widget.topInset ??
        (mediaPadding.top + FavoritesPage.defaultToolbarHeight);
    final effectiveBottomInset =
        widget.bottomInset ?? (mediaPadding.bottom + 86.0);

    final showInitialLoading = _isLoading && _allEntries.isEmpty;
    final showError = _errorMessage != null && _allEntries.isEmpty;
    final showEmptyAll =
        !showInitialLoading && !showError && _allEntries.isEmpty;
    final showEmptyFiltered =
        !showInitialLoading &&
        !showError &&
        _allEntries.isNotEmpty &&
        _filteredEntries.isEmpty;

    final secondaryLabel = CupertinoColors.secondaryLabel.resolveFrom(context);
    final tertiaryLabel = CupertinoColors.tertiaryLabel.resolveFrom(context);

    // Material supplies the ambient text style. Without it Text falls back to
    // the red monospace error style (48px, w900, yellow double underline).
    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: <Widget>[
          SizedBox(height: effectiveTopInset),
          FavoriteStatusFilterBar(
            selectedFilter: _selectedFilter,
            counts: _filterCounts,
            onSelectFilter: _applyFilter,
          ),
          Expanded(
            child: Stack(
              children: <Widget>[
                CustomScrollView(
                  controller: _controller.scrollController,
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  slivers: <Widget>[
                    CupertinoSliverRefreshControl(
                      onRefresh: _handlePullToRefresh,
                    ),
                    if (_filteredEntries.isNotEmpty)
                      SliverList(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final entry = _filteredEntries[index];
                          _requestMetadataIfNeeded(entry.subjectID);
                          final metadata = _controller.metadataFor(
                            entry.subjectID,
                          );
                          final isLoadingMetadata = _inFlightMetadataIDs
                              .contains(entry.subjectID);
                          return FavoriteSubjectTile(
                            key: ValueKey<int>(entry.subjectID),
                            entry: entry,
                            metadata: metadata,
                            isLoadingMetadata: isLoadingMetadata,
                            imageLoader: _imageLoader,
                            showSeparator: index < _filteredEntries.length - 1,
                            onTap: widget.onSelectFavorite == null
                                ? null
                                : () =>
                                      widget.onSelectFavorite!(entry, metadata),
                          );
                        }, childCount: _filteredEntries.length),
                      ),
                    SliverToBoxAdapter(
                      child: SizedBox(height: effectiveBottomInset),
                    ),
                  ],
                ),
                if (showInitialLoading)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: effectiveBottomInset),
                        child: const Center(
                          child: CupertinoActivityIndicator(radius: 12),
                        ),
                      ),
                    ),
                  )
                else if (showError)
                  Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        0,
                        24,
                        effectiveBottomInset,
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              _errorMessage!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                color: secondaryLabel,
                              ),
                            ),
                            const SizedBox(height: 12),
                            GlassButton.custom(
                              onTap: _handleRetryTapped,
                              size: GlassButtonSize.medium,
                              style: GlassButtonStyle.prominent,
                              useOwnLayer: true,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else if (showEmptyAll)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          32,
                          0,
                          32,
                          effectiveBottomInset,
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                CupertinoIcons.star,
                                size: 32,
                                color: tertiaryLabel,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '暂无收藏番剧',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  color: secondaryLabel,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '在番剧详情页点击收藏按钮即可添加到这里',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: tertiaryLabel,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                else if (showEmptyFiltered)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          32,
                          0,
                          32,
                          effectiveBottomInset,
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                CupertinoIcons.tray,
                                size: 30,
                                color: tertiaryLabel,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '暂无「${_selectedFilter.displayName}」的番剧',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  color: secondaryLabel,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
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
