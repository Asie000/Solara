import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../data/favorite_repository.dart';
import '../data/models.dart';
import '../discovery/discovery_models.dart';
import '../discovery/maccms_models.dart';
import '../discovery/maccms_source.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'player_page.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class MacCmsDetailPage extends StatefulWidget {
  const MacCmsDetailPage({
    super.key,
    required this.source,
    required this.card,
    required this.proxy,
    required this.controller,
    this.downloads,
    this.resumeLineName,
    this.resumeEpisodeTitle,
    this.resumeEpisodeId,
    this.autoPlay = false,
  });

  final MacCmsSource source;
  final VideoCard card;
  final StreamProxyService proxy;
  final LibraryController controller;
  final DownloadManager? downloads;
  final String? resumeLineName;
  final String? resumeEpisodeTitle;
  final int? resumeEpisodeId;
  final bool autoPlay;

  @override
  State<MacCmsDetailPage> createState() => _MacCmsDetailPageState();
}

class _MacCmsDetailPageState extends State<MacCmsDetailPage> {
  MacCmsVideoDetail? _detail;
  String? _error;
  bool _loading = true;
  bool _startingPlayback = false;
  bool _addingDownload = false;
  bool _favorite = false;
  late final FavoriteRepository _favorites;
  int _selectedLine = 0;

