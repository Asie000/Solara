import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/favorite_repository.dart';
import '../data/models.dart';
import '../services/library_controller.dart';
import 'folder_actions.dart';
import 'format.dart';
import 'video_navigation.dart';
import 'widgets/venera_video_tile.dart';
import 'widgets/venera_widgets.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.controller});

  final LibraryController controller;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _searchController = TextEditingController();
  late final FavoriteRepository _favorites;
  Timer? _debounce;

  LibraryController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(controller.repository.databases);
    _searchController.text = controller.query;
    controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    controller.removeListener(_onChanged);
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 260), () {
      unawaited(controller.setQuery(value));
    });
  }

  Future<void> _clearSearch() async {
    _debounce?.cancel();
    _searchController.clear();
    await controller.clearQuery();
    if (mounted) {
      setState(() {});
    }
  }

  void _toggleFavorite(LibraryVideo video) {
    final added = _favorites.toggle(
      itemType: 'local',
      itemId: video.id.toString(),
      sourceKey: 'local',
      title: video.title,
      subtitle: video.originalTitle,
      coverPath: video.coverPath,
      payload: {'localVideoId': video.id},
    );
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(added ? '已加入收藏' : '已取消收藏')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width > 600;
    final detailed = controller.isDetailedCardMode;

    return CustomScrollView(
      key: const PageStorageKey('venera-library'),
      slivers: [
        if (desktop)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.only(left: 16, right: 8),
                child: Row(
                  children: [
                    const Text('片库', style: TextStyle(fontSize: 20)),
                    const Spacer(),
                    IconButton(
                      tooltip: '导入文件夹',
                      icon: const Icon(Icons.create_new_folder_outlined),
                      onPressed: controller.isScanning
                          ? null
                          : () => pickAndImportFolder(context, controller),
                    ),
                    IconButton(
                      tooltip: '重新扫描',
                      icon: const Icon(Icons.refresh),
                      onPressed: controller.isScanning
                          ? null
                          : () => unawaited(controller.scanAll()),
                    ),
                  ],
                ),
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: TextField(
              controller: _searchController,
              onChanged: _onSearchChanged,
              onSubmitted: (value) {
                _debounce?.cancel();
                unawaited(controller.setQuery(value));
              },
              decoration: InputDecoration(
                hintText: '搜索片库',
                filled: true,
                fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        icon: const Icon(Icons.clear),
                        onPressed: () => unawaited(_clearSearch()),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(32),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(32),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(32),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.primary,
                    width: 1.2,
                  ),
                ),
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(child: _buildToolbar(context)),
        if (controller.isScanning)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    controller.scanLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: controller.scanFraction > 0
                        ? controller.scanFraction
                        : null,
                  ),
                ],
              ),
            ),
          ),
        if (controller.videos.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: VeneraMessage(
              icon: controller.query.isNotEmpty
                  ? Icons.search_off
                  : Icons.video_library_outlined,
              message: controller.query.isNotEmpty
                  ? '没有找到「${controller.query}」'
                  : '片库还是空的',
              action: controller.query.isNotEmpty
                  ? OutlinedButton(
                      onPressed: _clearSearch,
                      child: const Text('清空搜索'),
                    )
                  : FilledButton(
                      onPressed: controller.isScanning
                          ? null
                          : () => pickAndImportFolder(context, controller),
                      child: const Text('导入文件夹'),
                    ),
            ),
          )
        else if (detailed)
          SliverPadding(
            padding: const EdgeInsets.only(top: 4, bottom: 24),
            sliver: SliverList.builder(
              itemCount: controller.videos.length,
              itemBuilder: (context, index) => _buildTile(
                context,
                controller.videos[index],
                detailed: true,
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                final cross = constraints.crossAxisExtent;
                final columns = ((cross + 10) / 245).floor().clamp(2, 7);
                final gap = 6.0;
                final tileWidth = (cross - gap * (columns - 1)) / columns;
                return SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: gap,
                    mainAxisSpacing: 10,
                    mainAxisExtent: (tileWidth - 8) * 9 / 16 + 56,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _buildTile(
                      context,
                      controller.videos[index],
                      detailed: false,
                    ),
                    childCount: controller.videos.length,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildTile(
    BuildContext context,
    LibraryVideo video, {
    required bool detailed,
  }) {
    final isFav =
        controller.showFavoriteStatusOnTile &&
        _favorites.isFavorite(
          itemType: 'local',
          itemId: video.id.toString(),
          sourceKey: 'local',
        );
    final watch = controller.showHistoryStatusOnTile
        ? controller.latestWatchForLocalVideo(video.id)
        : null;
    final subtitle = [
      if (video.episodeCount > 1) '${video.episodeCount} 集',
      if (video.width > 0) resolutionLabel(video.width, video.height),
      if (video.container.isNotEmpty) video.container,
    ].join(' · ');
    final tags = [
      video.kind == 'series' ? '剧集' : '单片',
      if (video.width > 0) resolutionLabel(video.width, video.height),
      if (video.container.isNotEmpty) video.container,
    ];
    return VeneraVideoTile(
      key: ValueKey('library:${video.id}'),
      title: video.title,
      coverPath: video.coverPath,
      subtitle: subtitle.isEmpty ? video.originalTitle : subtitle,
      description: video.relativePath,
      tags: tags,
      badge: video.episodeCount > 1
          ? '${video.episodeCount} 集'
          : formatDuration(video.durationMs),
      overlayBadges: [
        if (video.episodeCount > 1) '${video.episodeCount} 集',
        formatDuration(video.durationMs),
      ],
      isFavorite: isFav,
      progress: watch?.progress,
      detailed: detailed,
      onToggleFavorite: () => _toggleFavorite(video),
      onTap: () => unawaited(
        openLocalDetails(context, controller, video).then((_) {
          if (mounted) setState(() {});
        }),
      ),
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final folderName = controller.folders
        .where((folder) => folder.id == controller.folderFilterId)
        .map((folder) => folder.name)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 6),
      child: Row(
        children: [
          PopupMenuButton<String>(
            tooltip: '排序',
            initialValue: controller.sortKey,
            onSelected: (value) => unawaited(controller.setSort(value)),
            itemBuilder: (context) => [
              for (final item in const [
                ('updated', '最近更新'),
                ('title', '名称'),
                ('added', '最近加入'),
              ])
                PopupMenuItem(value: item.$1, child: Text(item.$2)),
            ],
            child: _ToolbarChip(icon: Icons.sort, label: controller.sort.label),
          ),
          const SizedBox(width: 6),
          if (controller.folders.length > 1)
            PopupMenuButton<int>(
              tooltip: '文件夹',
              onSelected: (value) => unawaited(
                controller.setFolderFilter(value < 0 ? null : value),
              ),
              itemBuilder: (context) => [
                const PopupMenuItem(value: -1, child: Text('全部文件夹')),
                for (final folder in controller.folders)
                  PopupMenuItem(value: folder.id, child: Text(folder.name)),
              ],
              child: _ToolbarChip(
                icon: Icons.folder_outlined,
                label: folderName ?? '全部文件夹',
              ),
            ),
          const Spacer(),
          if (controller.videos.isNotEmpty)
            Text(
              '${controller.videos.length} 项',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: controller.isDetailedCardMode ? '切换网格视图' : '切换详情列表',
            icon: Icon(
              controller.isDetailedCardMode
                  ? Icons.grid_view_outlined
                  : Icons.view_list_outlined,
            ),
            onPressed: () => unawaited(controller.toggleCardDisplayMode()),
          ),
          IconButton(
            tooltip: '导入文件夹',
            icon: const Icon(Icons.add),
            onPressed: controller.isScanning
                ? null
                : () => pickAndImportFolder(context, controller),
          ),
        ],
      ),
    );
  }
}

class _ToolbarChip extends StatelessWidget {
  const _ToolbarChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant, width: 0.6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
