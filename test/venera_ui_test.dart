import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/discovery/discovery_cache.dart';
import 'package:solara/src/discovery/discovery_controller.dart';
import 'package:solara/src/discovery/discovery_service.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/discovery/local_discovery_source.dart';
import 'package:solara/src/discovery/pinned_category_repository.dart';
import 'package:solara/src/proxy/stream_proxy.dart';
import 'package:solara/src/services/library_controller.dart';
import 'package:solara/src/services/library_scanner.dart';
import 'package:solara/src/theme/solara_theme.dart';
import 'package:solara/src/ui/history_page.dart';
import 'package:solara/src/ui/library_page.dart';
import 'package:solara/src/ui/search_page.dart';

import 'support/fakes.dart';

Future<({
  SolaraDatabases databases,
  LibraryRepository repository,
  LibraryController controller,
  DiscoveryController discovery,
  StreamProxyService proxy,
  Directory root,
})> _createHarness() async {
  final root = Directory.systemTemp.createTempSync('solara-venera-ui-');
  final databases = SolaraDatabases.open(p.join(root.path, 'data'));
  final repository = LibraryRepository(databases);
  final scanner = LibraryScanner(
    repository: repository,
    inspector: FakeMediaInspector(),
    thumbnailDirectory: p.join(root.path, 'thumbs'),
  );
  final controller = LibraryController(
    repository: repository,
    scanner: scanner,
  );
  final discovery = DiscoveryController(
    service: DiscoveryService(
      providers: [LocalDiscoverySource(repository: repository)],
      cache: DiscoveryCacheStore(databases: databases),
    ),
    pinnedCategories: PinnedCategoryRepository(databases),
  );
  final proxy = StreamProxyService();
  await controller.initialize(autoScan: false);
  return (
    databases: databases,
    repository: repository,
    controller: controller,
    discovery: discovery,
    proxy: proxy,
    root: root,
  );
}

