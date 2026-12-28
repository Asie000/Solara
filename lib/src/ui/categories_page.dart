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

class CategoriesPage extends StatefulWidget {
  const CategoriesPage({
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
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage>
    with TickerProviderStateMixin {
  TabController? _tabController;
  final _directoryScrollController = ScrollController();
  late final FavoriteRepository _favorites;
  bool _syncingTab = false;

  DiscoveryController get discovery => widget.discovery;
  LibraryController get controller => widget.controller;

  List<PinnedCategory> get _visiblePins {
    final sourceKey = discovery.categoryProvider.sourceKey;
    final categoryId = discovery.currentCategory?.id;
    return [
      for (final pin in discovery.pins)
        if (pin.sourceKey == sourceKey &&
            (pin.entryType == 'category' || pin.entryType == 'directory') &&
            (categoryId == null || pin.params['categoryId'] == categoryId))
          pin,
    ];
  }

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(controller.repository.databases);
    discovery.addListener(_onDiscoveryChanged);
    controller.addListener(_onControllerChanged);
    _directoryScrollController.addListener(_onDirectoryScroll);
    _rebuildTabs();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(discovery.loadCategories());
      }
    });
  }

  @override
  void dispose() {
    discovery.removeListener(_onDiscoveryChanged);
    controller.removeListener(_onControllerChanged);
    _directoryScrollController
      ..removeListener(_onDirectoryScroll)
      ..dispose();
    _tabController?.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _rebuildTabs() {
    _tabController?.dispose();
    final length = discovery.categoryConfigs.length;
    _tabController = TabController(
      length: length == 0 ? 1 : length,
      initialIndex: discovery.categoryIndex.clamp(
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
    if (index != discovery.categoryIndex) {
      _syncingTab = true;
      unawaited(
        discovery.setCategoryIndex(index).whenComplete(() {
          _syncingTab = false;
        }),
      );
    }
  }

  void _onDiscoveryChanged() {
    if (!mounted) {
      return;
    }
    if (_tabController?.length != discovery.categoryConfigs.length ||
        _tabController?.index != discovery.categoryIndex) {
      _rebuildTabs();
    }
    setState(() {});
  }

  void _onDirectoryScroll() {
    if (!_directoryScrollController.hasClients) {
      return;
    }
    if (_directoryScrollController.position.extentAfter < 240) {
      unawaited(discovery.loadMoreCategory());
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
      sourceKey: discovery.categoryProvider.sourceKey,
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
            sourceKey: discovery.categoryProvider.sourceKey,
            title: card.title,
            subtitle: discovery.categoryProvider.name,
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
          discovery.categoryProvider.sourceKey,
          card.videoId,
        )
        ?.progress;
  }

  Future<void> _openCard(VideoCard card) async {
    if (card.isDirectory) {
      await discovery.enterDirectory(card);
      if (_directoryScrollController.hasClients) {
        _directoryScrollController.jumpTo(0);
      }
      return;
    }
    final id = card.payload['localVideoId'];
    if (id is int) {
      final video = await controller.repository.getVideo(id);
      if (!mounted || video == null) {
        return;
      }
      await openLocalDetails(context, controller, video);
      if (mounted) setState(() {});
      return;
    }
    final source = discovery.categoryProvider;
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

  Future<void> _pinCurrent() async {
    final config = discovery.currentCategory;
    if (config == null) {
      return;
    }
    final textController = TextEditingController(
      text: config.mode == CategoryMode.directory
          ? '${config.title} · ${discovery.pathStack.last.label}'
          : '${config.title} · 常用筛选',
    );
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('置顶当前入口'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(hintText: '入口名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, textController.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (label == null || label.isEmpty) {
      return;
    }
    await discovery.pinCurrentCategory(label);
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已置顶「$label」')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final configs = discovery.categoryConfigs;
    if (configs.isEmpty) {
      return const VeneraMessage(message: '这个视频源没有分类页');
    }
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          if (discovery.categoryProviders.length > 1)
            _CategoryProviderSelector(
              providers: discovery.categoryProviders,
              selectedKey: discovery.categoryProvider.sourceKey,
              onSelected: (key) =>
                  unawaited(discovery.selectCategoryProvider(key)),
            ),
          VeneraTabBar(
            controller: _tabController,
            tabs: [for (final config in configs) Tab(text: config.title)],
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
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
                IconButton(
                  tooltip: '置顶当前入口',
                  icon: const Icon(Icons.push_pin_outlined, size: 20),
                  onPressed: _pinCurrent,
                ),
                IconButton(
                  tooltip: '刷新',
                  icon: const Icon(Icons.refresh, size: 21),
                  onPressed: () => unawaited(
                    discovery.refreshCategory(
                      forceSchema: discovery.currentCategory?.isDynamic == true,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (discovery.categoryLoading) {
      return const VeneraLoadingIndicator();
    }
    if (discovery.categoryError != null) {
      return VeneraMessage(
        icon: Icons.cloud_off,
        message: '加载失败\n${discovery.categoryError}',
        action: FilledButton(
          onPressed: () => unawaited(discovery.refreshCategory()),
          child: const Text('重试'),
        ),
      );
    }
    final config = discovery.currentCategory;
    if (config == null) {
      return const VeneraMessage(message: '没有可用的分类');
    }
    if (config.mode == CategoryMode.directory) {
      return _buildDirectory(config);
    }
    return _buildFilter(config);
  }

  Widget _buildFilter(CategoryConfig config) {
    final groups = discovery.categoryGroups;
    final cards = discovery.categoryCards;
    final detailed = controller.isDetailedCardMode;
    final hasPoster = cards.any(
      (card) => card.aspectRatio == CardAspectRatio.poster,
    );
    final aspect = hasPoster ? 0.72 : 16 / 9;

    return CustomScrollView(
      key: const PageStorageKey('venera-categories'),
      slivers: [
        if (_visiblePins.isNotEmpty)
          SliverToBoxAdapter(
            child: _SectionTitle(
              title: '置顶入口',
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final pin in _visiblePins)
                    InputChip(
                      label: Text(pin.label),
                      onPressed: () => unawaited(discovery.applyPin(pin)),
                      onDeleted: () => discovery.removePin(pin.id),
                      deleteIcon: const Icon(Icons.close, size: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      side: BorderSide.none,
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHigh,
                    ),
                ],
              ),
            ),
          ),
        for (final group in groups)
          SliverToBoxAdapter(
            child: _SectionTitle(
              title: group.label,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in group.optionsFor(discovery.filters))
                    _FilterTag(
                      label: option.label,
                      selected: discovery.filters[group.key] == option.value,
                      onTap: () => unawaited(
                        discovery.changeFilter(group.key, option.value),
                      ),
                    ),
                ],
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Row(
              children: [
                const Text(
                  '内容',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${cards.length}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                const Spacer(),
                if (config.isDynamic)
                  Text(
                    '筛选选项来自动态分类',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (cards.isEmpty)
          const SliverToBoxAdapter(
            child: VeneraMessage(
              icon: Icons.filter_alt_off_outlined,
              message: '没有符合条件的内容',
            ),
          )
        else if (detailed)
          SliverList.builder(
            itemCount: cards.length,
            itemBuilder: (context, index) =>
                _buildCardTile(cards[index], detailed: true),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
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
                    (context, index) =>
                        _buildCardTile(cards[index], detailed: false),
                    childCount: cards.length,
                  ),
                );
              },
            ),
          ),
        if (discovery.categoryHasMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              child: Center(
                child: discovery.categoryLoadingMore
                    ? const CircularProgressIndicator()
                    : OutlinedButton(
                        onPressed: () =>
                            unawaited(discovery.loadMoreCategory()),
                        child: const Text('加载更多'),
                      ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCardTile(VideoCard card, {required bool detailed}) {
    final poster = card.aspectRatio == CardAspectRatio.poster;
    final isFav = controller.showFavoriteStatusOnTile && _isFavorite(card);
    final progress = controller.showHistoryStatusOnTile
        ? _progressFor(card)
        : null;
    final subtitle = [
      if (card.author != null) card.author!,
      if (card.durationText != null) card.durationText!,
    ].join(' · ');
    return VeneraVideoTile(
      key: ValueKey('category:${discovery.categoryProvider.sourceKey}:${card.videoId}'),
      title: card.title,
      coverPath: card.coverUrl,
      subtitle: subtitle,
      description: [
        if (card.statText != null) card.statText!,
        if (card.updatedAtText != null) card.updatedAtText!,
      ].join(' · '),
      badge: card.statusBadge,
      overlayBadges: [
        if (card.statusBadge != null) card.statusBadge!,
        if (card.durationText != null) card.durationText!,
      ],
      isFavorite: isFav,
      progress: progress,
      detailed: detailed,
      poster: poster,
      onToggleFavorite: () => _toggleFavorite(card),
      onTap: () => unawaited(_openCard(card)),
    );
  }

  Widget _buildDirectory(CategoryConfig config) {
    final cards = discovery.categoryCards;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Wrap(
            spacing: 2,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var index = 0; index < discovery.pathStack.length; index++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (index > 0)
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => unawaited(_jumpDirectory(index)),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: index == discovery.pathStack.length - 1
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          discovery.pathStack[index].label,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Divider(
          height: 1,
          thickness: 0.6,
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        Expanded(
          child: cards.isEmpty
              ? const VeneraMessage(
                  icon: Icons.folder_off_outlined,
                  message: '这个目录里没有内容',
                )
              : ListView.builder(
                  controller: _directoryScrollController,
                  padding: const EdgeInsets.only(top: 4, bottom: 24),
                  itemCount:
                      cards.length +
                      (discovery.categoryHasMore ||
                              discovery.categoryLoadingMore
                          ? 1
                          : 0),
                  itemBuilder: (context, index) {
                    if (index >= cards.length) {
                      return Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: discovery.categoryLoadingMore
                              ? const CircularProgressIndicator()
                              : OutlinedButton(
                                  onPressed: () =>
                                      unawaited(discovery.loadMoreCategory()),
                                  child: const Text('加载更多'),
                                ),
                        ),
                      );
                    }
                    final card = cards[index];
                    return ListTile(
                      leading: Icon(
                        card.isDirectory
                            ? Icons.folder_outlined
                            : Icons.movie_outlined,
                      ),
                      title: Text(
                        card.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: card.author == null
                          ? null
                          : Text(
                              card.author!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: Icon(
                        card.isDirectory
                            ? Icons.chevron_right
                            : Icons.play_arrow,
                      ),
                      onTap: () => unawaited(_openCard(card)),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _jumpDirectory(int index) async {
    await discovery.jumpDirectory(index);
    if (_directoryScrollController.hasClients) {
      _directoryScrollController.jumpTo(0);
    }
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Text(
            title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: child,
        ),
      ],
    );
  }
}

class _CategoryProviderSelector extends StatelessWidget {
  const _CategoryProviderSelector({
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

class _FilterTag extends StatelessWidget {
  const _FilterTag({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primaryContainer
          : scheme.primaryContainer.withValues(alpha: 0.36),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              color: selected
                  ? scheme.onPrimaryContainer
                  : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
