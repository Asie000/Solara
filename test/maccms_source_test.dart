import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/discovery/maccms_client.dart';
import 'package:solara/src/discovery/maccms_models.dart';
import 'package:solara/src/discovery/maccms_source.dart';

void main() {
  test(
    'MacCMS source maps feeds, dynamic categories, search and play lines',
    () async {
      final requested = <Uri>[];
      Future<Map<String, dynamic>> fetcher(
        Uri uri,
        Map<String, String> headers,
      ) async {
        requested.add(uri);
        final query = uri.queryParameters;
        if (query['wd'] != null) {
          return {
            'page': 1,
            'pagecount': 1,
            'total': 1,
            'list': [
              _summaryMap(id: 909, name: '搜索命中', tid: '2', typeName: '动漫'),
            ],
          };
        }
        if (query['ids'] == '101') {
          final detail = _summaryMap(
            id: 101,
            name: '星海纪事',
            tid: '2',
            typeName: '动漫',
          );
          detail.addAll({
            'vod_actor': '主演甲,主演乙',
            'vod_director': '导演丙',
            'vod_content': '<p>第一段<br/>第二段 &amp; 更多</p>',
            'vod_play_from': '高清\$\$\$备用',
            'vod_play_url':
                '第1集\$https://cdn.test/hls/101/index.m3u8#第2集\$ep2.mp4\$\$\$'
                '线路二第1集\$https://backup.test/101.m3u8',
          });
          return {
            'list': [detail],
          };
        }
        if (query['t'] == '2') {
          return {
            'page': 1,
            'pagecount': 1,
            'total': 1,
            'list': [
              _summaryMap(id: 202, name: '分类命中', tid: '2', typeName: '动漫'),
            ],
            'class': _classes(),
          };
        }
        final page = int.parse(query['pg'] ?? '1');
        return {
          'page': page,
          'pagecount': 2,
          'limit': 1,
          'total': 2,
          'class': _classes(),
          'list': [
            if (page == 1)
              _summaryMap(id: 101, name: '星海纪事', tid: '2', typeName: '动漫')
            else
              _summaryMap(id: 102, name: '第二页影片', tid: '1', typeName: '电影'),
          ],
        };
      }

      final source = MacCmsSource.fromConfig(
        const MacCmsSourceConfig(
          sourceKey: 'maccms-test',
          name: '测试采集站',
          baseUrl: 'https://api.test/api.php/provide/vod/',
        ),
        fetcher: fetcher,
      );

      final first = await source.getExplore(exploreId: 'latest');
      expect(first.items, hasLength(1));
      expect(first.hasMore, isTrue);
      expect(first.nextPage, 2);
      final card = first.items.single;
      expect(card.title, '星海纪事');
      expect(card.aspectRatio, CardAspectRatio.poster);
      expect(card.author, '动漫');
      expect(card.statusBadge, '更新至12集');
      expect(card.statText, contains('2026'));
      expect(card.payload['macCmsId'], 101);

      final second = await source.getExplore(exploreId: 'latest', page: 2);
      expect(second.items.single.title, '第二页影片');
      expect(second.hasMore, isFalse);

      final groups = await source.getCategories('catalog');
      expect(groups.single.key, 'type');
      expect(groups.single.options.map((option) => option.label), [
        '全部',
        '电影',
        '动漫',
        '电视剧',
      ]);

      final filtered = await source.getCategory(
        categoryId: 'catalog',
        filters: const {'type': '2'},
      );
      expect(filtered.items.single.title, '分类命中');
      expect(requested.any((uri) => uri.queryParameters['t'] == '2'), isTrue);

      final search = await source.search('测试');
      expect(search.single.title, '搜索命中');
      expect(requested.any((uri) => uri.queryParameters['wd'] == '测试'), isTrue);

      final detail = await source.detail(101);
      expect(detail, isNotNull);
      expect(detail!.description, '第一段\n第二段 & 更多');
      expect(detail.playLines, hasLength(2));
      expect(detail.playLines.first.name, '高清');
      expect(detail.playLines.first.episodes, hasLength(2));
      expect(detail.playLines.first.episodes.first.name, '第1集');
      expect(
        detail.playLines.first.episodes.first.url,
        'https://cdn.test/hls/101/index.m3u8',
      );

      expect(
        source.resolvePlaybackUri('ep2.mp4').toString(),
        'https://api.test/api.php/provide/vod/ep2.mp4',
      );
      expect(source.playbackHeaders['Referer'], 'https://api.test/');
    },
  );

  test('decodes BOM, JSONP wrappers and accepts escaped dollar separators', () {
    expect(decodeMacCmsJson('\uFEFF{"list":[]}')['list'], isEmpty);
    expect(decodeMacCmsJson('callback({"page":1,"list":[]});')['page'], 1);
    final lines = parseMacCmsPlayLines(
      playFrom: r'line-one',
      playUrl: r'EP1$https://example.test/one$m3u8',
    );
    expect(lines.single.episodes.single.url, 'https://example.test/one\$m3u8');
  });
}

Map<String, dynamic> _summaryMap({
  required int id,
  required String name,
  required String tid,
  required String typeName,
}) {
  return {
    'vod_id': id,
    'vod_name': name,
    'vod_pic': 'https://img.test/$id.jpg',
    'vod_remarks': '更新至12集',
    'type_id': tid,
    'type_name': typeName,
    'vod_year': '2026',
    'vod_area': '中国大陆',
    'vod_lang': '国语',
    'vod_score': '8.6',
    'vod_time': '2026-12-21 18:00:00',
  };
}

List<Map<String, dynamic>> _classes() => [
  {'type_id': 1, 'type_name': '电影'},
  {'type_id': 2, 'type_name': '动漫'},
  {'type_id': 3, 'type_name': '电视剧'},
];
