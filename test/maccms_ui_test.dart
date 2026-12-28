import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/discovery/discovery_cache.dart';
import 'package:solara/src/discovery/discovery_controller.dart';
import 'package:solara/src/discovery/discovery_service.dart';
import 'package:solara/src/discovery/local_discovery_source.dart';
import 'package:solara/src/discovery/maccms_models.dart';
import 'package:solara/src/discovery/maccms_source.dart';
import 'package:solara/src/discovery/pinned_category_repository.dart';
import 'package:solara/src/proxy/stream_proxy.dart';
import 'package:solara/src/services/library_controller.dart';
import 'package:solara/src/services/library_scanner.dart';
import 'package:solara/src/theme/solara_theme.dart';
import 'package:solara/src/ui/explore_page.dart';

import 'support/fakes.dart';

Future<Map<String, dynamic>> _fakeFetcher(
  Uri uri,
  Map<String, String> headers,
) async {
  final query = uri.queryParameters;
  if (query['ids'] == '101') {
    return {
      'list': [
        {
          'vod_id': 101,
          'vod_name': '星海纪事',
          'vod_pic': 'https://img.test/101.jpg',
          'vod_remarks': '全12集',
          'type_name': '动漫',
          'vod_year': '2026',
          'vod_area': '中国大陆',
          'vod_score': '8.6',
          'vod_actor': '主演甲',
          'vod_director': '导演乙',
          'vod_content': '一段简介',
          'vod_play_from': '高清',
          'vod_play_url': r'第1集$https://cdn.test/101/1.m3u8#第2集$https://cdn.test/101/2.m3u8',
        },
      ],
    };
  }
  return {
    'page': 1,
    'pagecount': 1,
    'total': 1,
    'class': [
      {'type_id': 2, 'type_name': '动漫'},
    ],
    'list': [
      {
        'vod_id': 101,
        'vod_name': '星海纪事',
        'vod_pic': 'https://img.test/101.jpg',
        'vod_remarks': '全12集',
        'type_name': '动漫',
        'vod_year': '2026',
        'vod_area': '中国大陆',
        'vod_score': '8.6',
      },
    ],
  };
}

void main() {
  testWidgets('MacCMS provider can be selected on Explore and opens detail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final root = Directory.systemTemp.createTempSync('solara-maccms-ui-');
    addTearDown(() {
      if (root.existsSync()) {
        root.deleteSync(recursive: true);
      }
    });
    final databases = SolaraDatabases.open(p.join(root.path, 'data'));
    addTearDown(databases.dispose);
    final repository = LibraryRepository(databases);
    final library = LibraryController(
      repository: repository,
      scanner: LibraryScanner(
        repository: repository,
        inspector: FakeMediaInspector(),
        thumbnailDirectory: p.join(root.path, 'thumbs'),
      ),
    );
    final macCms = MacCmsSource.fromConfig(
      const MacCmsSourceConfig(
        sourceKey: 'maccms-test',
        name: '测试采集站',
        baseUrl: 'https://api.test/api.php/provide/vod/',
      ),
      fetcher: _fakeFetcher,
    );
    final discovery = DiscoveryController(
      service: DiscoveryService(
        providers: [
          LocalDiscoverySource(repository: repository),
          macCms,
        ],
        cache: DiscoveryCacheStore(databases: databases),
      ),
      pinnedCategories: PinnedCategoryRepository(databases),
    );
    final proxy = StreamProxyService();
    addTearDown(library.dispose);
    addTearDown(discovery.dispose);
    addTearDown(proxy.dispose);
    await tester.runAsync(() => library.initialize(autoScan: false));

    await tester.pumpWidget(
      MaterialApp(
        theme: SolaraTheme.light(),
        home: ExplorePage(
          controller: library,
          discovery: discovery,
          proxy: proxy,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试采集站'), findsOneWidget);

    await tester.tap(find.text('测试采集站'));
    await tester.pumpAndSettle();
    expect(discovery.exploreProvider.sourceKey, 'maccms-test');
    expect(find.text('星海纪事'), findsOneWidget);

    await tester.tap(find.text('星海纪事'));
    await tester.pumpAndSettle();
    expect(find.text('播放线路'), findsOneWidget);
    expect(find.text('高清'), findsOneWidget);
    expect(find.text('第1集'), findsOneWidget);
    expect(find.text('第2集'), findsOneWidget);
  });
}