void main() {
  test('theme color, card mode, badges and search history persist', () async {
    final h = await _createHarness();
    addTearDown(() {
      h.controller.dispose();
      h.discovery.dispose();
      h.proxy.dispose();
      h.databases.dispose();
      if (h.root.existsSync()) h.root.deleteSync(recursive: true);
    });

    await h.controller.setThemeColor('purple');
    await h.controller.setCardDisplayMode('detailed');
    await h.controller.setShowFavoriteStatusOnTile(false);
    await h.controller.setShowHistoryStatusOnTile(false);
    await h.controller.addSearchHistory('星际穿越');
    await h.controller.addSearchHistory('黑客帝国');
    await h.controller.addSearchHistory('星际穿越');

    expect(SolaraTheme.seedColorFor(h.controller.themeColorKey), Colors.purple);
    expect(h.controller.searchHistory, ['星际穿越', '黑客帝国']);

    final reloaded = LibraryController(
      repository: h.repository,
      scanner: h.controller.scanner,
    );
    addTearDown(reloaded.dispose);
    await reloaded.initialize(autoScan: false);

    expect(reloaded.themeColorKey, 'purple');
    expect(reloaded.isDetailedCardMode, isTrue);
    expect(reloaded.showFavoriteStatusOnTile, isFalse);
    expect(reloaded.showHistoryStatusOnTile, isFalse);
    expect(reloaded.searchHistory, ['星际穿越', '黑客帝国']);

    await reloaded.removeSearchHistory('黑客帝国');
    expect(reloaded.searchHistory, ['星际穿越']);
    await reloaded.clearSearchHistory();
    expect(reloaded.searchHistory, isEmpty);
  });

  test('continue watching includes remote entries and history deletes softly', () async {
    final h = await _createHarness();
    addTearDown(() {
      h.controller.dispose();
      h.discovery.dispose();
      h.proxy.dispose();
      h.databases.dispose();
      if (h.root.existsSync()) h.root.deleteSync(recursive: true);
    });

    await h.repository.saveRemoteWatchProgress(
      sourceKey: 'maccms-test',
      videoKey: '42',
      episodeKey: 'ep1',
      title: '远程剧集',
      episodeTitle: '第1集',
      lineName: '线路A',
      positionMs: 15000,
      durationMs: 60000,
    );
    await h.repository.saveRemoteWatchProgress(
      sourceKey: 'maccms-test',
      videoKey: '99',
      episodeKey: 'ep1',
      title: '已完成剧集',
      episodeTitle: '第1集',
      lineName: '线路A',
      positionMs: 59000,
      durationMs: 60000,
    );
    await h.controller.refresh();

    expect(h.controller.continueWatching, hasLength(1));
    expect(h.controller.continueWatching.first.record.title, '远程剧集');
    expect(h.controller.history, hasLength(2));

    await h.controller.deleteHistory(h.controller.continueWatching.first.record.id);
    expect(h.controller.history, hasLength(1));
    expect(h.controller.continueWatching, isEmpty);

    await h.controller.clearHistory();
    expect(h.controller.history, isEmpty);
  });

  testWidgets('LibraryPage toggles brief and detailed view modes', (
    tester,
  ) async {
    final h = await _createHarness();
    addTearDown(() {
      h.controller.dispose();
      h.discovery.dispose();
      h.proxy.dispose();
      h.databases.dispose();
      if (h.root.existsSync()) h.root.deleteSync(recursive: true);
    });

    final media = Directory(p.join(h.root.path, 'media'))..createSync();
    File(p.join(media.path, 'Demo_Film.mp4')).writeAsBytesSync([1, 2, 3]);
    await tester.runAsync(() async {
      final folderId = await h.repository.registerFolder(
        path: media.path,
        name: '演示',
      );
      await h.controller.scanner.scanFolder(folderId);
      await h.controller.refresh();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: SolaraTheme.light(),
        home: Scaffold(body: LibraryPage(controller: h.controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(h.controller.isDetailedCardMode, isFalse);
    await tester.tap(find.byTooltip('切换详情列表'));
    await tester.pumpAndSettle();
    expect(h.controller.isDetailedCardMode, isTrue);
    expect(find.text('Demo Film'), findsOneWidget);
    expect(find.byTooltip('切换网格视图'), findsOneWidget);
  });

  testWidgets('HistoryPage deletes single entry and clears all entries', (
    tester,
  ) async {
    final h = await _createHarness();
    addTearDown(() {
      h.controller.dispose();
      h.discovery.dispose();
      h.proxy.dispose();
      h.databases.dispose();
      if (h.root.existsSync()) h.root.deleteSync(recursive: true);
    });

    await tester.runAsync(() async {
      await h.repository.saveRemoteWatchProgress(
        sourceKey: 'maccms-a',
        videoKey: '1',
        episodeKey: 'ep1',
        title: '记录一',
        episodeTitle: '第1集',
        lineName: '默认',
        positionMs: 10000,
        durationMs: 60000,
      );
      await h.repository.saveRemoteWatchProgress(
        sourceKey: 'maccms-a',
        videoKey: '2',
        episodeKey: 'ep1',
        title: '记录二',
        episodeTitle: '第1集',
        lineName: '默认',
        positionMs: 20000,
        durationMs: 60000,
      );
      await h.controller.refresh();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: SolaraTheme.light(),
        home: HistoryPage(
          controller: h.controller,
          discovery: h.discovery,
          proxy: h.proxy,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('记录一'), findsOneWidget);
    expect(find.text('记录二'), findsOneWidget);

    await tester.tap(find.byTooltip('删除记录').first);
    await tester.pumpAndSettle();
    expect(h.controller.history, hasLength(1));

    await tester.tap(find.byTooltip('清空记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('还没有播放记录'), findsOneWidget);
  });

  testWidgets('SearchPage renders and clears persisted search history', (
    tester,
  ) async {
    final h = await _createHarness();
    addTearDown(() {
      h.controller.dispose();
      h.discovery.dispose();
      h.proxy.dispose();
      h.databases.dispose();
      if (h.root.existsSync()) h.root.deleteSync(recursive: true);
    });
    await tester.runAsync(() => h.controller.addSearchHistory('海贼王'));

    await tester.pumpWidget(
      MaterialApp(
        theme: SolaraTheme.light(),
        home: SearchPage(
          controller: h.controller,
          discovery: h.discovery,
          proxy: h.proxy,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('搜索历史'), findsOneWidget);
    expect(find.text('海贼王'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索历史'));
    await tester.pumpAndSettle();
    expect(find.text('搜索历史'), findsNothing);
  });

  testWidgets('SearchPage scope switch does not reuse stale thumbnails', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('solara-search-key-');
    final databases = SolaraDatabases.open(p.join(root.path, 'data'));
    final repository = LibraryRepository(databases);
    final controller = LibraryController(
      repository: repository,
      scanner: LibraryScanner(
        repository: repository,
        inspector: FakeMediaInspector(),
        thumbnailDirectory: p.join(root.path, 'thumbs'),
      ),
    );
    final sourceA = _StubSearchSource(
      sourceKey: 'source-a',
      name: '源A',
      cards: const [
        VideoCard(
          sourceKey: 'source-a',
          videoId: '1',
          title: 'A视频',
          coverUrl: 'https://example.test/a.jpg',
        ),
      ],
    );
    final sourceB = _StubSearchSource(
      sourceKey: 'source-b',
      name: '源B',
      cards: const [
        VideoCard(
          sourceKey: 'source-b',
          videoId: '1',
          title: 'B视频',
          coverUrl: 'https://example.test/b.jpg',
        ),
      ],
    );
    final discovery = DiscoveryController(
      service: DiscoveryService(
        providers: [sourceA, sourceB],
        cache: DiscoveryCacheStore(databases: databases),
      ),
      pinnedCategories: PinnedCategoryRepository(databases),
    );
    final proxy = StreamProxyService();
    addTearDown(() {
      controller.dispose();
      discovery.dispose();
      proxy.dispose();
      databases.dispose();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    await tester.runAsync(() => controller.initialize(autoScan: false));

    await tester.pumpWidget(
      MaterialApp(
        theme: SolaraTheme.light(),
        home: SearchPage(
          controller: controller,
          discovery: discovery,
          proxy: proxy,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'cat');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('源A').first);
    await tester.pump();
    final imgA = tester.widget<Image>(find.byType(Image));
    expect((imgA.image as NetworkImage).url, 'https://example.test/a.jpg');
    expect(imgA.gaplessPlayback, isFalse);

    await tester.tap(find.text('源B').first);
    await tester.pump();
    final imgB = tester.widget<Image>(find.byType(Image));
    expect((imgB.image as NetworkImage).url, 'https://example.test/b.jpg');
    expect(imgB.gaplessPlayback, isFalse);
    expect(imgB.key, isNot(equals(imgA.key)));
  });
}

class _StubSearchSource implements VideoDiscoverySource, SearchableVideoSource {
  const _StubSearchSource({
    required this.sourceKey,
    required this.name,
    required this.cards,
  });

  @override
  final String sourceKey;
  @override
  final String name;
  final List<VideoCard> cards;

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
  Future<List<VideoCard>> search(String keyword, {int page = 1}) async =>
      page == 1 ? cards : const [];
}
