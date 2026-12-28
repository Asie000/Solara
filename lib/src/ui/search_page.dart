import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/discovery_models.dart';
import '../discovery/search_service.dart';
import '../downloads/download_manager.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'card_navigation.dart';
import 'format.dart';
import 'video_navigation.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({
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
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _queryController = TextEditingController();
  List<SearchSourceResult> _results = const [];
  List<LibraryVideo> _local = const [];
  final Set<String> _pendingSources = <String>{};
  String _scope = 'all';
  bool _searching = false;
  bool _searchingMore = false;
  bool _loaded = false;
  bool _canLoadMore = false;
  int _page = 1;
  String _lastQuery = '';
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _queryController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _search([String? overrideQuery]) async {
    final query = (overrideQuery ?? _queryController.text).trim();
    if (query.isEmpty) {
      return;
    }
    if (overrideQuery != null) {
      _queryController.text = query;
      _queryController.selection = TextSelection.fromPosition(
        TextPosition(offset: query.length),
      );
    }
    unawaited(widget.controller.addSearchHistory(query));
    final generation = ++_generation;
    final searchable = SearchService(
      widget.discovery.activeProviders,
    ).searchable;

    setState(() {
      _searching = true;
      _loaded = true;
      _searchingMore = false;
      _canLoadMore = false;
      _page = 1;
      _lastQuery = query;
      _local = const [];
      _results = const [];
      _pendingSources
        ..clear()
        ..addAll([for (final source in searchable) source.name]);
    });

    final tasks = <Future<void>>[
      widget.controller.repository
          .getVideos(query: query)
          .then((local) {
            if (!mounted || generation != _generation) return;
            setState(() => _local = local);
          })
          .catchError((_) {}),
      for (final source in searchable)
        () async {
          SearchSourceResult result;
          try {
            final items = await source
                .search(query, page: 1)
                .timeout(const Duration(seconds: 25));
            result = SearchSourceResult(source: source, items: items);
          } catch (error) {
            result = SearchSourceResult(
              source: source,
              items: const [],
              error: error,
            );
          }
          if (!mounted || generation != _generation) return;
          setState(() {
            _pendingSources.remove(source.name);
            _results = [..._results, result];
            if (result.items.isNotEmpty) {
              _canLoadMore = true;
            }
          });
        }(),
    ];

    await Future.wait(tasks);
    if (mounted && generation == _generation) {
      setState(() {
        _pendingSources.clear();
        _searching = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_searching || _searchingMore || !_canLoadMore) {
      return;
    }
    final query = _lastQuery;
    final generation = _generation;
    final nextPage = _page + 1;
    setState(() => _searchingMore = true);
    try {
      final nextResults = await SearchService(
        widget.discovery.activeProviders,
      ).search(query, page: nextPage);
      if (!mounted || generation != _generation || query != _lastQuery) {
        return;
      }
      final bySource = {
        for (final result in nextResults) result.source.sourceKey: result,
      };
      var added = 0;
      final merged = <SearchSourceResult>[];
      for (final current in _results) {
        final next = bySource[current.source.sourceKey];
        if (next == null || next.items.isEmpty) {
          merged.add(current);
          continue;
        }
        final seen = {for (final item in current.items) item.videoId};
        final additions = [
          for (final item in next.items)
            if (seen.add(item.videoId)) item,
        ];
        added += additions.length;
        merged.add(
          SearchSourceResult(
            source: current.source,
            items: [...current.items, ...additions],
            error: next.error,
          ),
        );
      }
      setState(() {
        _results = merged;
        _page = nextPage;
        _canLoadMore = added > 0;
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _searchingMore = false);
      }
    }
  }

  List<({String key, String label})> get _scopes => [
    (key: 'all', label: '全部'),
    (key: 'local', label: '本地片库'),
    for (final result in _results)
      if (result.items.isNotEmpty || result.error != null)
        (key: result.source.sourceKey, label: result.source.name),
  ];

  int get _visibleCount {
    final localCount = _scope == 'all' || _scope == 'local' ? _local.length : 0;
    final onlineCount = _results
        .where((result) => _scope == 'all' || result.source.sourceKey == _scope)
        .fold<int>(0, (total, result) => total + result.items.length);
    return localCount + onlineCount;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: VeneraAppBar(
        title: TextField(
          controller: _queryController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => unawaited(_search()),
          decoration: InputDecoration(
            hintText: '搜索本地与在线视频',
            border: InputBorder.none,
            isDense: true,
            suffixIcon: _queryController.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _generation++;
                      _queryController.clear();
                      setState(() {
                        _searching = false;
                        _pendingSources.clear();
                        _loaded = false;
                        _local = const [];
                        _results = const [];
                        _canLoadMore = false;
                        _scope = 'all';
                      });
                    },
                  ),
          ),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          IconButton(
            tooltip: '搜索',
            icon: const Icon(Icons.search),
            onPressed: _searching ? null : () => unawaited(_search()),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loaded)
            SizedBox(
              height: 50,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                itemCount: _scopes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final item = _scopes[index];
                  return VeneraOptionChip(
                    label: item.label,
                    selected: item.key == _scope,
                    onTap: () => setState(() => _scope = item.key),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                  );
                },
              ),
            ),
          if (_searching) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: LinearProgressIndicator(),
            ),
            if (_pendingSources.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '正在搜索：${_pendingSources.join('、')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
          Expanded(child: _buildBody(scheme)),
        ],
      ),
    );
  }

  Widget _buildBody(ColorScheme scheme) {
    if (!_loaded) {
      return _buildIdleBody(scheme);
    }
    if (_visibleCount == 0 && !_searching) {
      return VeneraMessage(
        icon: Icons.search_off,
        message: '没有找到「${_queryController.text.trim()}」',
      );
    }
    final children = <Widget>[];
    if (_scope == 'all' || _scope == 'local') {
      for (final video in _local) {
        children.add(
          _LocalResultTile(
            key: ValueKey('local:${video.id}'),
            video: video,
            onTap: () =>
                unawaited(openLocalDetails(context, widget.controller, video)),
          ),
        );
      }
    }
    for (final result in _results) {
      final source = result.source;
      if (_scope != 'all' && _scope != source.sourceKey) {
        continue;
      }
      if (result.error != null && result.items.isEmpty) {
        children.add(
          ListTile(
            leading: Icon(Icons.cloud_off, color: scheme.error),
            title: Text(source.name),
            subtitle: Text(
              result.error.toString(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
        continue;
      }
      for (final card in result.items) {
        children.add(
          _OnlineResultTile(
            key: ValueKey('${source.sourceKey}:${card.videoId}'),
            sourceName: source.name,
            card: card,
            onTap: () => unawaited(
              openDiscoveryCard(
                context: context,
                card: card,
                source: source,
                proxy: widget.proxy,
                controller: widget.controller,
                downloads: widget.downloads,
              ),
            ),
          ),
        );
      }
    }
    if (_scope != 'local' && _canLoadMore) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Center(
            child: _searchingMore
                ? const CircularProgressIndicator()
                : OutlinedButton(
                    onPressed: () => unawaited(_loadMore()),
                    child: const Text('加载更多'),
                  ),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 24),
      children: children,
    );
  }

  Widget _buildIdleBody(ColorScheme scheme) {
    final history = widget.controller.searchHistory;
    final providers = widget.discovery.activeProviders;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.search),
          title: const Text('搜索范围'),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final provider in providers)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  provider.name,
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (history.isNotEmpty) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history),
            title: const Text('搜索历史'),
            trailing: IconButton(
              tooltip: '清空搜索历史',
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed: () => unawaited(widget.controller.clearSearchHistory()),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final keyword in history)
                InputChip(
                  label: Text(keyword),
                  onPressed: () => unawaited(_search(keyword)),
                  onDeleted: () =>
                      unawaited(widget.controller.removeSearchHistory(keyword)),
                  deleteIcon: const Icon(Icons.close, size: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  side: BorderSide.none,
                  backgroundColor: scheme.surfaceContainerHigh,
                ),
            ],
          ),
        ] else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: VeneraMessage(
              icon: Icons.manage_search,
              message: '输入关键词开始搜索',
            ),
          ),
      ],
    );
  }
}

