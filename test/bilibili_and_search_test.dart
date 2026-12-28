import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/favorite_repository.dart';
import 'package:solara/src/discovery/bilibili_client.dart';
import 'package:solara/src/discovery/bilibili_source.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/discovery/search_service.dart';
import 'package:solara/src/media/danmaku_protobuf.dart';
import 'package:solara/src/plugins/plugin_repository.dart';
import 'package:solara/src/proxy/stream_proxy.dart';

const _mixinTable = [
  46,
  47,
  18,
  2,
  53,
  8,
  23,
  32,
  15,
  50,
  10,
  31,
  58,
  3,
  45,
  35,
  27,
  43,
  5,
  49,
  33,
  9,
  42,
  19,
  29,
  28,
  14,
  39,
  12,
  38,
  41,
  13,
  37,
  48,
  7,
  16,
  24,
  55,
  40,
  61,
  26,
  17,
  0,
  1,
  60,
  51,
  30,
  4,
  22,
  25,
  54,
  21,
  56,
  59,
  6,
  63,
  57,
  62,
  11,
  36,
  20,
  34,
  44,
  52,
];

void main() {
  test('Bilibili WBI signs search, parses DASH playback and XML danmaku', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final base = 'http://${server.address.address}:${server.port}';
    final imgKey = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef';
    final subKey = '0123456789abcdefghijklmnopqrstuv';
    const wts = 1700000000;
    var searchSignature = '';
    final seenCookies = <String?>[];

    server.listen((request) async {
      seenCookies.add(request.headers.value(HttpHeaders.cookieHeader));
      final response = request.response;
      response.headers.contentType = ContentType.json;
      switch (request.uri.path) {
        case '/x/web-interface/nav':
          response.write(
            jsonEncode({
              'code': -101,
              'message': 'not login',
              'data': {
                'isLogin': true,
                'uname': '测试用户',
                'wbi_img': {
                  'img_url': '$base/bfs/wbi/$imgKey.png',
                  'sub_url': '$base/bfs/wbi/$subKey.webp',
                },
              },
            }),
          );
        case '/x/web-interface/wbi/search/type':
          searchSignature = request.uri.queryParameters['w_rid'] ?? '';
          response.write(
            jsonEncode({
              'code': 0,
              'data': {
                'result': [
                  {
                    'bvid': 'BV1test',
                    'title': '<em class="keyword">测试</em>视频',
                    'pic': '//i0.hdslb.com/test.jpg',
                    'author': 'UP主',
                    'duration': '12:34',
                    'play': 12345,
                    'tname': '科技',
                    'pubdate': 1700000000,
                  },
                ],
              },
            }),
          );
        case '/x/web-interface/view':
          response.write(
            jsonEncode({
              'code': 0,
              'data': {
                'bvid': 'BV1test',
                'title': '测试视频',
                'pic': '//i0.hdslb.com/cover.jpg',
                'desc': '描述',
                'cid': 123,
                'duration': 754,
                'tname': '科技',
                'owner': {'name': 'UP主'},
                'pages': [
                  {'cid': 123, 'page': 1, 'part': '正片', 'duration': 754},
                ],
              },
            }),
          );
        case '/x/web-interface/popular':
          response.write(
            jsonEncode({
              'code': 0,
              'data': {
                'list': [
                  {
                    'bvid': 'BVpopular',
                    'title': '热门内容',
                    'pic': '//i0.hdslb.com/popular.jpg',
                    'owner': {'name': '热门UP'},
                    'duration': 120,
                    'stat': {'view': 1000},
                  },
                ],
              },
            }),
          );
        case '/x/web-interface/ranking/region':
          response.write(
            jsonEncode({
              'code': 0,
              'data': [
                {
                  'bvid': 'BVregion',
                  'title': '分区内容',
                  'pic': 'http://i0.hdslb.com/region.jpg',
                  'author': '分区UP',
                  'duration': '03:20',
                  'play': 2000,
                },
              ],
            }),
          );
        case '/x/player/wbi/playurl':
          final fnval = request.uri.queryParameters['fnval'];
          response.write(
            jsonEncode({
              'code': 0,
              'data': {
                'timelength': 754000,
                'quality': fnval == '1' ? 64 : 32,
                if (fnval == '1')
                  'durl': [
                    {'url': '$base/progressive.mp4'},
                  ]
                else
                  'dash': {
                    'video': [
                      {
                        'baseUrl': '$base/video.m4s',
                        'bandwidth': 2000000,
                        'codecs': 'avc1.64001f',
                        'width': 1920,
                        'height': 1080,
                      },
                    ],
                    'audio': [
                      {
                        'baseUrl': '$base/audio.m4s',
                        'bandwidth': 192000,
                        'codecs': 'mp4a.40.2',
                      },
                    ],
                  },
              },
            }),
          );
        case '/123.xml':
          response.headers.contentType = ContentType(
            'application',
            'xml',
            charset: 'utf-8',
          );
          response.write(
            '<i><d p="1.25,1,25,16777215,0,0,0,0">弹幕&amp;测试</d></i>',
          );
        default:
          response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });

    final client = BilibiliClient(
      apiBase: base,
      commentBase: base,
      clock: () => DateTime.fromMillisecondsSinceEpoch(wts * 1000),
      cookieProvider: (_) => 'SESSDATA=abc',
    );
    addTearDown(client.close);

    final results = await client.search('test');
    expect(results.single.title, '测试视频');
    expect(results.single.durationSeconds, 754);
    expect(results.single.coverUrl, startsWith('https://'));
    final raw = [...imgKey.codeUnits, ...subKey.codeUnits];
    final mixin = _mixinTable
        .take(32)
        .map((index) => String.fromCharCode(raw[index]))
        .join();
    final params = <String, String>{
      'search_type': 'video',
      'keyword': 'test',
      'page': '1',
      'page_size': '30',
      'order': 'totalrank',
      'wts': '$wts',
    };
    final keys = params.keys.toList()..sort();
    final query = keys
        .map(
          (key) =>
              '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(params[key]!)}',
        )
        .join('&');
    expect(
      searchSignature,
      md5.convert(utf8.encode('$query$mixin')).toString(),
    );

    final detail = await client.detail('BV1test');
    expect(detail?.pages.single.cid, 123);
    final playback = await client.playback(bvid: 'BV1test', cid: 123);
    expect(playback.videoStreams.single.height, 1080);
    expect(playback.audioStreams.single.codecs, 'mp4a.40.2');
    expect(playback.durationSeconds, 754);
    final progressive = await client.playback(
      bvid: 'BV1test',
      cid: 123,
      dash: false,
    );
    expect(progressive.quality, 64);
    expect(progressive.progressiveUrls.single.path, '/progressive.mp4');

    final source = BilibiliSource(client: client);
    final popular = await source.getCategory(
      categoryId: 'videos',
      filters: const {'rid': '0', 'order': 'popular'},
    );
    expect(popular.items.single.videoId, 'BVpopular');
    final regional = await source.getCategory(
      categoryId: 'videos',
      filters: const {'rid': '1', 'order': 'region'},
    );
    expect(regional.items.single.videoId, 'BVregion');

    final danmaku = await client.danmaku(123);
    expect(danmaku.single.timeMs, 1250);
    expect(danmaku.single.text, '弹幕&测试');
    expect(seenCookies, everyElement('SESSDATA=abc'));
    final login = await client.loginInfo();
    expect(login.loggedIn, isTrue);
    expect(login.userName, '测试用户');
  });

  test('proxy serves inline DASH manifests from loopback', () async {
    final proxy = StreamProxyService();
    await proxy.start();
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      proxy.dispose();
      await proxy.stop();
    });
    final registered = await proxy.registerInline(content: '<MPD>test</MPD>');
    final response = await (await client.getUrl(registered.proxyUri)).close();
    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.contentType?.mimeType, 'application/dash+xml');
    expect(await utf8.decoder.bind(response).join(), '<MPD>test</MPD>');
  });

  test('decodes Bilibili danmaku protobuf elements', () {
    final elem = <int>[
      0x10, 0xc4, 0x13, // progress = 2500
      0x18, 0x01, // mode = 1
      0x28, 0xff, 0xff, 0xff, 0x07, // color = 0xffffff
      0x3a, 0x02, 0x68, 0x69, // content = "hi"
    ];
    final bytes = Uint8List.fromList([0x0a, elem.length, ...elem]);
    final parsed = parseDanmakuProtobuf(bytes).single;
    expect(parsed.timeMs, 2500);
    expect(parsed.mode, 1);
    expect(parsed.color, 0xffffff);
    expect(parsed.text, 'hi');
  });

  test(
    'aggregated search isolates provider failures and favorites use FTS',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'solara-search-test-',
      );
      addTearDown(() {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });
      final databases = SolaraDatabases.open(directory.path);
      addTearDown(databases.dispose);
      final favorites = FavoriteRepository(databases);
      final pluginRepository = PluginRepository(databases);
      pluginRepository.replaceRawCookies(
        'bilibili',
        scopeUri: Uri.parse('https://www.bilibili.com'),
        domain: '.bilibili.com',
        rawHeader: 'SESSDATA=token; bili_jct=csrf=value',
      );
      expect(
        pluginRepository.cookieHeaderFor(
          'bilibili',
          Uri.parse('https://api.bilibili.com/x/web-interface/nav'),
        ),
        'SESSDATA=token; bili_jct=csrf=value',
      );
      expect(
        favorites.toggle(
          itemType: 'video',
          itemId: 'v1',
          sourceKey: 'test',
          title: '星海漫游',
          subtitle: '科幻',
        ),
        isTrue,
      );
      expect(favorites.list(query: '星海').single.title, '星海漫游');
      favorites.remove(itemType: 'video', itemId: 'v1', sourceKey: 'test');
      expect(favorites.list(), isEmpty);

      final service = SearchService([_SearchSource(), _BrokenSearchSource()]);
      final results = await service.search('星海');
      expect(results, hasLength(2));
      expect(results.first.items.single.title, '星海漫游');
      expect(results.last.error, isNotNull);
    },
  );
}

class _SearchSource implements SearchableVideoSource {
  @override
  String get sourceKey => 'ok';
  @override
  String get name => '可用源';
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
  Future<List<VideoCard>> search(String keyword, {int page = 1}) async => [
    VideoCard(sourceKey: sourceKey, videoId: 'v1', title: '星海漫游', coverUrl: ''),
  ];
}

class _BrokenSearchSource extends _SearchSource {
  @override
  String get sourceKey => 'broken';
  @override
  String get name => '故障源';
  @override
  Future<List<VideoCard>> search(String keyword, {int page = 1}) =>
      Future.error(StateError('offline'));
}
