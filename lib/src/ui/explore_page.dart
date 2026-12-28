import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/favorite_repository.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/discovery_models.dart';
import '../downloads/download_manager.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'card_navigation.dart';
import 'video_navigation.dart';
import 'widgets/venera_video_tile.dart';
import 'widgets/venera_widgets.dart';

class ExplorePage extends StatefulWidget {
  const ExplorePage({
    super.key,
    required this.controller,
    required this.discovery,
    required this.proxy,
    this.downloads,
  });

  final LibraryController controller;
  final DiscoveryController discovery;
  final StreamProxyService proxy;
  final DownloadManager? downloads;

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage>
    with TickerProviderStateMixin {
  TabController? _tabController;
  final _scrollController = ScrollController();
  late final FavoriteRepository _favorites;
  int _selectedDay = DateTime.now().weekday;
  bool _syncingTab = false;

  DiscoveryController get discovery => widget.discovery;
  LibraryController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(controller.repository.databases);
    discovery.addListener(_onDiscoveryChanged);
    controller.addListener(_onControllerChanged);
    _scrollController.addListener(_onScroll);
    _rebuildTabController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(discovery.loadExplore());
      }
    });
  }

  @override
  void dispose() {
    discovery.removeListener(_onDiscoveryChanged);
    controller.removeListener(_onControllerChanged);
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _tabController?.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _rebuildTabController() {
    _tabController?.dispose();
    final length = discovery.exploreConfigs.length;
    _tabController = TabController(
      length: length == 0 ? 1 : length,
      initialIndex: discovery.exploreIndex.clamp(
        0,
        length == 0 ? 0 : length - 1,
      ),
      vsync: this,
    )..addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (_syncingTab || _tabController == null) {
      return;
    }
    final index = _tabController!.index;
    if (index != discovery.exploreIndex) {
      _syncingTab = true;
      unawaited(
        discovery.setExploreIndex(index).whenComplete(() {
          _syncingTab = false;
        }),
      );
    }
  }

  void _onDiscoveryChanged() {
    if (!mounted) {
      return;
    }
    if (_tabController?.length != discovery.exploreConfigs.length ||
        _tabController?.index != discovery.exploreIndex) {
      _rebuildTabController();
    }
    setState(() {});
  }

  void _onScroll() {
    if (!_scrollController.hasClients) {
      return;
    }
    if (_scrollController.position.extentAfter < 420) {
      unawaited(discovery.loadMoreExplore());
    }
  }

  bool _isFavorite(VideoCard card) {
    final localId = card.payload['localVideoId'];
    if (localId is int) {
      return _favorites.isFavorite(
        itemType: 'local',
        itemId: localId.toString(),
        sourceKey: 'local',
      );
    }
    return _favorites.isFavorite(
      itemType: 'video',
      itemId: card.videoId,
      sourceKey: discovery.exploreProvider.sourceKey,
    );
  }

  void _toggleFavorite(VideoCard card) {
    final localId = card.payload['localVideoId'];
    final added = localId is int
        ? _favorites.toggle(
            itemType: 'local',
            itemId: localId.toString(),
            sourceKey: 'local',
            title: card.title,
            subtitle: card.author ?? '本地片库',
            coverPath: card.coverUrl,
            payload: {'localVideoId': localId},
          )
        : _favorites.toggle(
            itemType: 'video',
            itemId: card.videoId,
            sourceKey: discovery.exploreProvider.sourceKey,
            title: card.title,
            subtitle: discovery.exploreProvider.name,
            coverPath: card.coverUrl,
            payload: {'card': card.toJson()},
          );
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(added ? '已加入收藏' : '已取消收藏')));
  }

  double? _progressFor(VideoCard card) {
    final localId = card.payload['localVideoId'];
    if (localId is int) {
      return controller.latestWatchForLocalVideo(localId)?.progress;
    }
    return controller
        .latestWatchForRemoteVideo(
          discovery.exploreProvider.sourceKey,
          card.videoId,
        )
        ?.progress;
  }

  Future<void> _openCard(VideoCard card) async {
    final videoId = card.payload['localVideoId'];
    if (videoId is int) {
      final video = await controller.repository.getVideo(videoId);
      if (!mounted || video == null) {
        return;
      }
      await openLocalPlayer(
        context,
        controller,
        video,
        preferredEpisodeId: card.payload['localEpisodeId'] as int?,
      );
      if (mounted) setState(() {});
      return;
    }
    final source = discovery.exploreProvider;
    await openDiscoveryCard(
      context: context,
      card: card,
      source: source,
      proxy: widget.proxy,
      controller: controller,
      downloads: widget.downloads,
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final configs = discovery.exploreConfigs;
    if (configs.isEmpty) {
      return const VeneraMessage(message: '这个视频源没有探索页');
    }
    final current = discovery.currentExplore ?? configs.first;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                if (discovery.exploreProviders.length > 1)
                  _ProviderSelector(
                    providers: discovery.exploreProviders,
                    selectedKey: discovery.exploreProvider.sourceKey,
                    onSelected: (key) =>
                        unawaited(discovery.selectExploreProvider(key)),
                  ),
                VeneraTabBar(
                  controller: _tabController,
                  tabs: [for (final config in configs) Tab(text: config.title)],
                  action: IconButton(
                    tooltip: controller.isDetailedCardMode ? '切换网格视图' : '切换详情列表',
                    icon: Icon(
                      controller.isDetailedCardMode
                          ? Icons.grid_view_outlined
                          : Icons.view_list_outlined,
                      size: 20,
                    ),
                    onPressed: () =>
                        unawaited(controller.toggleCardDisplayMode()),
                  ),
                ),
                if (current.subTabs.isNotEmpty)
                  _SubTabRow(
                    tabs: current.subTabs,
                    selectedId: discovery.exploreSubTabId,
                    onSelected: (id) =>
                        unawaited(discovery.setExploreSubTab(id)),
                  ),
                Expanded(child: _buildContent(current)),
              ],
            ),
          ),
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton(
              heroTag: 'explore-refresh',
              onPressed: () => unawaited(discovery.loadExplore(refresh: true)),
              child: const Icon(Icons.refresh),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(ExploreConfig config) {
    if (discovery.exploreLoading) {
      return const VeneraLoadingIndicator();
    }
    if (discovery.exploreError != null) {
      return VeneraMessage(
        icon: Icons.cloud_off,
        message: '加载失败\n${discovery.exploreError}',
        action: FilledButton(
          onPressed: () => unawaited(discovery.loadExplore(refresh: true)),
          child: const Text('重试'),
        ),
      );
    }
    if (config.type == ExploreKind.schedule) {
      return _buildSchedule(config);
    }
    final cards = discovery.exploreCards;
    if (cards.isEmpty) {
      return const VeneraMessage(
        icon: Icons.explore_off_outlined,
        message: '这个榜单暂时没有内容',
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 420) {
          unawaited(discovery.loadMoreExplore());
        }
        return false;
      },
      child: _buildCardCollection(cards, includeLoadMore: true),
    );
  }

  Widget _buildCardCollection(
    List<VideoCard> cards, {
    required bool includeLoadMore,
  }) {
    final detailed = controller.isDetailedCardMode;
    if (detailed) {
      return ListView.builder(
        controller: includeLoadMore ? _scrollController : null,
        padding: const EdgeInsets.only(top: 4, bottom: 88),
        itemCount:
            cards.length +
            (includeLoadMore && discovery.exploreLoadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= cards.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return _buildTile(cards[index], detailed: true);
        },
      );
    }

    final hasPoster = cards.any(
      (card) => card.aspectRatio == CardAspectRatio.poster,
    );
    final aspect = hasPoster ? 0.72 : 16 / 9;
    return CustomScrollView(
      controller: includeLoadMore ? _scrollController : null,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
          sliver: SliverLayoutBuilder(
            builder: (context, constraints) {
              final cross = constraints.crossAxisExtent;
              final minWidth = hasPoster ? 164.0 : 235.0;
              final columns = ((cross + 8) / minWidth).floor().clamp(2, 8);
              const gap = 6.0;
              final tileWidth = (cross - gap * (columns - 1)) / columns;
              return SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: 10,
                  mainAxisExtent: (tileWidth - 8) / aspect + 54,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _buildTile(cards[index], detailed: false),
                  childCount: cards.length,
                ),
              );
            },
          ),
        ),
        if (includeLoadMore && discovery.exploreLoadingMore)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 80)),
      ],
    );
  }

  Widget _buildTile(VideoCard card, {required bool detailed}) {
    final poster = card.aspectRatio == CardAspectRatio.poster;
    final isFav = controller.showFavoriteStatusOnTile && _isFavorite(card);
    final progress = controller.showHistoryStatusOnTile
        ? _progressFor(card)
        : null;
    final tags = [
      if (card.statText != null) card.statText!,
      if (card.updatedAtText != null) card.updatedAtText!,
    ];
    final description = [
      if (card.statText != null) card.statText!,
      if (card.durationText != null) card.durationText!,
      if (card.updatedAtText != null) card.updatedAtText!,
    ].join(' · ');

    return VeneraVideoTile(
      key: ValueKey('explore:${discovery.exploreProvider.sourceKey}:${card.videoId}'),
      title: card.title,
      coverPath: card.coverUrl,
      subtitle: card.author,
      description: description,
      tags: detailed ? tags : const [],
      badge: card.statusBadge,
      overlayBadges: [
        if (card.statusBadge != null) card.statusBadge!,
        if (card.durationText != null) card.durationText!,
      ],
      topLeftOverlay: card.rank == null ? null : _RankBadge(rank: card.rank!),
      isFavorite: isFav,
      progress: progress,
      detailed: detailed,
      poster: poster,
      onToggleFavorite: () => _toggleFavorite(card),
      onTap: () => unawaited(_openCard(card)),
    );
  }

  Widget _buildSchedule(ExploreConfig config) {
    const labels = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final cards = discovery.schedule[_selectedDay] ?? const [];
    return Column(
      children: [
        SizedBox(
          height: 54,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            itemCount: 7,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final day = index + 1;
              return VeneraOptionChip(
                label: labels[index],
                selected: _selectedDay == day,
                onTap: () => setState(() => _selectedDay = day),
              );
            },
          ),
        ),
        Expanded(
          child: cards.isEmpty
              ? VeneraMessage(
                  icon: Icons.event_busy_outlined,
                  message: '${labels[_selectedDay - 1]}没有入库内容',
                )
              : _buildCardCollection(cards, includeLoadMore: false),
        ),
      ],
    );
  }
}

class _SubTabRow extends StatelessWidget {
  const _SubTabRow({
    required this.tabs,
    required this.selectedId,
    required this.onSelected,
  });

  final List<ExploreSubTab> tabs;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        itemCount: tabs.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final tab = tabs[index];
          return VeneraOptionChip(
            label: tab.label,
            selected: tab.id == selectedId,
            onTap: () => onSelected(tab.id),
          );
        },
      ),
    );
  }
}

class _ProviderSelector extends StatelessWidget {
  const _ProviderSelector({
    required this.providers,
    required this.selectedKey,
    required this.onSelected,
  });

  final List<VideoDiscoverySource> providers;
  final String selectedKey;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        itemCount: providers.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final provider = providers[index];
          return VeneraOptionChip(
            label: provider.name,
            selected: provider.sourceKey == selectedKey,
            onTap: () => onSelected(provider.sourceKey),
          );
        },
      ),
    );
  }
}

class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: rank <= 3 ? scheme.primary : Colors.black54,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$rank',
        style: TextStyle(
          color: rank <= 3 ? scheme.onPrimary : Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
