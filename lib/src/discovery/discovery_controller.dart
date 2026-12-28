import 'package:flutter/foundation.dart';

import 'discovery_models.dart';
import 'discovery_service.dart';
import 'filter_state_machine.dart';
import 'pinned_category_repository.dart';

class DirectoryCrumb {
  const DirectoryCrumb({required this.label, this.path});

  final String label;
  final String? path;
}

class DiscoveryController extends ChangeNotifier {
  DiscoveryController({
    required this.service,
    required this.pinnedCategories,
    Set<String> initialDisabledKeys = const {},
  }) : _disabledKeys = {...initialDisabledKeys} {
    _providers = service.providers;
    _resetExploreState();
    _pins = pinnedCategories.list();
  }

  final DiscoveryService service;
  final PinnedCategoryRepository pinnedCategories;
  final Set<String> _disabledKeys;

  late final List<VideoDiscoverySource> _providers;
  int _exploreProviderIndex = 0;
  int _categoryProviderIndex = 0;

  int _exploreIndex = 0;
  String? _exploreSubTabId;
  List<VideoCard> _exploreCards = const [];
  Map<int, List<VideoCard>> _schedule = const {};
  bool _exploreLoading = false;
  bool _exploreLoadingMore = false;
  String? _exploreError;
  bool _exploreHasMore = false;
  int? _exploreNextPage;
  String? _exploreNextCursor;
  int _exploreRequest = 0;

  int _categoryIndex = 0;
  List<FilterGroup>? _categoryGroups;
  Map<String, String> _filters = const {};
  List<DirectoryCrumb> _pathStack = const [DirectoryCrumb(label: '全部文件夹')];
  List<VideoCard> _categoryCards = const [];
  bool _categoryLoading = false;
  bool _categoryLoadingMore = false;
  String? _categoryError;
  bool _categoryHasMore = false;
  int? _categoryNextPage;
  String? _categoryNextCursor;
  int _categoryRequest = 0;

  List<PinnedCategory> _pins = const [];
  bool _disposed = false;

  List<VideoDiscoverySource> get providers => _providers;
  Set<String> get disabledKeys => Set.unmodifiable(_disabledKeys);
  bool isSourceEnabled(String sourceKey) =>
      sourceKey == 'local' || !_disabledKeys.contains(sourceKey);
  List<VideoDiscoverySource> get activeProviders => [
    for (final provider in _providers)
      if (isSourceEnabled(provider.sourceKey)) provider,
  ];
  List<VideoDiscoverySource> get exploreProviders => [
    for (final provider in _providers)
      if (isSourceEnabled(provider.sourceKey) &&
          provider.exploreConfigs.isNotEmpty)
        provider,
  ];
  List<VideoDiscoverySource> get categoryProviders => [
    for (final provider in _providers)
      if (isSourceEnabled(provider.sourceKey) &&
          provider.categoryConfigs.isNotEmpty)
        provider,
  ];
  VideoDiscoverySource? providerByKey(String key) {
    for (final provider in _providers) {
      if (provider.sourceKey == key) {
        return provider;
      }
    }
    return null;
  }

  VideoDiscoverySource get exploreProvider {
    final providers = exploreProviders;
    if (providers.isEmpty) {
      return _providers[_exploreProviderIndex.clamp(0, _providers.length - 1)];
    }
    return providers[_exploreProviderIndex.clamp(0, providers.length - 1)];
  }

  VideoDiscoverySource get categoryProvider {
    final providers = categoryProviders;
    if (providers.isEmpty) {
      return _providers[_categoryProviderIndex.clamp(0, _providers.length - 1)];
    }
    return providers[_categoryProviderIndex.clamp(0, providers.length - 1)];
  }

  List<ExploreConfig> get exploreConfigs => exploreProvider.exploreConfigs;
  List<CategoryConfig> get categoryConfigs => categoryProvider.categoryConfigs;

  int get exploreIndex => _exploreIndex;
  ExploreConfig? get currentExplore =>
      exploreConfigs.isEmpty ? null : exploreConfigs[_exploreIndex];
  String? get exploreSubTabId => _exploreSubTabId;
  List<VideoCard> get exploreCards => _exploreCards;
  Map<int, List<VideoCard>> get schedule => _schedule;
  bool get exploreLoading => _exploreLoading;
  bool get exploreLoadingMore => _exploreLoadingMore;
  String? get exploreError => _exploreError;
  bool get exploreHasMore => _exploreHasMore;