class _LocalResultTile extends StatelessWidget {
  const _LocalResultTile({super.key, required this.video, required this.onTap});

  final LibraryVideo video;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            SizedBox(
              width: 120,
              height: 68,
              child: VeneraCoverFrame(
                subtleShadow: true,
                child: MediaThumbnail(
                  imagePath: video.coverPath,
                  borderRadius: BorderRadius.zero,
                  semanticLabel: video.title,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    [
                      '本地片库',
                      if (video.episodeCount > 1) '${video.episodeCount} 集',
                      formatDuration(video.durationMs),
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
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

class _OnlineResultTile extends StatelessWidget {
  const _OnlineResultTile({
    super.key,
    required this.sourceName,
    required this.card,
    required this.onTap,
  });

  final String sourceName;
  final VideoCard card;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final poster = card.aspectRatio == CardAspectRatio.poster;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            SizedBox(
              width: poster ? 72 : 120,
              height: poster ? 100 : 68,
              child: VeneraCoverFrame(
                subtleShadow: true,
                child: MediaThumbnail(
                  imagePath: card.coverUrl,
                  borderRadius: BorderRadius.zero,
                  semanticLabel: card.title,
                  overlay: card.durationText == null
                      ? null
                      : Align(
                          alignment: Alignment.bottomRight,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: VeneraPillBadge(text: card.durationText!),
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    [sourceName, if (card.author != null) card.author!].join(
                      ' · ',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (card.statusBadge != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      card.statusBadge!,
                      style: TextStyle(fontSize: 11, color: scheme.primary),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}
