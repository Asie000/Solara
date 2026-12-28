import 'bilibili_client.dart';
import 'bilibili_models.dart';
import 'discovery_models.dart';

class BilibiliSource implements SearchableVideoSource {
  BilibiliSource({BilibiliClient? client})
    : client = client ?? BilibiliClient();

  final BilibiliClient client;

  @override
  String get sourceKey => 'bilibili';

  @override
  String get name => '哔哩哔哩';

  @override
  List<ExploreConfig> get exploreConfigs => const [
    ExploreConfig(
      id: 'popular',
      title: '热门榜',
      type: ExploreKind.feed,
      aspectRatio: CardAspectRatio.wide,
      subTabs: [
        ExploreSubTab(id: 'popular', label: '热门'),
        ExploreSubTab(id: 'ranking', label: '全站榜'),
      ],
    ),
  ];

  @override
  List<CategoryConfig> get categoryConfigs => const [
    CategoryConfig(
      id: 'videos',
      title: '分区',
      aspectRatio: CardAspectRatio.wide,
      isDynamic: true,
      groups: [
        FilterGroup(
          key: 'rid',
          label: '分区',
          defaultValue: '0',
          options: [FilterOption(value: '0', label: '全部分区')],
        ),
      ],
    ),
  ];

  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async => const [
    FilterGroup(
      key: 'rid',
      label: '分区',
      defaultValue: '0',
      options: [
        FilterOption(value: '0', label: '全部分区'),
        FilterOption(value: '1', label: '动画'),
        FilterOption(value: '17', label: '单机游戏'),
        FilterOption(value: '23', label: '科技'),
        FilterOption(value: '160', label: '生活'),
        FilterOption(value: '119', label: '鬼畜'),
        FilterOption(value: '129', label: '舞蹈'),
        FilterOption(value: '4', label: '游戏'),
        FilterOption(value: '36', label: '知识'),
        FilterOption(value: '188', label: '科技数码'),
      ],
    ),
    FilterGroup(
      key: 'order',
      label: '榜单',
      defaultValue: 'popular',
      options: [
        FilterOption(value: 'popular', label: '热门'),
        FilterOption(value: 'ranking', label: '全站榜'),
        FilterOption(value: 'region', label: '分区榜'),
      ],
    ),
  ];

  @override
  Future<PagedResult<VideoCard>> getExplore({
    required String exploreId,
    String? subTabId,
    int page = 1,
    String? cursor,
  }) async {
    final ranking = subTabId == 'ranking';
    final items = ranking
        ? await client.ranking(page: page)
        : await client.popular(page: page);
    return PagedResult(
      items: [for (final item in items) item.toCard(sourceKey)],
      hasMore: !ranking && items.length >= 20,
      nextPage: !ranking && items.length >= 20 ? page + 1 : null,
    );
  }

  @override
  Future<Map<int, List<VideoCard>>> getSchedule({
    required String exploreId,
  }) async => {for (var day = 1; day <= 7; day++) day: <VideoCard>[]};

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async {
    final rid = int.tryParse(filters['rid'] ?? '') ?? 0;
    final ranking = filters['order'] ?? 'popular';
    late final List<BilibiliVideo> items;
    var hasMore = false;
    if (rid > 0) {
      items = await client.region(rid: rid, page: page);
    } else if (ranking == 'ranking' || ranking == 'region') {
      items = await client.ranking(page: page);
    } else {
      items = await client.popular(page: page);
      hasMore = items.length >= 20;
    }
    return PagedResult(
      items: [for (final item in items) item.toCard(sourceKey)],
      hasMore: hasMore,
      nextPage: hasMore ? page + 1 : null,
    );
  }

  @override
  Future<List<VideoCard>> search(String keyword, {int page = 1}) async {
    final items = await client.search(keyword, page: page);
    return [for (final item in items) item.toCard(sourceKey)];
  }

  Future<BilibiliVideoDetail?> detail(String bvid) => client.detail(bvid);

  Future<BilibiliPlayback> playback({
    required String bvid,
    required int cid,
    int quality = 80,
    bool dash = true,
  }) => client.playback(bvid: bvid, cid: cid, quality: quality, dash: dash);

  Future<List<BilibiliDanmakuData>> danmaku(int cid) => client.danmaku(cid);

  Future<({bool loggedIn, String userName})> checkLogin() => client.loginInfo();

  String buildDashManifest({
    required int durationSeconds,
    required BilibiliMediaStream video,
    required BilibiliMediaStream audio,
    required Uri videoProxyUri,
    required Uri audioProxyUri,
  }) {
    final duration = durationSeconds <= 0 ? 1 : durationSeconds;
    return '''
<?xml version="1.0" encoding="UTF-8"?>
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static"
  mediaPresentationDuration="PT${duration}S" minBufferTime="PT2S"
  profiles="urn:mpeg:dash:profile:isoff-on-demand:2011">
  <Period start="PT0S">
    <AdaptationSet contentType="video" mimeType="video/mp4"
      segmentAlignment="true" startWithSAP="1">
      <Representation id="video" mimeType="video/mp4"
        codecs="${video.codecs}" bandwidth="${video.bandwidth}"
        width="${video.width}" height="${video.height}">
        <BaseURL>$videoProxyUri</BaseURL>
      </Representation>
    </AdaptationSet>
    <AdaptationSet contentType="audio" mimeType="audio/mp4"
      segmentAlignment="true" startWithSAP="1">
      <Representation id="audio" mimeType="audio/mp4"
        codecs="${audio.codecs}" bandwidth="${audio.bandwidth}">
        <BaseURL>$audioProxyUri</BaseURL>
      </Representation>
    </AdaptationSet>
  </Period>
</MPD>
''';
  }

  Map<String, String> get playbackHeaders => const {
    'Referer': 'https://www.bilibili.com/',
    'Origin': 'https://www.bilibili.com',
  };

  void close() => client.close();
}