  int get categoryIndex => _categoryIndex;
  CategoryConfig? get currentCategory =>
      categoryConfigs.isEmpty ? null : categoryConfigs[_categoryIndex];
  List<FilterGroup> get categoryGroups => _categoryGroups ?? const [];
  Map<String, String> get filters => _filters;
  List<DirectoryCrumb> get pathStack => _pathStack;
  List<VideoCard> get categoryCards => _categoryCards;
  bool get categoryLoading => _categoryLoading;
  bool get categoryLoadingMore => _categoryLoadingMore;
  String? get categoryError => _categoryError;
  bool get categoryHasMore => _categoryHasMore;
  List<PinnedCategory> get pins => _pins;

  void reloadPins() {
    _pins = pinnedCategories.list();
    _notify();
  }

  void addProvider(VideoDiscoverySource provider) {
    final existingIndex = _providers.indexWhere(
      (item) => item.sourceKey == provider.sourceKey,
    );
    if (existingIndex >= 0) {
      _providers[existingIndex] = provider;
    } else {
      _providers.add(provider);
    }
    _notify();
  }

  Future<void> setSourceEnabled(String sourceKey, bool enabled) async {
    if (sourceKey == 'local') {
      return;
    }
    final changed = enabled
        ? _disabledKeys.remove(sourceKey)
        : _disabledKeys.add(sourceKey);
    if (!changed) {
      return;
    }
    _exploreProviderIndex = 0;
    _categoryProviderIndex = 0;
    _resetExploreState();
    _resetCategoryState();
    _notify();
    await loadExplore();
    await loadCategories();
  }

  Future<bool> removeProvider(String sourceKey) async {
    if (_providers.length <= 1) {
      return false;
    }
    final before = _providers.length;
    _providers.removeWhere((item) => item.sourceKey == sourceKey);
    if (_providers.length == before) {
      return false;
    }
    _exploreProviderIndex = 0;
    _categoryProviderIndex = 0;
    _resetExploreState();
    _resetCategoryState();
    _notify();
    await loadExplore();
    await loadCategories();
    return true;
  }

  Future<void> selectExploreProvider(String sourceKey) async {
    final providers = exploreProviders;
    final index = providers.indexWhere((item) => item.sourceKey == sourceKey);
    if (index < 0 || index == _exploreProviderIndex) {
      return;
    }
    _exploreProviderIndex = index;
    _resetExploreState();
    _notify();
    await loadExplore();
  }

  Future<void> selectCategoryProvider(String sourceKey) async {
    final providers = categoryProviders;
    final index = providers.indexWhere((item) => item.sourceKey == sourceKey);
    if (index < 0 || index == _categoryProviderIndex) {
      return;
    }
    _categoryProviderIndex = index;
    _resetCategoryState();
    _notify();
    await loadCategories();
  }

  Future<void> loadExplore({bool refresh = false}) async {
    final config = currentExplore;
    if (config == null) {
      return;
    }
    final request = ++_exploreRequest;
    _exploreLoading = true;
    _exploreError = null;
    _exploreLoadingMore = false;
    if (config.type == ExploreKind.feed) {
      _exploreCards = refresh ? const [] : _exploreCards;
    }
    _notify();
    try {
      if (config.type == ExploreKind.schedule) {
        final schedule = await service.getSchedule(
          provider: exploreProvider,
          config: config,
          refresh: refresh,
        );
        if (!_isCurrentExplore(request, config)) {
          return;
        }
        _schedule = schedule;
        _exploreCards = const [];
        _exploreHasMore = false;
      } else {
        final result = await service.getExplore(
          provider: exploreProvider,
          config: config,
          subTabId: _exploreSubTabId,
          refresh: refresh,
        );
        if (!_isCurrentExplore(request, config)) {
          return;
        }
        _exploreCards = result.items;
        _exploreHasMore = result.hasMore;
        _exploreNextPage = result.nextPage;
        _exploreNextCursor = result.nextCursor;
      }
    } catch (error) {
      if (_isCurrentExplore(request, config)) {
        _exploreError = error.toString();
      }
    } finally {
      if (_isCurrentExplore(request, config)) {
        _exploreLoading = false;
        _notify();
      }
    }
  }

  Future<void> loadMoreExplore() async {
    final config = currentExplore;
    if (config == null ||
        config.type != ExploreKind.feed ||
        _exploreLoading ||
        _exploreLoadingMore ||
        !_exploreHasMore ||
        (_exploreNextPage == null && _exploreNextCursor == null)) {
      return;
    }
    final request = ++_exploreRequest;
    _exploreLoadingMore = true;
    _notify();
    try {
      final result = await service.getExplore(
        provider: exploreProvider,
        config: config,
        subTabId: _exploreSubTabId,
        page: _exploreNextPage ?? 1,
        cursor: _exploreNextCursor,
      );
      if (!_isCurrentExplore(request, config)) {
        return;
      }
      _exploreCards = [..._exploreCards, ...result.items];
      _exploreHasMore = result.hasMore;
      _exploreNextPage = result.nextPage;
      _exploreNextCursor = result.nextCursor;
    } catch (error) {
      if (_isCurrentExplore(request, config)) {
        _exploreError = error.toString();
      }
    } finally {
      if (_isCurrentExplore(request, config)) {
        _exploreLoadingMore = false;
        _notify();
      }
    }
  }

