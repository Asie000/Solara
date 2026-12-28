import 'discovery_models.dart';
import 'remote_file_models.dart';

abstract class RemoteDirectoryDiscoverySource implements RemoteFileSource {
  @override
  String get sourceKey => config.sourceKey;

  @override
  String get name => config.name;

  @override
  List<ExploreConfig> get exploreConfigs => const [];

  @override
  List<CategoryConfig> get categoryConfigs => const [
    CategoryConfig(
      id: 'files',
      title: '文件',
      mode: CategoryMode.directory,
      aspectRatio: CardAspectRatio.wide,
    ),
  ];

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
  }) async => {for (var day = 1; day <= 7; day++) day: <VideoCard>[]};

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async {
    if (categoryId != 'files') {
      return const PagedResult(items: [], hasMore: false);
    }
    final result = await listDirectory(
      path: normalizeRemotePath(path ?? '/'),
      page: page,
    );
    return PagedResult(
      items: [
        for (final entry in result.entries)
          remoteEntryToCard(
            sourceKey: sourceKey,
            kind: config.kind,
            entry: entry,
          ),
      ],
      hasMore: result.hasMore,
      nextPage: result.nextPage,
    );
  }
}
