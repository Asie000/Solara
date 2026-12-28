import 'discovery_models.dart';
import 'maccms_client.dart';
import 'maccms_models.dart';
import 'stream_cache.dart';

class MacCmsSource implements VideoDiscoverySource, SearchableVideoSource {
  MacCmsSource({
    required this.sourceKey,
    required this.name,
    required this.client,
  });

  factory MacCmsSource.fromConfig(
    MacCmsSourceConfig config, {
    MacCmsJsonFetcher? fetcher,
    Map<String, String> headers = const {},
    StreamCacheStore? cache,
  }) {
    return MacCmsSource(
      sourceKey: config.sourceKey,
      name: config.name,
      client: MacCmsClient(
        baseUrl: config.baseUrl,
        fetcher: fetcher,
        headers: {...config.headers, ...headers},
        sourceKey: config.sourceKey,
        cache: cache,
      ),
    );
  }

  @override
  final String sourceKey;
  @override
  final String name;
  final MacCmsClient client;

  static const defaultAdPatterns = [
    r'(^|/)(?:ad|ads|advert|advertisement|guanggao)(?:/|[-_.])',
  ];

  MacCmsSourceConfig get config => MacCmsSourceConfig(
    sourceKey: sourceKey,
    name: name,
    baseUrl: client.baseUri.toString(),
    headers: client.headers,
  );

  Map<String, String> get playbackHeaders {
    final result = <String, String>{};
    if (client.referer != null) {
      result['Referer'] = client.referer!;
    }
    result.addAll(client.headers);
    return result;
  }

  Uri? resolvePlaybackUri(String rawUrl) {
    final value = rawUrl.trim();
    if (value.isEmpty) {
      return null;
    }
    if (value.startsWith('//')) {
      return client.baseUri.resolve('${client.baseUri.scheme}:$value');
    }
    final parsed = Uri.tryParse(value);
    if (parsed == null) {
      return null;
    }
    return parsed.hasScheme ? parsed : client.baseUri.resolveUri(parsed);
  }

  @override
  List<ExploreConfig> get exploreConfigs => const [
    ExploreConfig(
      id: 'latest',
      title: '最新更新',
      type: ExploreKind.feed,
      aspectRatio: CardAspectRatio.poster,
    ),
  ];

  @override
  List<CategoryConfig> get categoryConfigs => const [
    CategoryConfig(
      id: 'catalog',
      title: '分类',
      mode: CategoryMode.filter,
      aspectRatio: CardAspectRatio.poster,
      isDynamic: true,
      groups: [
        FilterGroup(
          key: 'type',
          label: '分类',
          defaultValue: '0',
          options: [FilterOption(value: '0', label: '全部')],
        ),
      ],
    ),
  ];

  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async {
    final page = await client.list(page: 1);
    final options = [
      const FilterOption(value: '0', label: '全部'),
      for (final category in page.categories)
        FilterOption(value: category.id.toString(), label: category.name),
    ];
    return [
      FilterGroup(
        key: 'type',
        label: '分类',
        defaultValue: '0',
        options: options,
      ),
    ];
  }

  @override
  Future<PagedResult<VideoCard>> getExplore({
    required String exploreId,
    String? subTabId,
    int page = 1,
    String? cursor,
  }) async {
    final result = await client.list(page: page);
    return PagedResult(
      items: [for (final item in result.items) item.toCard(sourceKey)],
      hasMore: result.hasMore,
      nextPage: result.hasMore ? page + 1 : null,
    );
  }

  @override
  Future<Map<int, List<VideoCard>>> getSchedule({
    required String exploreId,
  }) async {
    return {for (var day = 1; day <= 7; day++) day: <VideoCard>[]};
  }

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async {
    final result = await client.list(page: page, typeId: filters['type']);
    return PagedResult(
      items: [for (final item in result.items) item.toCard(sourceKey)],
      hasMore: result.hasMore,
      nextPage: result.hasMore ? page + 1 : null,
    );
  }

  @override
  Future<List<VideoCard>> search(String keyword, {int page = 1}) async {
    final result = await client.list(page: page, keyword: keyword);
    return [for (final item in result.items) item.toCard(sourceKey)];
  }

  Future<MacCmsVideoDetail?> detail(int id) => client.detail(id);

  void close() {
    client.close();
  }
}