  int get _videoId => int.tryParse(widget.card.videoId) ?? 0;

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(widget.controller.repository.databases);
    _favorite = _favorites.isFavorite(
      itemType: 'video',
      itemId: widget.card.videoId,
      sourceKey: widget.source.sourceKey,
    );
    _load();
  }

  void _toggleFavorite() {
    final value = _favorites.toggle(
      itemType: 'video',
      itemId: widget.card.videoId,
      sourceKey: widget.source.sourceKey,
      title: widget.card.title,
      subtitle: widget.source.name,
      coverPath: widget.card.coverUrl,
      payload: {'card': widget.card.toJson()},
    );
    setState(() => _favorite = value);
  }

  Future<void> _download(MacCmsVideoDetail detail, int episodeIndex) async {
    final manager = widget.downloads;
    if (manager == null || _addingDownload) {
      return;
    }
    final line = detail.playLines[_selectedLine];
    final lineEpisodes = line.episodes;
    final index = episodeIndex.clamp(0, lineEpisodes.length - 1);
    final item = lineEpisodes[index];
    final upstream = widget.source.resolvePlaybackUri(item.url);
    if (upstream == null) {
      return;
    }
    setState(() => _addingDownload = true);
    try {
      final isHls =
          upstream.path.toLowerCase().endsWith('.m3u8') ||
          upstream.path.toLowerCase().endsWith('.m3u');
      await manager.enqueue(
        DownloadRequest(
          sourceKey: widget.source.sourceKey,
          videoId: _videoId.toString(),
          episodeId: '${line.name}:$index:${item.name}',
          title: detail.title,
          episodeTitle: item.name,
          lineName: line.name,
          url: upstream.toString(),
          fileName: upstream.pathSegments.isEmpty
              ? item.name
              : upstream.pathSegments.last,
          coverUrl: detail.coverUrl,
          headers: widget.source.playbackHeaders,
          mediaKind: isHls ? 'hls' : 'http',
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('已将「${item.name}」加入离线下载')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('无法添加下载：$error')));
      }
    } finally {
      if (mounted) {
        setState(() => _addingDownload = false);
      }
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await widget.source.detail(_videoId);
      if (!mounted) {
        return;
      }
      var lineIndex = 0;
      var episodeIndex = 0;
      if (detail != null && detail.playLines.isNotEmpty) {
        final wantedLine = widget.resumeLineName?.trim() ?? '';
        if (wantedLine.isNotEmpty) {
          final found = detail.playLines.indexWhere(
            (line) => line.name == wantedLine,
          );
          if (found >= 0) {
            lineIndex = found;
          }
        }
        final line = detail.playLines[lineIndex];
        final wantedEpisode = widget.resumeEpisodeTitle?.trim() ?? '';
        if (wantedEpisode.isNotEmpty) {
          final found = line.episodes.indexWhere(
            (episode) => episode.name == wantedEpisode,
          );
          if (found >= 0) {
            episodeIndex = found;
          }
        } else if (widget.resumeEpisodeId != null) {
          final numeric = widget.resumeEpisodeId!.abs() % 100;
          if (numeric > 0) {
            episodeIndex = numeric - 1;
          }
        }
        if (line.episodes.isNotEmpty) {
          episodeIndex = episodeIndex.clamp(0, line.episodes.length - 1);
        }
      }
      setState(() {
        _detail = detail;
        _loading = false;
        _error = detail == null ? '没有找到这个视频的详情' : null;
        _selectedLine = lineIndex;
      });
      if (widget.autoPlay &&
          detail != null &&
          detail.playLines.isNotEmpty &&
          detail.playLines[_selectedLine].episodes.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(_play(detail, episodeIndex));
          }
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _play(MacCmsVideoDetail detail, int episodeIndex) async {
    if (_startingPlayback) {
      return;
    }
    final line = detail.playLines[_selectedLine];
    if (!widget.proxy.isRunning) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('本地流媒体代理未启动')));
      return;
    }
    setState(() => _startingPlayback = true);
    try {
      final episodes = <LocalEpisode>[];
      final now = DateTime.now();
      final videoId = _stableNegativeId('${widget.source.sourceKey}:$_videoId');
      for (var index = 0; index < line.episodes.length; index++) {
        final item = line.episodes[index];
        final upstream = widget.source.resolvePlaybackUri(item.url);
        if (upstream == null) {
          continue;
        }
        final isHls =
            upstream.path.toLowerCase().endsWith('.m3u8') ||
            upstream.path.toLowerCase().endsWith('.m3u');
        final registered = await widget.proxy.register(
          upstreamUri: upstream,
          headers: widget.source.playbackHeaders,
          rewriteHls: isHls,
          adSegmentPatterns: isHls ? MacCmsSource.defaultAdPatterns : const [],
        );
        episodes.add(
          LocalEpisode(
            id: -(videoId.abs() * 100 + index + 1),
            videoId: videoId,
            filePath: registered.proxyUri.toString(),
            fileName: upstream.pathSegments.isEmpty
                ? item.url
                : upstream.pathSegments.last,
            fileSize: 0,
            fileMtime: now.millisecondsSinceEpoch,
            extension: isHls ? '.m3u8' : '.mp4',
            title: item.name,
            seasonNumber: 1,
            episodeNumber: index + 1,
            durationMs: 0,
            width: 0,
            height: 0,
            videoCodec: '',
            audioCodec: '',
            container: isHls ? 'HLS' : '',
            probeStatus: 'ready',
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
      if (!mounted) {
        return;
      }
      if (episodes.isEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('这条线路没有有效播放地址')));
        return;
      }
      final selected = episodes[episodeIndex.clamp(0, episodes.length - 1)];
      final video = LibraryVideo(
        id: videoId,
        folderId: -1,
        groupKey: 'maccms::${widget.source.sourceKey}::$_videoId',
        title: detail.title,
        originalTitle: widget.source.name,
        kind: episodes.length > 1 ? 'series' : 'standalone',
        relativePath: '',
        year: int.tryParse(detail.year),
        coverPath: detail.coverUrl,
        episodeCount: episodes.length,
        primaryEpisodeId: episodes.first.id,
        primaryFilePath: episodes.first.filePath,
        createdAt: now,
        updatedAt: now,
      );
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (context) => PlayerPage(
            controller: widget.controller,
            video: video,
            episode: selected,
            episodes: episodes,
            remote: true,
            progressSourceKey: widget.source.sourceKey,
            progressVideoKey: _videoId.toString(),
            progressLineName: line.name,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('无法开始播放：$error')));
      }
    } finally {
      if (mounted) {
        setState(() => _startingPlayback = false);
      }
    }
  }

  static int _stableNegativeId(String value) {
    final bytes = sha1.convert(utf8.encode(value)).bytes;
    var hash = 0;
    for (final byte in bytes.take(4)) {
      hash = ((hash << 8) | byte) & 0x3fffffff;
    }
    return -(hash + 1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: VeneraAppBar(
        title: Text(widget.source.name),
        actions: [
          IconButton(
            tooltip: _favorite ? '取消收藏' : '收藏',
            icon: Icon(_favorite ? Icons.bookmark : Icons.bookmark_border),
            onPressed: _toggleFavorite,
          ),
          IconButton(
            tooltip: '刷新详情',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const VeneraLoadingIndicator();
    }
    if (_error != null || _detail == null) {
      return VeneraMessage(
        icon: Icons.cloud_off,
        message: _error ?? '没有详情',
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }
    final detail = _detail!;
    final scheme = Theme.of(context).colorScheme;
    final lines = detail.playLines;
    final line = lines.isEmpty
        ? const MacCmsPlayLine(name: '', episodes: [])
        : lines[_selectedLine.clamp(0, lines.length - 1)];
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: MediaQuery.sizeOf(context).width <= 500 ? 112 : 146,
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: MediaThumbnail(
                      imagePath: detail.coverUrl,
                      semanticLabel: detail.title,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        detail.title,
                        style: const TextStyle(fontSize: 21, height: 1.25),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.source.name,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (detail.remarks.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        _InfoTag(
                          label: detail.remarks,
                          color: scheme.primaryContainer,
                          textColor: scheme.onPrimaryContainer,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (detail.typeName.isNotEmpty)
                  _InfoTag(
                    label: detail.typeName,
                    color: scheme.secondaryContainer,
                    textColor: scheme.onSecondaryContainer,
                  ),
                if (detail.year.isNotEmpty)
                  _InfoTag(
                    label: detail.year,
                    color: scheme.tertiaryContainer,
                    textColor: scheme.onTertiaryContainer,
                  ),
                if (detail.area.isNotEmpty)
                  _InfoTag(
                    label: detail.area,
                    color: scheme.surfaceContainerHigh,
                    textColor: scheme.onSurface,
                  ),
                if (detail.language.isNotEmpty)
                  _InfoTag(
                    label: detail.language,
                    color: scheme.surfaceContainerHigh,
                    textColor: scheme.onSurface,
                  ),
                if (detail.score.isNotEmpty)
                  _InfoTag(
                    label: '评分 ${detail.score}',
                    color: scheme.surfaceContainerHigh,
                    textColor: scheme.onSurface,
                  ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Divider(
            height: 1,
            thickness: 0.6,
            color: scheme.outlineVariant,
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: const Text('播放线路', style: TextStyle(fontSize: 20)),
          ),
        ),
        if (lines.isEmpty)
          const SliverToBoxAdapter(
            child: VeneraMessage(icon: Icons.link_off, message: '这个视频没有可用播放地址'),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var index = 0; index < lines.length; index++)
                    ChoiceChip(
                      label: Text(lines[index].name),
                      selected: _selectedLine == index,
                      onSelected: (_) => setState(() => _selectedLine = index),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      side: BorderSide.none,
                    ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var index = 0; index < line.episodes.length; index++)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          onPressed: _startingPlayback
                              ? null
                              : () => unawaited(_play(detail, index)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.play_arrow, size: 17),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  line.episodes[index].name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.downloads != null) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: '下载这一集',
                            onPressed: _addingDownload
                                ? null
                                : () => unawaited(_download(detail, index)),
                            icon: const Icon(Icons.download_outlined, size: 19),
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
        if (detail.director.isNotEmpty || detail.actor.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Divider(
              height: 1,
              thickness: 0.6,
              color: scheme.outlineVariant,
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (detail.director.isNotEmpty) Text('导演：${detail.director}'),
                  if (detail.actor.isNotEmpty) Text('主演：${detail.actor}'),
                ],
              ),
            ),
          ),
        ],
        if (detail.description.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
              child: const Text('简介', style: TextStyle(fontSize: 20)),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
              child: Text(
                detail.description,
                style: const TextStyle(height: 1.55),
              ),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

class _InfoTag extends StatelessWidget {
  const _InfoTag({
    required this.label,
    required this.color,
    required this.textColor,
  });

  final String label;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: TextStyle(fontSize: 12, color: textColor)),
    );
  }
}
