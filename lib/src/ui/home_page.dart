import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/favorite_repository.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/discovery_models.dart';
import '../downloads/download_manager.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'card_navigation.dart';
import 'downloads_page.dart';
import 'folder_actions.dart';
import 'history_page.dart';
import 'video_navigation.dart';
import 'widgets/venera_video_tile.dart';
import 'widgets/venera_widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.controller,
    required this.discovery,
    required this.onOpenLibrary,
    required this.onOpenSearch,
    required this.onOpenFavorites,
    required this.onOpenSettings,
    required this.proxy,
    this.onOpenExplore,
    this.downloads,
  });

  final LibraryController controller;
  final DiscoveryController discovery;
  final VoidCallback onOpenLibrary;
  final ValueChanged<String?>? onOpenExplore;
  final VoidCallback onOpenSearch;
  final Future<void> Function() onOpenFavorites;
  final VoidCallback onOpenSettings;
  final StreamProxyService proxy;
  final DownloadManager? downloads;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  LibraryController get controller => widget.controller;
  late final FavoriteRepository _favorites;
  final _favoriteSearchController = TextEditingController();
  List<FavoriteRecord> _favoriteItems = const [];
  String _favoriteQuery = '';

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(controller.repository.databases);
    _reloadFavorites();
    controller.addListener(_onChanged);
    widget.discovery.addListener(_onChanged);
    widget.downloads?.addListener(_onChanged);
  }

  @override
  void dispose() {
    controller.removeListener(_onChanged);
    widget.discovery.removeListener(_onChanged);
    widget.downloads?.removeListener(_onChanged);
    _favoriteSearchController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(_reloadFavorites);
    }
  }

  void _reloadFavorites() {
    _favoriteItems = _favorites.list();
  }

  Future<void> _openFavoritesAndReload() async {
    await widget.onOpenFavorites();
    if (!mounted) return;
    setState(_reloadFavorites);
  }

  Future<void> _openFavorite(FavoriteRecord record) async {
    if (record.sourceKey == 'local' && record.itemType == 'local') {
      final videoId = int.tryParse(record.itemId);
      final video = videoId == null
          ? null
          : await controller.repository.getVideo(videoId);
      if (mounted && video != null) {
        await openLocalDetails(context, controller, video);
      }
    } else {
      final rawCard = record.payload['card'];
      final source = widget.discovery.providerByKey(record.sourceKey);
      if (rawCard is Map && source != null) {
        await openDiscoveryCard(
          context: context,
          card: VideoCard.fromJson(Map<String, dynamic>.from(rawCard)),
          source: source,
          proxy: widget.proxy,
          controller: controller,
          downloads: widget.downloads,
        );
      }
    }
    if (mounted) {
      setState(_reloadFavorites);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: width > 600 ? 8 : 0),
      child: CustomScrollView(
        key: const PageStorageKey('venera-home'),
        slivers: [
          SliverToBoxAdapter(child: _buildSearchBar(context)),
          SliverToBoxAdapter(child: _buildContinueWatching(context)),
          SliverToBoxAdapter(child: _buildLocalLibrary(context)),
          if (widget.downloads != null && widget.downloads!.tasks.isNotEmpty)
            SliverToBoxAdapter(child: _buildDownloads(context)),
          SliverToBoxAdapter(child: _buildFavorites(context)),
          SliverToBoxAdapter(child: _buildSources(context)),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mobile = MediaQuery.sizeOf(context).width <= 600;
    return Container(
      height: mobile ? 52 : 46,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(32),
        child: InkWell(
          borderRadius: BorderRadius.circular(32),
          onTap: widget.onOpenSearch,
          child: const Row(
            children: [
              SizedBox(width: 16),
              Icon(Icons.search),
              SizedBox(width: 8),
              Text('搜索片库', style: TextStyle(fontSize: 16)),
              Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContinueWatching(BuildContext context) {
    final entries = controller.continueWatching;
    void openHistory() {
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => HistoryPage(
            controller: controller,
            discovery: widget.discovery,
            proxy: widget.proxy,
            downloads: widget.downloads,
          ),
        ),
      );
    }

    return VeneraSectionBox(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          VeneraSectionHeader(
            title: '继续观看',
            count: entries.length,
            onTap: openHistory,
          ),
          if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('还没有播放记录', style: TextStyle(color: Colors.grey)),
              ),
            )
          else
            SizedBox(
              height: 146,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: VeneraSimpleTile(
                      key: ValueKey('home-cw:${entry.record.videoKey}'),
                      coverPath:
                          entry.video?.coverPath ?? entry.record.coverPath,
                      title: entry.video?.title ?? entry.record.title,
                      progress: entry.record.progress,
                      width: 172,
                      height: 96,
                      onTap: () => unawaited(
                        openHistoryEntry(
                          context: context,
                          entry: entry,
                          controller: controller,
                          discovery: widget.discovery,
                          proxy: widget.proxy,
                          downloads: widget.downloads,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLocalLibrary(BuildContext context) {
    final videos = controller.videos;
    final manager = widget.downloads;
    final activeCount = manager?.tasks
            .where(
              (task) =>
                  task.status.name == 'running' ||
                  task.status.name == 'pending' ||
                  task.status.name == 'paused',
            )
            .length ??
        0;
    final hasActivePause = manager?.tasks
            .any((task) => task.status.name == 'paused') ??
        false;

    return VeneraSectionBox(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          VeneraSectionHeader(
            title: '本地片库',
            count: videos.length,
            onTap: widget.onOpenLibrary,
          ),
          if (videos.isNotEmpty)
            SizedBox(
              height: 146,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                itemCount: videos.length,
                itemBuilder: (context, index) {
                  final video = videos[index];
                  final watch = controller.latestWatchForLocalVideo(video.id);
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: VeneraSimpleTile(
                      key: ValueKey('home-local:${video.id}'),
                      coverPath: video.coverPath,
                      title: video.title,
                      progress: watch?.progress,
                      width: 172,
                      height: 96,
                      onTap: () => unawaited(
                        openLocalDetails(context, controller, video),
                      ),
                    ),
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                if (activeCount > 0 && manager != null) ...[
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (context) => DownloadsPage(manager: manager),
                        ),
                      );
                    },
                    icon: hasActivePause
                        ? const Icon(Icons.pause_circle_outline, size: 18)
                        : const VeneraAnimatedDownloadingIcon(size: 16),
                    label: Text('$activeCount 个任务'),
                  ),
                  const SizedBox(width: 8),
                ],
                OutlinedButton.icon(
                  onPressed: controller.isScanning
                      ? null
                      : () => unawaited(controller.scanAll()),
                  icon: controller.isScanning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 18),
                  label: Text(
                    controller.isScanning ? controller.scanLabel : '扫描全部',
                  ),
                ),
                if (videos.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('home-random-pick'),
                    onPressed: () {
                      final picked = videos[math.Random().nextInt(videos.length)];
                      unawaited(openLocalDetails(context, controller, picked));
                    },
                    icon: const Icon(Icons.shuffle, size: 18),
                    label: const Text('随机看一部'),
                  ),
                ],
                const Spacer(),
                FilledButton(
                  onPressed: controller.isScanning
                      ? null
                      : () => pickAndImportFolder(context, controller),
                  child: const Text('导入'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloads(BuildContext context) {
    final manager = widget.downloads!;
    final tasks = manager.tasks;
    final active = tasks
        .where(
          (task) =>
              task.status.name == 'running' ||
              task.status.name == 'pending' ||
              task.status.name == 'paused',
        )
        .take(3)
        .toList();
    return VeneraSectionBox(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          VeneraSectionHeader(
            title: '离线下载',
            count: tasks.length,
            onTap: () {
              Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (context) => DownloadsPage(manager: manager),
                ),
              );
            },
          ),
          if (active.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('全部任务已完成', style: TextStyle(color: Colors.grey)),
              ),
            )
          else
            for (final task in active)
              ListTile(
                dense: true,
                leading: task.status.name == 'paused'
                    ? const Icon(Icons.pause_circle_outline)
                    : const VeneraAnimatedDownloadingIcon(size: 18),
                title: Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: LinearProgressIndicator(value: task.progress),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildFavorites(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final query = _favoriteQuery.trim().toLowerCase();
    final visible = query.isEmpty
        ? _favoriteItems.take(8).toList()
        : [
            for (final item in _favoriteItems)
              if (item.title.toLowerCase().contains(query) ||
                  item.subtitle.toLowerCase().contains(query))
                item,
          ];
    return VeneraSectionBox(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          VeneraSectionHeader(
            title: '收藏',
            count: _favoriteItems.length,
            onTap: () => unawaited(_openFavoritesAndReload()),
          ),
          if (_favoriteItems.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextField(
                controller: _favoriteSearchController,
                onChanged: (value) => setState(() => _favoriteQuery = value),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索收藏',
                  prefixIcon: const Icon(Icons.search, size: 19),
                  suffixIcon: _favoriteQuery.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空收藏搜索',
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _favoriteSearchController.clear();
                            setState(() => _favoriteQuery = '');
                          },
                        ),
                  filled: true,
                  fillColor: scheme.surfaceContainerHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _favoriteItems.isEmpty ? '还没有收藏内容' : '没有匹配的收藏',
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
            )
          else
            SizedBox(
              height: 146,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final item = visible[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: VeneraSimpleTile(
                      key: ValueKey('home-fav:${item.sourceKey}:${item.itemType}:${item.itemId}'),
                      coverPath: item.coverPath,
                      title: item.title,
                      width: 172,
                      height: 96,
                      onTap: () => unawaited(_openFavorite(item)),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSources(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final providers = widget.discovery.activeProviders;
    return VeneraSectionBox(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VeneraSectionHeader(
            title: '视频源',
            count: providers.length,
            onTap: widget.onOpenSettings,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final provider in providers)
                  Material(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: widget.onOpenExplore == null
                          ? widget.onOpenSettings
                          : () => widget.onOpenExplore!(provider.sourceKey),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: Text(
                          provider.name,
                          style: TextStyle(color: scheme.onSecondaryContainer),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
