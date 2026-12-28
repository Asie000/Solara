import '../discovery/discovery_models.dart';
import '../discovery/stream_cache.dart';
import 'plugin_models.dart';
import 'plugin_runtime.dart';

class PluginSource implements VideoDiscoverySource, SearchableVideoSource {
  PluginSource(this.runtime, {this.cache});

  final PluginRuntime runtime;
  final StreamCacheStore? cache;

  PluginManifest get manifest => runtime.manifest;

  @override
  String get sourceKey => runtime.sourceKey;

  @override
  String get name => manifest.name;

  @override
  List<ExploreConfig> get exploreConfigs => manifest.exploreConfigs;

  @override
  List<CategoryConfig> get categoryConfigs => manifest.categoryConfigs;

  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async {
    final raw = await runtime.call('getCategories', [categoryId]);
    if (raw == null) {
      for (final config in manifest.categoryConfigs) {
        if (config.id == categoryId) {
          return config.groups;
        }
      }
      return const [];
    }
    return [
      for (final item in _list(raw))
        if (item is Map) FilterGroup.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  @override
  Future<PagedResult<VideoCard>> getExplore({
    required String exploreId,
    String? subTabId,
    int page = 1,
    String? cursor,
  }) async {
    final config = _exploreById(exploreId);
    final raw = await runtime.call('getExplore', [
      {
        'exploreId': exploreId,
        'subTabId': subTabId,
        'page': page,
        'cursor': cursor,
      },
    ]);
    return _parsePaged(
      raw,
      defaultAspect: config?.aspectRatio ?? CardAspectRatio.wide,
      fallbackPage: page,
    );
  }

  @override
  Future<Map<int, List<VideoCard>>> getSchedule({
    required String exploreId,
  }) async {
    final config = _exploreById(exploreId);
    final raw = await runtime.call('getSchedule', [
      {'exploreId': exploreId},
    ]);
    final result = <int, List<VideoCard>>{
      for (var day = 1; day <= 7; day++) day: <VideoCard>[],
    };
    if (raw is! Map) {
      return result;
    }
    for (var day = 1; day <= 7; day++) {
      final value = raw[day] ?? raw[day.toString()] ?? raw['$day'];
      if (value is List) {
        result[day] = [
          for (final item in value)
            if (item is Map)
              VideoCard.fromJson(
                normalizePluginCardJson(
                  Map<String, dynamic>.from(item),
                  sourceKey,
                  defaultAspect: config?.aspectRatio ?? CardAspectRatio.wide,
                ),
              ),
        ];
      }
    }
    return result;
  }

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async {
    final config = _categoryById(categoryId);
    final raw = await runtime.call('getCategory', [
      {
        'categoryId': categoryId,
        'filters': filters,
        'path': path,
        'page': page,
        'cursor': cursor,
      },
    ]);
    return _parsePaged(
      raw,
      defaultAspect: config?.aspectRatio ?? CardAspectRatio.wide,
      fallbackPage: page,
    );
  }

  Future<PluginVideoDetail?> getDetail(String videoId) async {
    final cached = cache?.read(
      sourceKey: sourceKey,
      videoId: videoId,
      episodeId: 'detail',
    );
    if (cached != null) {
      try {
        return PluginVideoDetail.fromJson(cached);
      } catch (_) {
        cache?.evict(
          sourceKey: sourceKey,
          videoId: videoId,
          episodeId: 'detail',
        );
      }
    }
    final raw = await runtime.call('getDetail', [videoId]);
    if (raw is! Map) {
      return null;
    }
    final map = Map<String, dynamic>.from(raw);
    if (!map.containsKey('playLines') &&
        !map.containsKey('lines') &&
        !map.containsKey('play_lines')) {
      final playUrl = map['url']?.toString() ?? map['playUrl']?.toString();
      if (playUrl != null && playUrl.isNotEmpty) {
        map['playLines'] = [
          {
            'name': map['lineName']?.toString() ?? '默认线路',
            'episodes': [
              {'name': map['episodeName']?.toString() ?? '正片', 'url': playUrl},
            ],
          },
        ];
      }
    }
    final detail = PluginVideoDetail.fromJson(map);
    cache?.write(
      sourceKey: sourceKey,
      videoId: videoId,
      episodeId: 'detail',
      payload: detail.toJson(),
    );
    return detail;
  }

  @override
  Future<List<VideoCard>> search(
    String keyword, {
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    final raw = await runtime.call('search', [
      {'keyword': keyword, 'page': page, 'filters': filters},
    ]);
    final parsed = _parsePaged(raw, fallbackPage: page);
    return parsed.items;
  }

  Future<bool?> checkLogin() async {
    final result = await runtime.call('checkLogin', const []);
    if (result == null) {
      return null;
    }
    if (result is bool) {
      return result;
    }
    if (result is Map) {
      final map = Map<String, dynamic>.from(result);
      final value = map['loggedIn'] ?? map['ok'] ?? map['isLogin'];
      return value is bool ? value : null;
    }
    return null;
  }

  PagedResult<VideoCard> _parsePaged(
    dynamic raw, {
    CardAspectRatio defaultAspect = CardAspectRatio.wide,
    required int fallbackPage,
  }) {
    if (raw == null) {
      return const PagedResult(items: [], hasMore: false);
    }
    List<dynamic> rawItems = const [];
    var hasMore = false;
    int? nextPage;
    String? nextCursor;
    if (raw is List) {
      rawItems = raw;
    } else if (raw is Map) {
      rawItems = _list(raw['items'] ?? raw['cards'] ?? raw['list']);
      hasMore = raw['hasMore'] == true || raw['has_more'] == true;
      nextPage = _asInt(raw['nextPage'] ?? raw['next_page']);
      nextCursor =
          raw['nextCursor']?.toString() ?? raw['next_cursor']?.toString();
      if ((nextCursor ?? '').isEmpty) {
        nextCursor = null;
      }
      if (!hasMore && (nextPage != null || nextCursor != null)) {
        hasMore = true;
      }
    }
    final items = <VideoCard>[];
    for (final item in rawItems) {
      if (item is! Map) {
        continue;
      }
      final photo = Map<String, dynamic>.from(item);
      final normalized = normalizePluginCardJson(
        photo,
        sourceKey,
        defaultAspect: defaultAspect,
      );
      if ((normalized['title']?.toString() ?? '').isEmpty &&
          (normalized['coverUrl']?.toString() ?? '').isEmpty &&
          (normalized['videoId']?.toString() ?? '').isEmpty) {
        continue;
      }
      items.add(VideoCard.fromJson(normalized));
    }
    if (hasMore && nextPage == null && nextCursor == null && items.isNotEmpty) {
      nextPage = fallbackPage + 1;
    }
    return PagedResult(
      items: items,
      hasMore: hasMore,
      nextPage: nextPage,
      nextCursor: nextCursor,
    );
  }

  ExploreConfig? _exploreById(String id) {
    for (final config in exploreConfigs) {
      if (config.id == id) {
        return config;
      }
    }
    return null;
  }

  CategoryConfig? _categoryById(String id) {
    for (final config in categoryConfigs) {
      if (config.id == id) {
        return config;
      }
    }
    return null;
  }

  static List<dynamic> _list(dynamic value) {
    if (value is List) {
      return value;
    }
    return const [];
  }

  static int? _asInt(dynamic value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString() ?? '');
  }
}
