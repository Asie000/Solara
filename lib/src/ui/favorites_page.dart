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
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({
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
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  late final FavoriteRepository _favorites;
  final _searchController = TextEditingController();
  List<FavoriteRecord> _items = const [];
  String _query = '';
  String _sourceFilter = 'all';

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(widget.controller.repository.databases);
    _reload();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() => _items = _favorites.list(query: _query));
    }
  }

  List<String> get _sourceKeys {
    final keys = <String>[];
    for (final item in _items) {
      if (!keys.contains(item.sourceKey)) {
        keys.add(item.sourceKey);
      }
    }
    return keys;
  }

  String _sourceLabel(String sourceKey) {
    if (sourceKey == 'local') return '本地片库';
    return widget.discovery.providerByKey(sourceKey)?.name ?? sourceKey;
  }

  List<FavoriteRecord> get _visibleItems {
    if (_sourceFilter == 'all') return _items;
    return [
      for (final item in _items)
        if (item.sourceKey == _sourceFilter) item,
    ];
  }

  Future<void> _open(FavoriteRecord record) async {
    if (record.sourceKey == 'local' && record.itemType == 'local') {
      final videoId = int.tryParse(record.itemId);
      final video = videoId == null
          ? null
          : await widget.controller.repository.getVideo(videoId);
      if (mounted && video != null) {
        await openLocalDetails(context, widget.controller, video);
      }
      _reload();
      return;
    }
    final rawCard = record.payload['card'];
    if (rawCard is! Map) {
      return;
    }
    final source = widget.discovery.providerByKey(record.sourceKey);
    if (source == null) {
      return;
    }
    final card = VideoCard.fromJson(Map<String, dynamic>.from(rawCard));
    await openDiscoveryCard(
      context: context,
      card: card,
      source: source,
      proxy: widget.proxy,
      controller: widget.controller,
      downloads: widget.downloads,
    );
    _reload();
  }

  void _remove(FavoriteRecord item) {
    _favorites.remove(
      itemType: item.itemType,
      itemId: item.itemId,
      sourceKey: item.sourceKey,
    );
    _reload();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已取消收藏「${item.title}」'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              _favorites.toggle(
                itemType: item.itemType,
                itemId: item.itemId,
                sourceKey: item.sourceKey,
                title: item.title,
                subtitle: item.subtitle,
                coverPath: item.coverPath,
                payload: item.payload,
              );
              _reload();
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sources = _sourceKeys;
    final visible = _visibleItems;
    return Scaffold(
      appBar: VeneraAppBar(
        title: const Text('收藏'),
        actions: [
          IconButton(
            tooltip: '刷新收藏',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _searchController,
              onChanged: (value) {
                _query = value;
                _reload();
              },
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索收藏',
                prefixIcon: const Icon(Icons.search, size: 19),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          _query = '';
                          _reload();
                        },
                      ),
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          if (sources.length > 1)
            SizedBox(
              height: 46,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                itemCount: sources.length + 1,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final key = index == 0 ? 'all' : sources[index - 1];
                  final label = index == 0 ? '全部' : _sourceLabel(key);
                  return VeneraOptionChip(
                    label: label,
                    selected: _sourceFilter == key,
                    onTap: () => setState(() => _sourceFilter = key),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                  );
                },
              ),
            ),
          Expanded(
            child: visible.isEmpty
                ? VeneraMessage(
                    icon: Icons.bookmark_border,
                    message: _query.isEmpty ? '还没有收藏内容' : '没有匹配的收藏',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      thickness: 0.6,
                      indent: 112,
                      color: scheme.outlineVariant,
                    ),
                    itemBuilder: (context, index) {
                      final item = visible[index];
                      return InkWell(
                        key: ValueKey('fav:${item.sourceKey}:${item.itemType}:${item.itemId}'),
                        onTap: () => unawaited(_open(item)),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 92,
                                height: 54,
                                child: VeneraCoverFrame(
                                  subtleShadow: true,
                                  child: MediaThumbnail(
                                    imagePath: item.coverPath,
                                    borderRadius: BorderRadius.zero,
                                    semanticLabel: item.title,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      [
                                        _sourceLabel(item.sourceKey),
                                        if (item.subtitle.isNotEmpty)
                                          item.subtitle,
                                      ].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '取消收藏',
                                icon: const Icon(
                                  Icons.bookmark_remove_outlined,
                                ),
                                onPressed: () => _remove(item),
                              ),
                            ],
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
}
