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
import 'package:solara/src/discovery/source_health.dart';
import 'package:solara/src/discovery/ytdlp_source.dart';
import 'package:solara/src/plugins/ytdlp_bridge.dart';
import 'package:solara/src/proxy/stream_proxy.dart';
import 'package:solara/src/plugins/plugin_manager.dart';
import 'package:solara/src/plugins/plugin_repository.dart';
import 'package:solara/src/theme/solara_theme.dart';
import 'package:solara/src/ui/plugin_editor_page.dart';
import 'package:solara/src/ui/source_settings_section.dart';

void main() {
  test('parses and formats MacCMS headers and batch configs', () {
    const rawHeaders = '''
# comment
Referer: https://example.com/
User-Agent: Solara/1.0
badline
''';
    final parsed = parseHeaderLines(rawHeaders);
    expect(parsed, {
      'Referer': 'https://example.com/',
      'User-Agent': 'Solara/1.0',
    });
    expect(formatHeaderLines(parsed), contains('Referer: https://example.com/'));

    final fromLines = parseMacCmsBatchConfig('''
# skip
站点A,https://a.test/api.php/provide/vod/
https://b.test/api.php/provide/vod/
''');
    expect(fromLines, hasLength(2));
    expect(fromLines[0].name, '站点A');
    expect(fromLines[1].name, 'b.test');

    final fromTvBox = parseMacCmsBatchConfig('''
{
  "sites": [
    {"key": "cms1", "name": "CMS 1", "type": 1, "api": "https://one.test/api.php/provide/vod/", "header": {"Referer": "https://one.test/"}},
    {"key": "spider", "name": "Spider", "type": 3, "api": "csp_demo"}
  ]
}
''');
    expect(fromTvBox, hasLength(1));
    expect(fromTvBox.first.sourceKey, 'maccms-cms1');
    expect(fromTvBox.first.headers['Referer'], 'https://one.test/');
  });

  test('MacCmsSourceConfig persists headers into playbackHeaders', () {
    const config = MacCmsSourceConfig(
      sourceKey: 'maccms-hdr',
      name: '带头测试',
      baseUrl: 'https://api.example.com/api.php/provide/vod/',
      headers: {'User-Agent': 'CustomUA/2.0'},
    );
    final restored = MacCmsSourceConfig.fromJson(config.toJson());
    final source = MacCmsSource.fromConfig(restored);
    addTearDown(source.close);
    expect(source.playbackHeaders['Referer'], 'https://api.example.com/');
    expect(source.playbackHeaders['User-Agent'], 'CustomUA/2.0');
  });

  test('DiscoveryController toggles source enabled state cleanly', () async {
    final root = Directory.systemTemp.createTempSync('solara-src-toggle-');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final databases = SolaraDatabases.open(p.join(root.path, 'data'));
    addTearDown(databases.dispose);
    final repository = LibraryRepository(databases);
    final macCms = MacCmsSource.fromConfig(
      const MacCmsSourceConfig(
        sourceKey: 'maccms-1',
        name: '采集站',
        baseUrl: 'https://api.test/api.php/provide/vod/',
      ),
      fetcher: (uri, headers) async => {
        'page': 1,
        'pagecount': 1,
        'total': 1,
        'class': [
          {'type_id': 1, 'type_name': '电影'},
        ],
        'list': [
          {'vod_id': 1, 'vod_name': '测试片'},
        ],
      },
    );
    addTearDown(macCms.close);
    final discovery = DiscoveryController(
      service: DiscoveryService(
        providers: [LocalDiscoverySource(repository: repository), macCms],
        cache: DiscoveryCacheStore(databases: databases),
      ),
      pinnedCategories: PinnedCategoryRepository(databases),
    );
    addTearDown(discovery.dispose);

    expect(discovery.activeProviders, hasLength(2));
    final okCheck = await SourceHealthChecker.check(macCms);
    expect(okCheck.ok, isTrue);
    expect(okCheck.summary, contains('1 分类'));

    await discovery.setSourceEnabled('maccms-1', false);
    expect(discovery.providers, hasLength(2));
    expect(discovery.activeProviders, hasLength(1));
    expect(discovery.exploreProviders, hasLength(1));
    expect(discovery.isSourceEnabled('maccms-1'), isFalse);

    await discovery.setSourceEnabled('maccms-1', true);
    expect(discovery.activeProviders, hasLength(2));
  });

  testWidgets('SourceSettingsSection filters sources by category and search', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final root = Directory.systemTemp.createTempSync('solara-src-ui-');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final databases = SolaraDatabases.open(p.join(root.path, 'data'));
    addTearDown(databases.dispose);
    final repository = LibraryRepository(databases);
    final macCms = MacCmsSource.fromConfig(
      const MacCmsSourceConfig(
        sourceKey: 'maccms-ui',
        name: '云端采集',
        baseUrl: 'https://cloud.test/api.php/provide/vod/',
      ),
      fetcher: (uri, headers) async => {'page': 1, 'pagecount': 1, 'list': []},
    );
    addTearDown(macCms.close);
    final discovery = DiscoveryController(
      service: DiscoveryService(
        providers: [LocalDiscoverySource(repository: repository), macCms],
        cache: DiscoveryCacheStore(databases: databases),
      ),
      pinnedCategories: PinnedCategoryRepository(databases),
    );
    addTearDown(discovery.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: SolaraTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SourceSettingsSection(
              discovery: discovery,
              plugins: null,
              onAddMacCms: () async {},
              onAddWebDav: () async {},
              onAddAlist: () async {},
              onEdit: (_) async {},
              onNewPlugin: () async {},
              onEditFailedPlugin: (_) async {},
              onRemoveFailedPlugin: (_) async {},
              onBatchImportMacCms: () async {},
              onExportSources: () async {},
              onImportPlugin: () async {},
              onImportPluginUrl: () async {},
              onRefreshPlugin: (_) async {},
              onToggleEnabled: (p, e) => discovery.setSourceEnabled(p.sourceKey, e),
              onManage: (_) async {},
              onRemove: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('云端采集'), findsOneWidget);
    expect(find.text('新建 JS 插件'), findsOneWidget);
    expect(find.text('批量导入源'), findsOneWidget);
    await tester.tap(find.text('MacCMS 采集 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('云端采集'), findsOneWidget);
    expect(find.text('本地片库'), findsNothing);
  });

  testWidgets('PluginEditorPage opens with starter template', (tester) async {
    final root = Directory.systemTemp.createTempSync('solara-plugin-editor-');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final databases = SolaraDatabases.open(p.join(root.path, 'data'));
    addTearDown(databases.dispose);
    final pluginRepo = PluginRepository(databases);
    final manager = PluginManager(repository: pluginRepo);
    addTearDown(manager.dispose);
    final discovery = DiscoveryController(
      service: DiscoveryService(
        providers: [LocalDiscoverySource(repository: LibraryRepository(databases))],
        cache: DiscoveryCacheStore(databases: databases),
      ),
      pinnedCategories: PinnedCategoryRepository(databases),
    );
    addTearDown(discovery.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: SolaraTheme.light(),
        home: PluginEditorPage(plugins: manager, discovery: discovery),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('新建 JS 视频插件'), findsOneWidget);
    expect(find.text('实时调试台'), findsOneWidget);
    expect(find.text('解析清单'), findsOneWidget);
    expect(find.text('安装插件'), findsOneWidget);
  });

  test('stream proxy bypasses system proxy for domestic Bilibili CDN hosts', () {
    expect(
      shouldBypassProxyForStream(
        Uri.parse('https://upos-sz-mirrorcos.bilivideo.com/test.m4s'),
      ),
      isTrue,
    );
    expect(
      shouldBypassProxyForStream(
        Uri.parse('https://b-abc.edge.mountaintoys.cn/video.mp4'),
      ),
      isTrue,
    );
    expect(
      shouldBypassProxyForStream(Uri.parse('https://www.youtube.com/watch?v=1')),
      isFalse,
    );
  });

  test('YtDlpSource skips duplicate page 2 search requests', () async {
    final source = YtDlpSource(YtDlpBridge());
    expect(await source.search('cat', page: 2), isEmpty);
  });
}