  Future<void> setExploreIndex(int index) async {
    if (index < 0 || index >= exploreConfigs.length || index == _exploreIndex) {
      return;
    }
    _exploreIndex = index;
    _exploreSubTabId = exploreConfigs[index].subTabs.isEmpty
        ? null
        : exploreConfigs[index].subTabs.first.id;
    _exploreCards = const [];
    _schedule = const {};
    await loadExplore();
  }

  Future<void> setExploreSubTab(String subTabId) async {
    if (_exploreSubTabId == subTabId) {
      return;
    }
    _exploreSubTabId = subTabId;
    await loadExplore();
  }

  Future<void> loadCategories({
    bool forceRefresh = false,
    bool refreshFeed = false,
  }) async {
    final config = currentCategory;
    if (config == null) {
      return;
    }
    _categoryLoading = true;
    _categoryError = null;
    _categoryLoadingMore = false;
    _notify();
    try {
      if (config.mode == CategoryMode.directory) {
        _categoryGroups = const [];
        _filters = const {};
        _pathStack = const [DirectoryCrumb(label: '全部文件夹')];
      } else {
        final groups = config.isDynamic
            ? await service.getCategories(
                categoryProvider,
                config.id,
                forceRefresh: forceRefresh,
              )
            : config.groups;
        if (currentCategory?.id != config.id) {
          return;
        }
        _categoryGroups = groups;
        _filters = initialFilterState(groups);
      }
      await _loadCategoryPage(
        refresh: forceRefresh || refreshFeed,
        resetHandledState: true,
      );
    } catch (error) {
      _categoryError = error.toString();
      _categoryLoading = false;
      _notify();
    }
  }

  Future<void> setCategoryIndex(int index) async {
    if (index < 0 ||
        index >= categoryConfigs.length ||
        index == _categoryIndex) {
      return;
    }
    _categoryIndex = index;
    _categoryGroups = null;
    _filters = const {};
    _pathStack = const [DirectoryCrumb(label: '全部文件夹')];
    _categoryCards = const [];
    _categoryHasMore = false;
    await loadCategories();
  }

  Future<void> changeFilter(String key, String value) async {
    final groups = _categoryGroups;
    if (groups == null || _filters[key] == value) {
      return;
    }
    _filters = applyFilterChange(groups, _filters, key, value);
    await _loadCategoryPage(refresh: false);
  }

  Future<void> _loadCategoryPage({
    required bool refresh,
    bool resetHandledState = false,
  }) async {
    final config = currentCategory;
    if (config == null) {
      return;
    }
    final request = ++_categoryRequest;
    if (!resetHandledState) {
      _categoryLoading = true;
    }
    _categoryError = null;
    _categoryLoadingMore = false;
    _categoryCards = refresh ? const [] : _categoryCards;
    _notify();
    try {
      final result = await service.getCategory(
        provider: categoryProvider,
        config: config,
        filters: _filters,
        path: config.mode == CategoryMode.directory
            ? _pathStack.last.path
            : null,
        refresh: refresh,
      );
      if (request != _categoryRequest || currentCategory?.id != config.id) {
        return;
      }
      _categoryCards = result.items;
      _categoryHasMore = result.hasMore;
      _categoryNextPage = result.nextPage;
      _categoryNextCursor = result.nextCursor;
    } catch (error) {
      if (request == _categoryRequest) {
        _categoryError = error.toString();
      }
    } finally {
      if (request == _categoryRequest) {
        _categoryLoading = false;
        _notify();
      }
    }
  }

  Future<void> loadMoreCategory() async {
    if (_categoryLoading ||
        _categoryLoadingMore ||
        !_categoryHasMore ||
        (_categoryNextPage == null && _categoryNextCursor == null)) {
      return;
    }
    final config = currentCategory;
    if (config == null) {
      return;
    }
    final request = ++_categoryRequest;
    _categoryLoadingMore = true;
    _notify();
    try {
      final result = await service.getCategory(
        provider: categoryProvider,
        config: config,
        filters: _filters,
        path: config.mode == CategoryMode.directory
            ? _pathStack.last.path
            : null,
        page: _categoryNextPage ?? 1,
        cursor: _categoryNextCursor,
      );
      if (request != _categoryRequest) {
        return;
      }
      _categoryCards = [..._categoryCards, ...result.items];
      _categoryHasMore = result.hasMore;
      _categoryNextPage = result.nextPage;
      _categoryNextCursor = result.nextCursor;
    } catch (error) {
      if (request == _categoryRequest) {
        _categoryError = error.toString();
      }
    } finally {
      if (request == _categoryRequest) {
        _categoryLoadingMore = false;
        _notify();
      }
    }
  }

