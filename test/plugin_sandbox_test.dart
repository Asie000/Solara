import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/plugins/plugin_manager.dart';
import 'package:solara/src/plugins/plugin_repository.dart';
import 'package:solara/src/plugins/plugin_source.dart';
import 'package:solara/src/plugins/ytdlp_bridge.dart';

void main() {
  final builtPlugin = File(
    p.absolute(
      p.join(
        'build',
        'windows',
        'x64',
        'runner',
        'Debug',
        'flutter_qjs_plugin.dll',
      ),
    ),
  );
  final canRunQuickJs = builtPlugin.existsSync();
  Directory? temporaryDirectory;
  Directory? originalDirectory;
  setUpAll(() {
    if (!canRunQuickJs) {
      return;
    }
    originalDirectory = Directory.current;
    temporaryDirectory = Directory.systemTemp.createTempSync(
      'solara-qjs-library-',
    );
    builtPlugin.copySync(
      p.join(temporaryDirectory!.path, 'flutter_qjs_plugin.dll'),
    );
    Directory.current = temporaryDirectory!;
  });
  tearDownAll(() {
    if (originalDirectory != null) {
      Directory.current = originalDirectory!;
    }
    try {
      temporaryDirectory?.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps loaded DLL modules locked until the test process exits.
    }
  });

  test(
    'QuickJS plugin sandbox exposes host bridges and video protocol',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'solara-plugin-test-',
      );
      addTearDown(() {
        if (directory.existsSync()) {
          directory.deleteSync(recursive: true);
        }
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      String? seenCookie;
      server.listen((request) async {
        if (request.uri.path == '/api/data') {
          seenCookie = request.headers.value(HttpHeaders.cookieHeader);
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'answer': 42}));
        } else if (request.uri.path == '/page') {
          request.response.headers.contentType = ContentType.html;
          request.response.write(
            '<html><body><h1>Solara</h1>'
            '<a class="episode" data-id="7">第一集</a></body></html>',
          );
        } else if (request.uri.path == '/video.mp4') {
          request.response.headers.contentType = ContentType('video', 'mp4');
          request.response.add([1, 2, 3, 4]);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });

      final databases = SolaraDatabases.open(directory.path);
      addTearDown(databases.dispose);
      final repository = PluginRepository(databases);
      final manager = PluginManager(
        repository: repository,
        allowPrivateNetwork: true,
      );
      addTearDown(manager.dispose);
      final origin = 'http://${server.address.address}:${server.port}';
      final script =
          '''
Solara.registerSource({
  key: "js-test",
  name: "JS 测试源",
  version: "1.2.3",
  explore: [
    { id: "feed", title: "测试榜单", type: "feed", aspectRatio: "16:9" }
  ],
  categories: [
    {
      id: "filter",
      title: "筛选",
      mode: "filter",
      aspectRatio: "2:3",
      isDynamic: true
    }
  ],
  async getCategories(categoryId) {
    return [{
      key: "type",
      label: "分类",
      defaultValue: "all",
      options: [
        { value: "all", label: "全部" },
        { value: "movie", label: "电影" }
      ]
    }];
  },
  async getExplore(request) {
    if (request.page === 1) {
      Host.cookie.set("$origin/api/data", [{
        name: "session",
        value: "abc123",
        path: "/"
      }]);
    }
    const response = await Host.http("$origin/api/data");
    const data = JSON.parse(response.body);
    const doc = Host.html(await Host.http("$origin/page").then((res) => res.body));
    const title = doc.querySelector("h1").text;
    const link = doc.querySelector("a.episode");
    const digest = Host.crypto.md5("abc");
    const previous = Host.kv.get("counter", 0);
    Host.kv.set("counter", previous + 1);
    return {
      items: [{
        videoId: link.attr("data-id"),
        title: title + " " + data.answer,
        coverUrl: "",
        author: digest,
        statusBadge: "第" + Host.kv.get("counter") + "次",
        payload: { episodeText: link.text }
      }],
      hasMore: true,
      nextPage: 2
    };
  },
  async getCategory(request) {
    return {
      items: [{
        videoId: "movie-" + (request.filters.type || "all"),
        title: "竖版电影",
        coverUrl: "",
        payload: { cursor: request.cursor }
      }],
      hasMore: false,
      nextCursor: null
    };
  },
  async getDetail(id) {
    return {
      title: "详情 " + id,
      description: "来自 QuickJS",
      baseUrl: "$origin/",
      playLines: [{
        name: "代理线路",
        episodes: [{ name: "第一集", url: "/video.mp4" }]
      }]
    };
  }
});
''';

      final source = await manager.installScript(script);
      expect(source, isA<PluginSource>());
      expect(source.name, 'JS 测试源');
      expect(source.manifest.version, '1.2.3');
      expect(source.exploreConfigs.single.id, 'feed');
      expect(source.categoryConfigs.single.aspectRatio, CardAspectRatio.poster);

      final groups = await source.getCategories('filter');
      expect(groups.single.options, hasLength(2));

      final firstPage = await source.getExplore(exploreId: 'feed');
      final card = firstPage.items.single;
      expect(card.title, 'Solara 42');
      expect(card.videoId, '7');
      expect(card.author, '900150983cd24fb0d6963f7d28e17f72');
      expect(card.statusBadge, '第1次');
      expect(card.payload['episodeText'], '第一集');
      expect(firstPage.hasMore, isTrue);
      expect(firstPage.nextPage, 2);
      expect(seenCookie, 'session=abc123');

      await source.getExplore(exploreId: 'feed', page: 2);
      expect(seenCookie, 'session=abc123');

      final category = await source.getCategory(
        categoryId: 'filter',
        filters: const {'type': 'movie'},
      );
      expect(category.items.single.aspectRatio, CardAspectRatio.poster);
      expect(category.items.single.videoId, 'movie-movie');

      final detail = await source.getDetail('7');
      expect(detail?.description, '来自 QuickJS');
      expect(detail?.playLines.single.episodes.single.url, '/video.mp4');
      expect(
        repository.getKv('js-test', 'counter'),
        2,
        reason: 'KV survives across plugin callbacks',
      );

      await manager.dispose();
      final reloadedManager = PluginManager(
        repository: repository,
        allowPrivateNetwork: true,
      );
      addTearDown(reloadedManager.dispose);
      final loaded = await reloadedManager.loadAll();
      expect(loaded.single.sourceKey, 'js-test');
      final persisted = await loaded.single.getDetail('8');
      expect(persisted?.title, '详情 8');
      expect(
        loaded.single.runtime.repository.cookieHeaderFor(
          'js-test',
          Uri.parse('$origin/video.mp4'),
        ),
        'session=abc123',
      );

      await reloadedManager.remove('js-test');
      expect(repository.listSources(), isEmpty);
    },
    skip: canRunQuickJs
        ? false
        : 'Run "flutter build windows --debug" before plugin runtime tests.',
  );

  test(
    'plugin HTTP blocks SSRF, cookies enforce domain scope, yt-dlp omits cookies',
    () async {
      final directory = Directory.systemTemp.createTempSync('solara-sec-test-');
      addTearDown(() {
        try {
          if (directory.existsSync()) directory.deleteSync(recursive: true);
        } on FileSystemException {
          // Locked SQLite file cleanup is handled by the OS on process exit.
        }
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var apiHits = 0;
      server.listen((request) async {
        if (request.uri.path == '/setcookie') {
          request.response.headers.add(
            'set-cookie',
            'cross=1; Domain=other.test; Path=/',
          );
          request.response.headers.add(
            'set-cookie',
            'hostonly=2; Path=/',
          );
          request.response.write('{"ok":true}');
        } else if (request.uri.path == '/api') {
          apiHits++;
          request.response.write('{"ok":true}');
        }
        await request.response.close();
      });

      final databases = SolaraDatabases.open(directory.path);
      addTearDown(databases.dispose);
      final repository = PluginRepository(databases);
      final port = server.port;
      final script =
          'Solara.registerSource({'
          'key: "sec-test", name: "Sec", version: "1",'
          'explore: [{id: "feed", title: "T", type: "feed"}],'
          'async getExplore(request) {'
          '  if (request.mode === "ssrf") {'
          '    const r = await Host.http("http://127.0.0.1:" + request.port + "/api");'
          '    const r2 = await Host.http("http://2130706433:" + request.port + "/api");'
          '    return {status: r.status, error: r.error, status2: r2.status};'
          '  }'
          '  if (request.mode === "cookie") {'
          '    Host.cookie.set("https://alpha.example.com/", ['
          '      {name: "cross", value: "1", domain: "beta.example.com"},'
          '      {name: "tld", value: "1", domain: "com"},'
          '      {name: "parent", value: "2", domain: "example.com"},'
          '      {name: "self", value: "3"}'
          '    ]);'
          '    return {got: Host.cookie.get("https://alpha.example.com/").length};'
          '  }'
          '  if (request.mode === "fetchcookie") {'
          '    const r = await Host.http("http://127.0.0.1:" + request.port + "/setcookie");'
          '    return {status: r.status};'
          '  }'
          '  if (request.mode === "ytdlp") {'
          '    return await Host.bridge.ytDlp("http://127.0.0.1:" + request.port + "/watch");'
          '  }'
          '  return {};'
          '}'
          '});';

      final defaultManager = PluginManager(repository: repository);
      addTearDown(defaultManager.dispose);
      final source = await defaultManager.createDraftSource(
        script,
        expectedSourceKey: 'sec-test',
      );
      final ssrf = await source.runtime.call('getExplore', [
        {'mode': 'ssrf', 'port': port},
      ]) as Map;
      expect(ssrf['status'], 0);
      expect(ssrf['status2'], 0);
      expect(apiHits, 0, reason: 'Loopback requests must be blocked before connecting');

      final cookieResult = await source.runtime.call('getExplore', [
        {'mode': 'cookie'},
      ]) as Map;
      expect(cookieResult['got'], 2);
      final betaHeader = repository.cookieHeaderFor(
        'sec-test',
        Uri.parse('https://beta.example.com/'),
      );
      // The cookie scoped to beta.example.com was rejected; only the
      // legitimate example.com parent-domain cookie is sent to this subdomain.
      expect(betaHeader, isNot(contains('cross=')));
      expect(
        repository.cookieHeaderFor(
          'sec-test',
          Uri.parse('https://unrelated.test/'),
        ),
        isNull,
      );
      expect(
        repository.cookieHeaderFor(
          'sec-test',
          Uri.parse('https://alpha.example.com/'),
        ),
        allOf(contains('parent=2'), contains('self=3')),
      );

      final fakeYtDlp = _RecordingYtDlpBridge();
      final localManager = PluginManager(
        repository: repository,
        allowPrivateNetwork: true,
        ytDlpBridge: fakeYtDlp,
      );
      addTearDown(localManager.dispose);
      final localSource = await localManager.createDraftSource(
        script,
        expectedSourceKey: 'sec-test',
      );
      final fetched = await localSource.runtime.call('getExplore', [
        {'mode': 'fetchcookie', 'port': port},
      ]) as Map;
      expect(fetched['status'], 200);
      final localHeader = repository.cookieHeaderFor(
        'sec-test',
        Uri.parse('http://127.0.0.1:$port/'),
      );
      expect(localHeader, contains('hostonly=2'));
      expect(localHeader, isNot(contains('cross=')));
      expect(
        repository.cookieHeaderFor(
          'sec-test',
          Uri.parse('http://other.test/'),
        ),
        isNull,
      );

      final ytdlpResult = await localSource.runtime.call('getExplore', [
        {'mode': 'ytdlp', 'port': port},
      ]) as Map;
      expect(ytdlpResult['title'], 'fake');
      expect(fakeYtDlp.lastIncludeCookies, isFalse);

      if (Platform.isWindows) {
        final rawCookies = databases.userData.database.select(
          'SELECT value FROM plugin_cookies',
        );
        expect(rawCookies, isNotEmpty);
        for (final row in rawCookies) {
          expect((row['value'] as String).startsWith('dpapi:'), isTrue);
        }
      }
      await localSource.runtime.dispose();
      await source.runtime.dispose();
    },
    skip: canRunQuickJs
        ? false
        : 'Run "flutter build windows --debug" before plugin runtime tests.',
  );
}

class _RecordingYtDlpBridge extends YtDlpBridge {
  bool? lastIncludeCookies;

  @override
  bool get available => true;

  @override
  Future<Map<String, dynamic>> dumpJson(
    String target, {
    bool flatPlaylist = false,
    bool includeCookies = true,
    Duration timeout = YtDlpBridge.defaultTimeout,
  }) async {
    lastIncludeCookies = includeCookies;
    return {'title': 'fake'};
  }
}
