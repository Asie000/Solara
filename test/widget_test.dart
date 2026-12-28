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
import 'package:solara/src/discovery/pinned_category_repository.dart';
import 'package:solara/src/proxy/stream_proxy.dart';
import 'package:solara/src/services/library_controller.dart';
import 'package:solara/src/services/library_scanner.dart';
import 'package:solara/src/theme/solara_theme.dart';
import 'package:solara/src/ui/app_shell.dart';
import 'package:solara/src/ui/search_page.dart';

import 'support/fakes.dart';

void main() {
  testWidgets(
    'Venera shell navigates home, library, explore, categories and settings',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final root = Directory.systemTemp.createTempSync('solara-widget-test-');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final media = Directory(p.join(root.path, 'media'))..createSync();
      for (final name in [
        'Big_Buck_Bunny.mp4',
        'Sintel.mp4',
        'Jellyfish.mp4',
        'Coastline.mp4',
      ]) {
        File(p.join(media.path, name)).writeAsBytesSync([1, 2, 3, 4]);
      }
      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      final repository = LibraryRepository(databases);
      final scanner = LibraryScanner(
        repository: repository,
        inspector: FakeMediaInspector(),
        thumbnailDirectory: p.join(root.path, 'data', 'thumbnails'),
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
      addTearDown(controller.dispose);
      addTearDown(discovery.dispose);
      addTearDown(proxy.dispose);

      await tester.runAsync(() async {
        final folderId = await repository.registerFolder(
          path: media.path,
          name: '测试媒体',
        );
        await scanner.scanFolder(folderId);
        await controller.initialize(autoScan: false);
      });

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: controller,
          builder: (context, _) => MaterialApp(
            theme: SolaraTheme.light(),
            darkTheme: SolaraTheme.dark(),
            themeMode: controller.themeMode,
            home: AppShell(
              controller: controller,
              discoveryController: discovery,
              proxy: proxy,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('搜索片库'), findsOneWidget);
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.text('本地片库'), findsWidgets);

      await tester.tap(find.text('片库').first);
      await tester.pumpAndSettle();
      final search = find.byType(TextField);
      expect(search, findsOneWidget);
      await tester.enterText(search, 'Big');
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pumpAndSettle();
      expect(controller.query, 'Big');
      expect(controller.videos, hasLength(1));
      expect(find.text('Big Buck Bunny'), findsWidgets);

      await tester.tap(find.text('探索').first);
      await tester.pumpAndSettle();
      expect(find.text('本地榜单'), findsOneWidget);
      expect(find.text('最近更新'), findsOneWidget);
      expect(find.text('时长榜'), findsOneWidget);

      await tester.tap(find.text('分类').first);
      await tester.pumpAndSettle();
      expect(find.text('筛选'), findsOneWidget);
      expect(find.text('文件夹'), findsOneWidget);
      expect(find.text('类型'), findsOneWidget);
      expect(find.text('内容'), findsOneWidget);

      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      expect(find.text('外观'), findsWidgets);
      expect(find.text('存储'), findsOneWidget);
      expect(find.text('关于'), findsOneWidget);
      await tester.tap(find.text('跟随系统'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('深色').last);
      await tester.pumpAndSettle();
      expect(controller.themeMode, ThemeMode.dark);

      await tester.tap(find.byTooltip('返回').first);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(500, 820);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();
      expect(find.text('首页'), findsOneWidget);
      expect(find.text('搜索片库'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.collections_bookmark_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.byType(SearchPage), findsOneWidget);
    },
  );
}
