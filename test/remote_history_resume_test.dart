import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/data/models.dart';
import 'package:solara/src/discovery/bilibili_models.dart';
import 'package:solara/src/discovery/bilibili_source.dart';
import 'package:solara/src/discovery/discovery_cache.dart';
import 'package:solara/src/discovery/discovery_controller.dart';
import 'package:solara/src/discovery/discovery_service.dart';
import 'package:solara/src/discovery/pinned_category_repository.dart';
import 'package:solara/src/proxy/stream_proxy.dart';
import 'package:solara/src/services/library_controller.dart';
import 'package:solara/src/services/library_scanner.dart';
import 'package:solara/src/ui/bilibili_detail_page.dart';
import 'package:solara/src/ui/history_page.dart';

import 'support/fakes.dart';

void main() {
  test('extracts remote video key even when the id contains colons', () {
    final record = WatchRecord(
      id: 1,
      videoKey: 'plugin-a:series:part-2:-123',
      sourceKey: 'plugin-a',
      episodeId: '-123',
      title: '测试',
      episodeTitle: '第二集',
      lastLineName: '线路一',
      positionMs: 5000,
      durationMs: 10000,
      watchedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    expect(record.remoteVideoKey, 'series:part-2');

    final local = WatchRecord(
      id: 2,
      videoKey: 'local:1:2',
      sourceKey: 'local',
      episodeId: '2',
      title: '本地',
      episodeTitle: '第一集',
      lastLineName: 'local',
      positionMs: 1000,
      durationMs: 5000,
      watchedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    expect(local.remoteVideoKey, isNull);
  });

  testWidgets(
    'remote history entry opens the matching source with saved resume data',
    (tester) async {
      final root = Directory.systemTemp.createTempSync(
        'solara-remote-history-',
      );
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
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
      addTearDown(controller.dispose);
      final source = _FakeBilibiliSource();
      addTearDown(source.close);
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

      await tester.runAsync(() async {
        await repository.saveRemoteWatchProgress(
          sourceKey: 'bilibili',
          videoKey: 'BV1history',
          episodeKey: '-124',
          title: '历史记录测试',
          episodeTitle: '正片',
          lineName: 'Bilibili · 720P',
          positionMs: 12000,
          durationMs: 60000,
          coverPath: 'https://example.test/cover.jpg',
        );
        await controller.initialize(autoScan: false);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: HistoryPage(
            controller: controller,
            discovery: discovery,
            proxy: proxy,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('历史记录测试'), findsOneWidget);
      await tester.tap(find.byTooltip('继续播放'));
      await tester.pumpAndSettle();

      final page = tester.widget<BilibiliDetailPage>(
        find.byType(BilibiliDetailPage),
      );
      expect(page.source.sourceKey, 'bilibili');
      expect(page.card.videoId, 'BV1history');
      expect(page.resumeEpisodeId, -124);
      expect(page.resumeLineName, 'Bilibili · 720P');
      expect(page.autoPlay, isTrue);
      expect(page.controller, same(controller));
    },
  );
}

class _FakeBilibiliSource extends BilibiliSource {
  @override
  Future<BilibiliVideoDetail?> detail(String bvid) async => null;
}