  Future<void> enterDirectory(VideoCard card) async {
    final path = card.payload['directoryPath'] as String?;
    if (!card.isDirectory || path == null) {
      return;
    }
    _pathStack = [..._pathStack, DirectoryCrumb(label: card.title, path: path)];
    await _loadCategoryPage(refresh: false);
  }

  Future<void> jumpDirectory(int index) async {
    if (index < 0 ||
        index >= _pathStack.length ||
        index == _pathStack.length - 1) {
      return;
    }
    _pathStack = _pathStack.sublist(0, index + 1);
    await _loadCategoryPage(refresh: false);
  }

  Future<void> refreshCategory({bool forceSchema = false}) =>
      loadCategories(forceRefresh: forceSchema, refreshFeed: true);

  Future<void> pinCurrentCategory(String label) async {
    final config = currentCategory;
    if (config == null) {
      return;
    }
    pinnedCategories.pin(
      sourceKey: categoryProvider.sourceKey,
      label: label,
      entryType: config.mode == CategoryMode.filter ? 'category' : 'directory',
      params: {
        'categoryId': config.id,
        'filters': _filters,
        if (config.mode == CategoryMode.directory &&
            _pathStack.last.path != null)
          'path': _pathStack.last.path,
      },
    );
    reloadPins();
  }

  void removePin(String id) {
    pinnedCategories.remove(id);
    reloadPins();
  }

  Future<void> applyPin(PinnedCategory pin) async {
    if (pin.entryType == 'explore') {
      final providerIndex = exploreProviders.indexWhere(
        (item) => item.sourceKey == pin.sourceKey,
      );
      if (providerIndex < 0) {
        return;
      }
      if (providerIndex != _exploreProviderIndex || exploreConfigs.isEmpty) {
        _exploreProviderIndex = providerIndex;
        _resetExploreState();
      }
      final index = exploreConfigs.indexWhere(
        (config) => config.id == pin.params['exploreId'],
      );
      if (index >= 0) {
        _exploreIndex = index;
        _exploreSubTabId = pin.params['subTab'] as String?;
        await loadExplore();
      }
      return;
    }
    final providerIndex = categoryProviders.indexWhere(
      (item) => item.sourceKey == pin.sourceKey,
    );
    if (providerIndex < 0) {
      return;
    }
    if (providerIndex != _categoryProviderIndex || categoryConfigs.isEmpty) {
      _categoryProviderIndex = providerIndex;
      _resetCategoryState();
    }
    final configId = pin.params['categoryId'] as String?;
    final index = categoryConfigs.indexWhere((config) => config.id == configId);
    if (index < 0) {
      return;
    }
    _categoryIndex = index;
    _categoryGroups = null;
    _pathStack = const [DirectoryCrumb(label: '全部文件夹')];
    await loadCategories();
    final savedFilters = pin.params['filters'];
    if (savedFilters is Map && _categoryGroups != null) {
      final merged = Map<String, String>.from(_filters);
      for (final entry in savedFilters.entries) {
        merged[entry.key.toString()] = entry.value.toString();
      }
      _filters = merged;
      await _loadCategoryPage(refresh: false);
    }
  }

  bool _isCurrentExplore(int request, ExploreConfig config) =>
      request == _exploreRequest && currentExplore?.id == config.id;

  void _resetExploreState() {
    _exploreIndex = 0;
    _exploreSubTabId = exploreConfigs.isEmpty
        ? null
        : (exploreConfigs.first.subTabs.isEmpty
              ? null
              : exploreConfigs.first.subTabs.first.id);
    _exploreCards = const [];
    _schedule = const {};
    _exploreLoading = false;
    _exploreLoadingMore = false;
    _exploreError = null;
    _exploreHasMore = false;
    _exploreRequest++;
  }

  void _resetCategoryState() {
    _categoryIndex = 0;
    _categoryGroups = null;
    _filters = const {};
    _pathStack = const [DirectoryCrumb(label: '全部文件夹')];
    _categoryCards = const [];
    _categoryLoading = false;
    _categoryLoadingMore = false;
    _categoryError = null;
    _categoryHasMore = false;
    _categoryRequest++;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
