import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/discovery/discovery_cache.dart';
import 'package:solara/src/discovery/discovery_controller.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/discovery/discovery_service.dart';
import 'package:solara/src/discovery/local_discovery_source.dart';
import 'package:solara/src/discovery/pinned_category_repository.dart';
import 'package:solara/src/services/library_scanner.dart';

import 'support/fakes.dart';

class _RaceSource implements VideoDiscoverySource {
  final completers = <String, Completer<PagedResult<VideoCard>>>{};
  bool _initialCall = true;

  @override
  String get sourceKey => 'race';

  @override
  String get name => '竞态测试';

  @override
  List<ExploreConfig> get exploreConfigs => const [
    ExploreConfig(id: 'feed', title: 'Feed'),
  ];

  @override
  List<CategoryConfig> get categoryConfigs => const [
    CategoryConfig(id: 'filter', title: '筛选'),
  ];

  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async => const [
    FilterGroup(
      key: 'mode',
      label: '模式',
      defaultValue: 'initial',
      options: [
        FilterOption(value: 'initial', label: '初始'),
        FilterOption(value: 'slow', label: '慢'),
        FilterOption(value: 'fast', label: '快'),
      ],
    ),
  ];

  @override
  Future<PagedResult<VideoCard>> getExplore({
    required String exploreId,
    String? subTabId,
    int page = 1,
    String? cursor,
  }) async => const PagedResult(items: [], hasMore: false);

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
  }) {
    if (_initialCall) {
      _initialCall = false;
      return Future.value(const PagedResult(items: [], hasMore: false));
    }
    final mode = filters['mode'] ?? 'slow';
    final completer = Completer<PagedResult<VideoCard>>();
    completers[mode] = completer;
    return completer.future;
  }
}

void main() {
  test(
    'local source serves ranking, schedule, dynamic filters and directories',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'solara-local-discovery-',
      );
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final media = Directory(p.join(root.path, 'media'))..createSync();
      for (final name in ['A.mp4', 'B.mp4', 'C.mkv']) {
        File(p.join(media.path, name)).writeAsBytesSync([1, 2, 3]);
      }
      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      final repository = LibraryRepository(databases);
      final scanner = LibraryScanner(
        repository: repository,
        inspector: FakeMediaInspector(),
        thumbnailDirectory: p.join(root.path, 'data', 'thumbs'),
      );
      final folderId = await repository.registerFolder(
        path: media.path,
        name: '测试目录',
      );
      await scanner.scanFolder(folderId);
      final source = LocalDiscoverySource(repository: repository);

      final explore = await source.getExplore(
        exploreId: 'ranking',
        subTabId: 'duration',
      );
      expect(explore.items, hasLength(3));
      expect(explore.items.first.rank, 1);
      expect(explore.items.first.payload['localVideoId'], isA<int>());

      final schedule = await source.getSchedule(exploreId: 'schedule');
      expect(schedule.keys.toSet(), {1, 2, 3, 4, 5, 6, 7});
      expect(schedule.values.expand((items) => items), hasLength(3));

      final groups = await source.getCategories('filters');
      expect(groups.first.key, 'folder');
      expect(groups.first.options, hasLength(2));
      expect(groups[1].dependsOn, 'folder');

      final filtered = await source.getCategory(
        categoryId: 'filters',
        filters: const {'folder': 'all', 'kind': 'standalone', 'sort': 'title'},
      );
      expect(filtered.items.map((item) => item.title), ['A', 'B', 'C']);

      final rootListing = await source.getCategory(categoryId: 'directories');
      expect(rootListing.items.single.isDirectory, isTrue);
      final folderListing = await source.getCategory(
        categoryId: 'directories',
        path: rootListing.items.single.payload['directoryPath'] as String,
      );
      expect(folderListing.items, hasLength(3));
      expect(folderListing.items.every((item) => !item.isDirectory), isTrue);
    },
  );

  test('pinned categories persist and soft delete', () {
    final directory = Directory.systemTemp.createTempSync('solara-pins-test-');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    final databases = SolaraDatabases.open(directory.path);
    addTearDown(databases.dispose);
    final repository = PinnedCategoryRepository(databases);
    final pin = repository.pin(
      sourceKey: 'local',
      label: '最近更新的电影',
      entryType: 'category',
      params: const {
        'filters': {'kind': 'standalone'},
      },
    );
    expect(repository.list(), hasLength(1));
    expect(repository.list().single.label, pin.label);
    repository.remove(pin.id);
    expect(repository.list(), isEmpty);
  });

  test('DiscoveryController drops stale filter responses', () async {
    final directory = Directory.systemTemp.createTempSync('solara-race-test-');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    final databases = SolaraDatabases.open(directory.path);
    addTearDown(databases.dispose);
    final source = _RaceSource();
    final service = DiscoveryService(
      providers: [source],
      cache: DiscoveryCacheStore(databases: databases),
    );
    final controller = DiscoveryController(
      service: service,
      pinnedCategories: PinnedCategoryRepository(databases),
    );
    addTearDown(controller.dispose);
    await controller.loadCategories();

    final slowFuture = controller.changeFilter('mode', 'slow');
    final fastFuture = controller.changeFilter('mode', 'fast');
    source.completers['fast']!.complete(
      PagedResult(
        items: [
          const VideoCard(
            sourceKey: 'race',
            videoId: 'fast',
            title: 'fast',
            coverUrl: '',
          ),
        ],
        hasMore: false,
      ),
    );
    await fastFuture;
    expect(controller.categoryCards.single.videoId, 'fast');

    source.completers['slow']!.complete(
      PagedResult(
        items: [
          const VideoCard(
            sourceKey: 'race',
            videoId: 'slow',
            title: 'slow',
            coverUrl: '',
          ),
        ],
        hasMore: false,
      ),
    );
    await slowFuture;
    expect(controller.categoryCards.single.videoId, 'fast');
  });
}
