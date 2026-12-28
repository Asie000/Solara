import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/discovery/discovery_cache.dart';
import 'package:solara/src/discovery/discovery_controller.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/discovery/discovery_service.dart';
import 'package:solara/src/discovery/pinned_category_repository.dart';
import 'package:solara/src/media/danmaku.dart';
import 'package:solara/src/proxy/stream_proxy.dart';
import 'package:solara/src/services/library_controller.dart';
import 'package:solara/src/services/library_scanner.dart';
import 'package:solara/src/ui/categories_page.dart';
import 'package:solara/src/ui/search_page.dart';

import 'support/fakes.dart';

void main() {
  test('danmaku settings serialize and match blocked keywords', () {
    final settings = DanmakuSettings.fromJson({
      'enabled': false,
      'opacity': 0.55,
      'fontSize': 25,
      'blockedKeywords': ['剧透', ' 广告 ', ''],
    });
    expect(settings.enabled, isFalse);
    expect(settings.opacity, 0.55);
    expect(settings.fontSize, 25);
    expect(settings.blockedKeywords, ['剧透', '广告']);
    expect(settings.blocks('这里包含剧透内容'), isTrue);
    expect(settings.blocks('正常弹幕'), isFalse);

    final restored = DanmakuSettings.fromJson(settings.toJson());
    expect(restored.toJson(), settings.toJson());
  });

  testWidgets('aggregate search loads the next page and appends results', (
    tester,
  ) async {
    final context = await _pumpContext(tester, _PagedSearchSource());
    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          controller: context.controller,
          discovery: context.discovery,
          proxy: context.proxy,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '星海');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    expect(find.text('第一页结果'), findsOneWidget);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('第二页结果'), findsOneWidget);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('加载更多'), findsNothing);
  });

  testWidgets('directory results expose load-more pagination', (tester) async {
    final context = await _pumpContext(tester, _PagedDirectorySource());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CategoriesPage(
            controller: context.controller,
            discovery: context.discovery,
            proxy: context.proxy,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('page-1.mp4'), findsOneWidget);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('page-2.mp4'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
  });
}

Future<_TestContext> _pumpContext(
  WidgetTester tester,
  VideoDiscoverySource source,
) async {
  final root = Directory.systemTemp.createTempSync('solara-p0-ui-');
  addTearDown(() {
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });
  final databases = SolaraDatabases.open(p.join(root.path, 'data'));
  addTearDown(databases.dispose);
  final repository = LibraryRepository(databases);
  final controller = LibraryController(
    repository: repository,
    scanner: LibraryScanner(
      repository: repository,
      inspector: FakeMediaInspector(),
      thumbnailDirectory: p.join(root.path, 'thumbs'),
    ),
  );
  addTearDown(controller.dispose);
  final discovery = DiscoveryController(
    service: DiscoveryService(
      providers: [source],
      cache: DiscoveryCacheStore(databases: databases),
    ),
    pinnedCategories: PinnedCategoryRepository(databases),
  );
  addTearDown(discovery.dispose);
  final proxy = StreamProxyService();
  addTearDown(proxy.dispose);
  return _TestContext(
    controller: controller,
    discovery: discovery,
    proxy: proxy,
  );
}

class _TestContext {
  const _TestContext({
    required this.controller,
    required this.discovery,
    required this.proxy,
  });

  final LibraryController controller;
  final DiscoveryController discovery;
  final StreamProxyService proxy;
}

class _PagedSearchSource implements SearchableVideoSource {
  @override
  String get sourceKey => 'paged';
  @override
  String get name => '分页源';
  @override
  List<ExploreConfig> get exploreConfigs => const [];
  @override
  List<CategoryConfig> get categoryConfigs => const [];
  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async => const [];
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
  }) async => const {};
  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async => const PagedResult(items: [], hasMore: false);

  @override
  Future<List<VideoCard>> search(String keyword, {int page = 1}) async {
    if (page > 2) return const [];
    return [
      VideoCard(
        sourceKey: sourceKey,
        videoId: 'p$page',
        title: page == 1 ? '第一页结果' : '第二页结果',
        coverUrl: '',
      ),
    ];
  }
}

class _PagedDirectorySource implements VideoDiscoverySource {
  @override
  String get sourceKey => 'directory';
  @override
  String get name => '目录源';
  @override
  List<ExploreConfig> get exploreConfigs => const [];
  @override
  List<CategoryConfig> get categoryConfigs => const [
    CategoryConfig(id: 'files', title: '文件', mode: CategoryMode.directory),
  ];
  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async => const [];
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
  }) async => const {};

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async {
    if (page > 2) return const PagedResult(items: [], hasMore: false);
    return PagedResult(
      items: [
        VideoCard(
          sourceKey: sourceKey,
          videoId: 'page-$page',
          title: 'page-$page.mp4',
          coverUrl: '',
          payload: {'remotePath': '/page-$page.mp4'},
        ),
      ],
      hasMore: page == 1,
      nextPage: page == 1 ? 2 : null,
    );
  }
}
