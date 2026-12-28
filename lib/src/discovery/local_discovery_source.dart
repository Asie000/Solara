import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/library_repository.dart';
import '../data/models.dart';
import '../services/library_scanner.dart';
import 'discovery_models.dart';

class LocalDiscoverySource implements VideoDiscoverySource {
  LocalDiscoverySource({required this.repository});

  final LibraryRepository repository;

  static const _pageSize = 30;

  @override
  String get sourceKey => 'local';

  @override
  String get name => '本地片库';

  @override
  List<ExploreConfig> get exploreConfigs => const [
    ExploreConfig(
      id: 'ranking',
      title: '本地榜单',
      type: ExploreKind.feed,
      aspectRatio: CardAspectRatio.wide,
      subTabs: [
        ExploreSubTab(id: 'recent', label: '最近更新'),
        ExploreSubTab(id: 'duration', label: '时长榜'),
        ExploreSubTab(id: 'name', label: '名称榜'),
      ],
    ),
    ExploreConfig(
      id: 'schedule',
      title: '入库排期',
      type: ExploreKind.schedule,
      aspectRatio: CardAspectRatio.wide,
    ),
  ];

  @override
  List<CategoryConfig> get categoryConfigs => const [
    CategoryConfig(
      id: 'filters',
      title: '筛选',
      mode: CategoryMode.filter,
      aspectRatio: CardAspectRatio.wide,
      isDynamic: true,
      groups: [
        FilterGroup(
          key: 'kind',
          label: '类型',
          defaultValue: 'all',
          options: [
            FilterOption(value: 'all', label: '全部'),
            FilterOption(value: 'standalone', label: '单片'),
            FilterOption(value: 'series', label: '剧集'),
          ],
        ),
        FilterGroup(
          key: 'sort',
          label: '排序',
          defaultValue: 'recent',
          options: [
            FilterOption(value: 'recent', label: '最近更新'),
            FilterOption(value: 'title', label: '名称'),
            FilterOption(value: 'duration', label: '时长'),
          ],
        ),
      ],
    ),
    CategoryConfig(
      id: 'directories',
      title: '目录',
      mode: CategoryMode.directory,
      aspectRatio: CardAspectRatio.wide,
    ),
  ];

  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async {
    if (categoryId != 'filters') {
      return const [];
    }
    final folders = await repository.listFolders();
    final kindOptions = const [
      FilterOption(value: 'all', label: '全部'),
      FilterOption(value: 'standalone', label: '单片'),
      FilterOption(value: 'series', label: '剧集'),
    ];
    return [
      FilterGroup(
        key: 'folder',
        label: '文件夹',
        defaultValue: 'all',
        options: [
          const FilterOption(value: 'all', label: '全部文件夹'),
          for (final folder in folders)
            FilterOption(
              value: folder.id.toString(),
              label: '${folder.name} (${folder.videoCount})',
            ),
        ],
      ),
      FilterGroup(
        key: 'kind',
        label: '类型',
        defaultValue: 'all',
        dependsOn: 'folder',
        options: kindOptions,
        optionsByParent: {
          for (final folder in [
            'all',
            ...folders.map((folder) => folder.id.toString()),
          ])
            folder: kindOptions,
        },
      ),
      const FilterGroup(
        key: 'sort',
        label: '排序',
        defaultValue: 'recent',
        options: [
          FilterOption(value: 'recent', label: '最近更新'),
          FilterOption(value: 'title', label: '名称'),
          FilterOption(value: 'duration', label: '时长'),
        ],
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
    final folders = {
      for (final folder in await repository.listFolders()) folder.id: folder,
    };
    final sort = switch (subTabId) {
      'name' => LibrarySort.title,
      _ => LibrarySort.recentlyUpdated,
    };
    final videos = await repository.getVideos(sort: sort);
    if (subTabId == 'duration') {
      videos.sort((a, b) => b.durationMs.compareTo(a.durationMs));
    }
    final start = ((page - 1) * _pageSize).clamp(0, videos.length);
    final end = (start + _pageSize).clamp(0, videos.length);
    final slice = videos.sublist(start, end);
    final ranked = subTabId == 'duration' || subTabId == 'name';
    return PagedResult(
      items: [
        for (var index = 0; index < slice.length; index++)
          _cardForVideo(
            slice[index],
            folderName: folders[slice[index].folderId]?.name ?? '本地片库',
            rank: ranked ? start + index + 1 : null,
          ),
      ],
      hasMore: end < videos.length,
      nextPage: end < videos.length ? page + 1 : null,
    );
  }

  @override
  Future<Map<int, List<VideoCard>>> getSchedule({
    required String exploreId,
  }) async {
    final folders = {
      for (final folder in await repository.listFolders()) folder.id: folder,
    };
    final result = <int, List<VideoCard>>{
      for (var day = 1; day <= 7; day++) day: [],
    };
    for (final video in await repository.getVideos(
      sort: LibrarySort.recentlyUpdated,
    )) {
      result[video.updatedAt.weekday]!.add(
        _cardForVideo(
          video,
          folderName: folders[video.folderId]?.name ?? '本地片库',
        ),
      );
    }
    return result;
  }

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async {
    if (categoryId == 'directories') {
      return _loadDirectory(path);
    }

    final folderValue = int.tryParse(filters['folder'] ?? '');
    final folders = {
      for (final folder in await repository.listFolders()) folder.id: folder,
    };
    final sort = switch (filters['sort']) {
      'title' => LibrarySort.title,
      'duration' => LibrarySort.recentlyUpdated,
      _ => LibrarySort.recentlyUpdated,
    };
    var videos = await repository.getVideos(folderId: folderValue, sort: sort);
    final kind = filters['kind'];
    if (kind == 'standalone' || kind == 'series') {
      videos = videos.where((video) => video.kind == kind).toList();
    }
    if (filters['sort'] == 'duration') {
      videos.sort((a, b) => b.durationMs.compareTo(a.durationMs));
    }
    final start = ((page - 1) * _pageSize).clamp(0, videos.length);
    final end = (start + _pageSize).clamp(0, videos.length);
    final slice = videos.sublist(start, end);
    return PagedResult(
      items: [
        for (final video in slice)
          _cardForVideo(
            video,
            folderName: folders[video.folderId]?.name ?? '本地片库',
          ),
      ],
      hasMore: end < videos.length,
      nextPage: end < videos.length ? page + 1 : null,
    );
  }

  Future<PagedResult<VideoCard>> _loadDirectory(String? path) async {
    if (path == null || path.isEmpty) {
      final folders = await repository.listFolders();
      return PagedResult(
        items: [
          for (final folder in folders)
            VideoCard(
              sourceKey: sourceKey,
              videoId: 'folder:${folder.id}',
              title: folder.name,
              coverUrl: '',
              author: folder.path,
              statusBadge: '${folder.videoCount} 个片目',
              isDirectory: true,
              payload: {
                'directoryPath': 'folder:${folder.id}',
                'folderId': folder.id,
              },
            ),
        ],
        hasMore: false,
      );
    }

    final match = RegExp(r'^folder:(\d+)(?::(.*))?$').firstMatch(path);
    final folderId = int.tryParse(match?.group(1) ?? '');
    final relative = (match?.group(2) ?? '').replaceAll('\\', '/');
    final folder = folderId == null
        ? null
        : await repository.getFolder(folderId);
    if (folder == null) {
      return const PagedResult(items: [], hasMore: false);
    }
    final directory = Directory(
      p.normalize(
        p.joinAll([
          folder.path,
          ...relative.split('/').where((e) => e.isNotEmpty),
        ]),
      ),
    );
    if (!await directory.exists()) {
      return const PagedResult(items: [], hasMore: false);
    }

    final children = await directory.list(followLinks: false).toList();
    children.sort((a, b) {
      if (a is Directory && b is File) return -1;
      if (a is File && b is Directory) return 1;
      return a.path.toLowerCase().compareTo(b.path.toLowerCase());
    });

    final cards = <VideoCard>[];
    for (final entity in children) {
      final name = p.basename(entity.path);
      if (entity is Directory) {
        final nextRelative = [
          if (relative.isNotEmpty) relative,
          name,
        ].join('/');
        cards.add(
          VideoCard(
            sourceKey: sourceKey,
            videoId: 'folder:$folderId:$nextRelative',
            title: name,
            coverUrl: '',
            isDirectory: true,
            payload: {
              'directoryPath': 'folder:$folderId:$nextRelative',
              'folderId': folderId,
              'relativePath': nextRelative,
            },
          ),
        );
        continue;
      }
      if (entity is! File ||
          !videoExtensions.contains(p.extension(entity.path).toLowerCase())) {
        continue;
      }
      final local = await repository.findLocalFile(entity.path);
      cards.add(
        VideoCard(
          sourceKey: sourceKey,
          videoId: local?.video.id.toString() ?? entity.path,
          title: local?.video.title ?? p.basenameWithoutExtension(name),
          coverUrl: local?.video.coverPath ?? '',
          author: local?.episode.title ?? name,
          statusBadge: local == null ? '待扫描' : null,
          payload: {
            if (local != null) 'localVideoId': local.video.id,
            if (local != null) 'localEpisodeId': local.episode.id,
            'filePath': entity.path,
          },
        ),
      );
    }
    return PagedResult(items: cards, hasMore: false);
  }

  VideoCard _cardForVideo(
    LibraryVideo video, {
    required String folderName,
    int? rank,
  }) {
    final resolution = _resolution(video.width, video.height);
    return VideoCard(
      sourceKey: sourceKey,
      videoId: video.id.toString(),
      title: video.title,
      coverUrl: video.coverPath ?? '',
      aspectRatio: CardAspectRatio.wide,
      author: folderName,
      durationText: _formatDuration(video.durationMs),
      statusBadge: video.episodeCount > 1
          ? '${video.episodeCount} 集'
          : (video.container.isEmpty ? null : video.container),
      rank: rank,
      statText: resolution,
      updatedAtText: _formatDate(video.updatedAt),
      payload: {
        'localVideoId': video.id,
        if (video.primaryEpisodeId != null)
          'localEpisodeId': video.primaryEpisodeId,
      },
    );
  }

  static String _formatDuration(int milliseconds) {
    final seconds = (milliseconds / 1000).round();
    final minutes = seconds ~/ 60;
    return '${minutes.toString().padLeft(2, '0')}:'
        '${(seconds % 60).toString().padLeft(2, '0')}';
  }

  static String _formatDate(DateTime dateTime) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${dateTime.year}-${two(dateTime.month)}-${two(dateTime.day)} '
        '${two(dateTime.hour)}:${two(dateTime.minute)}';
  }

  static String _resolution(int width, int height) {
    if (width <= 0 || height <= 0) {
      return '本地视频';
    }
    final shortEdge = width < height ? width : height;
    if (shortEdge >= 2000) return '4K';
    if (shortEdge >= 1000) return '1080p';
    if (shortEdge >= 650) return '720p';
    if (shortEdge >= 450) return '480p';
    return '$width×$height';
  }
}
