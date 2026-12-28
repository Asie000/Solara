import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/discovery/discovery_cache.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/discovery/discovery_service.dart';

class _CountingSource implements VideoDiscoverySource {
  int categoryCalls = 0;
  int exploreCalls = 0;
  int categoryPageCalls = 0;

  @override
  String get sourceKey => 'test';

  @override
  String get name => '测试源';

  @override
  List<ExploreConfig> get exploreConfigs => const [
    ExploreConfig(id: 'ranking', title: '榜单'),
  ];

  @override
  List<CategoryConfig> get categoryConfigs => const [
    CategoryConfig(id: 'filter', title: '筛选', isDynamic: true),
  ];

  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async {
    categoryCalls++;
    return const [
      FilterGroup(
        key: 'sort',
        label: '排序',
        defaultValue: 'new',
        options: [FilterOption(value: 'new', label: '最新')],
      ),
    ];
  }

  @override
  Future<PagedResult<VideoCard>> getExplore({
    required String exploreId,
    String? subTabId,
    int page = 1,
    String? cursor,
  }) async {
    exploreCalls++;
    return PagedResult(
      items: [
        VideoCard(
          sourceKey: sourceKey,
          videoId: 'v$page',
          title: '视频 $page',
          coverUrl: '',
        ),
      ],
      hasMore: page < 2,
      nextPage: page < 2 ? page + 1 : null,
    );
  }

  @override
  Future<Map<int, List<VideoCard>>> getSchedule({
    required String exploreId,
  }) async => const {1: []};

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async {
    categoryPageCalls++;
    return PagedResult(
      items: [
        VideoCard(
          sourceKey: sourceKey,
          videoId: 'category-$page',
          title: '筛选结果 $page',
          coverUrl: '',
        ),
      ],
      hasMore: page < 2,
      nextPage: page < 2 ? page + 1 : null,
    );
  }
}

void main() {
  test(
    'caches dynamic schemas and feeds with TTL and respects refresh',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'solara-discovery-test-',
      );
      addTearDown(() {
        if (directory.existsSync()) {
          directory.deleteSync(recursive: true);
        }
      });
      final databases = SolaraDatabases.open(directory.path);
      addTearDown(databases.dispose);
      var now = DateTime(2026, 12, 21, 10);
      final cache = DiscoveryCacheStore(databases: databases, clock: () => now);
      final source = _CountingSource();
      final service = DiscoveryService(providers: [source], cache: cache);

      final firstGroups = await service.getCategories(source, 'filter');
      final cachedGroups = await service.getCategories(source, 'filter');
      expect(firstGroups.single.key, 'sort');
      expect(cachedGroups.single.key, 'sort');
      expect(source.categoryCalls, 1);

      now = now.add(const Duration(hours: 25));
      await service.getCategories(source, 'filter');
      expect(source.categoryCalls, 2);

      final config = source.exploreConfigs.single;
      await service.getExplore(provider: source, config: config);
      await service.getExplore(provider: source, config: config);
      expect(source.exploreCalls, 1);
      await service.getExplore(provider: source, config: config, refresh: true);
      expect(source.exploreCalls, 2);
      await service.getExplore(provider: source, config: config, page: 2);
      expect(source.exploreCalls, 3);

      final category = source.categoryConfigs.single;
      await service.getCategory(
        provider: source,
        config: category,
        filters: const {'b': '2', 'a': '1'},
      );
      await service.getCategory(
        provider: source,
        config: category,
        filters: const {'a': '1', 'b': '2'},
      );
      expect(source.categoryPageCalls, 1);
    },
  );
}
