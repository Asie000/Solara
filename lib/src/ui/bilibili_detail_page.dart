import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../data/favorite_repository.dart';
import '../data/models.dart';
import '../discovery/bilibili_models.dart';
import '../discovery/bilibili_source.dart';
import '../discovery/discovery_models.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../media/danmaku.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'player_page.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class BilibiliDetailPage extends StatefulWidget {
  const BilibiliDetailPage({
    super.key,
    required this.source,
    required this.card,
    required this.proxy,
    required this.controller,
    this.downloads,
    this.resumeEpisodeId,
    this.resumeLineName,
    this.autoPlay = false,
  });

  final BilibiliSource source;
  final VideoCard card;
  final StreamProxyService proxy;
  final LibraryController controller;
  final DownloadManager? downloads;
  final int? resumeEpisodeId;
  final String? resumeLineName;
  final bool autoPlay;

  @override
  State<BilibiliDetailPage> createState() => _BilibiliDetailPageState();
}

class _BilibiliDetailPageState extends State<BilibiliDetailPage> {
  BilibiliVideoDetail? _detail;
  String? _error;
  bool _loading = true;
  bool _starting = false;
  int _pageIndex = 0;
  int _quality = 80;
  bool _favorite = false;
  late final FavoriteRepository _favorites;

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

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await widget.source.detail(widget.card.videoId);
      if (!mounted) return;
      var pageIndex = 0;
      if (detail != null && widget.resumeEpisodeId != null) {
        final cid = widget.resumeEpisodeId!.abs() - 1;
        final found = detail.pages.indexWhere((page) => page.cid == cid);
        if (found >= 0) {
          pageIndex = found;
        }
      }
      final lineName = widget.resumeLineName ?? '';
      final quality = lineName.contains('360P')
          ? 16
          : lineName.contains('480P')
          ? 32
          : lineName.contains('720P')
          ? 64
          : 80;
      setState(() {
        _detail = detail;
        _loading = false;
        _error = detail == null ? '没有找到这个视频的详情' : null;
        _pageIndex = pageIndex;
        _quality = quality;
      });
      if (widget.autoPlay &&
          detail != null &&
          detail.pages.isNotEmpty &&
          mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(_play(detail));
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

  void _toggleFavorite() {
    final value = _favorites.toggle(
      itemType: 'video',
      itemId: widget.card.videoId,
      sourceKey: widget.source.sourceKey,
      title: widget.card.title,
      subtitle: widget.card.author ?? widget.source.name,
      coverPath: widget.card.coverUrl,
      payload: {'card': widget.card.toJson()},
    );
    setState(() => _favorite = value);
  }

  Future<void> _play(BilibiliVideoDetail detail) async {
    if (_starting || detail.pages.isEmpty) return;
    if (!widget.proxy.isRunning) {
      _message('本地流媒体代理未启动');
      return;
    }
    setState(() => _starting = true);
    final page = detail.pages[_pageIndex.clamp(0, detail.pages.length - 1)];
    try {
      var playback = await widget.source.playback(
        bvid: detail.bvid,
        cid: page.cid,
        quality: _quality,
        dash: false,
      );
      if (playback.progressiveUrls.isEmpty &&
          (playback.videoStreams.isEmpty || playback.audioStreams.isEmpty)) {
        playback = await widget.source.playback(
          bvid: detail.bvid,
          cid: page.cid,
          quality: _quality,
          dash: true,
        );
      }
      Uri? playbackUri;
      String extension = '.mp4';
      String container = 'DASH';
      if (playback.videoStreams.isNotEmpty &&
          playback.audioStreams.isNotEmpty) {
        final video = _chooseVideo(playback.videoStreams);
        final audio = [...playback.audioStreams]
          ..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
        final videoProxy = await widget.proxy.register(
          upstreamUri: video.url,
          headers: widget.source.playbackHeaders,
        );
        final audioProxy = await widget.proxy.register(
          upstreamUri: audio.first.url,
          headers: widget.source.playbackHeaders,
        );
        final manifest = widget.source.buildDashManifest(
          durationSeconds: playback.durationSeconds > 0
              ? playback.durationSeconds
              : page.durationSeconds,
          video: video,
          audio: audio.first,
          videoProxyUri: videoProxy.proxyUri,
          audioProxyUri: audioProxy.proxyUri,
        );
        playbackUri = (await widget.proxy.registerInline(content: manifest))
            .proxyUri;
        extension = '.mpd';
      } else if (playback.progressiveUrls.isNotEmpty) {
        playbackUri = (await widget.proxy.register(
          upstreamUri: playback.progressiveUrls.first,
          headers: widget.source.playbackHeaders,
        )).proxyUri;
        container = 'MP4';
      }
      if (playbackUri == null) {
        throw StateError('Bilibili 没有返回可用播放流');
      }
      final now = DateTime.now();
      final digest = sha1
          .convert(utf8.encode('${detail.bvid}:${page.cid}:$_quality'))
          .bytes;
      var hash = 0;
      for (final byte in digest.take(4)) {
        hash = ((hash << 8) | byte) & 0x3fffffff;
      }
      final videoId = -(hash + 1);
      final episode = LocalEpisode(
        id: -(page.cid.abs() + 1),
        videoId: videoId,
        filePath: playbackUri.toString(),
        fileName: '${detail.title}-${page.page}.mpd',
        fileSize: 0,
        fileMtime: now.millisecondsSinceEpoch,
        extension: extension,
        title: page.part.isEmpty ? 'P${page.page}' : page.part,
        seasonNumber: 1,
        episodeNumber: page.page,
        durationMs:
            (playback.durationSeconds > 0
                ? playback.durationSeconds
                : page.durationSeconds) *
            1000,
        width: 0,
        height: 0,
        videoCodec: '',
        audioCodec: '',
        container: container,
        probeStatus: 'ready',
        createdAt: now,
        updatedAt: now,
      );
      final video = LibraryVideo(
        id: videoId,
        folderId: -1,
        groupKey: 'bilibili::${detail.bvid}',
        title: detail.title,
        originalTitle: detail.author,
        kind: detail.pages.length > 1 ? 'series' : 'standalone',
        relativePath: detail.bvid,
        coverPath: detail.coverUrl,
        episodeCount: detail.pages.length,
        primaryEpisodeId: episode.id,
        primaryFilePath: episode.filePath,
        createdAt: now,
        updatedAt: now,
      );
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (context) => PlayerPage(
            controller: widget.controller,
            video: video,
            episode: episode,
            episodes: [episode],
            remote: true,
            progressSourceKey: widget.source.sourceKey,
            progressVideoKey: detail.bvid,
            progressLineName:
                'Bilibili · ${_qualityLabel(playback.quality > 0 ? playback.quality : _quality)}',
            danmakuLoader: (_) async {
              final items = await widget.source.danmaku(page.cid);
              return [
                for (final item in items)
                  DanmakuEntry(
                    timeMs: item.timeMs,
                    text: item.text,
                    color: Color(0xFF000000 | item.color),
                    mode: item.mode,
                  ),
              ];
            },
          ),
        ),
      );
    } catch (error) {
      _message('无法开始播放：$error');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _download(BilibiliVideoDetail detail) async {
    final manager = widget.downloads;
    final page = detail.pages[_pageIndex.clamp(0, detail.pages.length - 1)];
    if (manager == null || detail.pages.isEmpty) return;
    try {
      final playback = await widget.source.playback(
        bvid: detail.bvid,
        cid: page.cid,
        quality: _quality,
      );
      final episodeTitle = page.part.isEmpty ? 'P${page.page}' : page.part;
      if (playback.progressiveUrls.isNotEmpty) {
        await manager.enqueue(
          DownloadRequest(
            sourceKey: widget.source.sourceKey,
            videoId: detail.bvid,
            episodeId: page.cid.toString(),
            title: detail.title,
            episodeTitle: episodeTitle,
            lineName: 'Bilibili',
            url: playback.progressiveUrls.first.toString(),
            fileName: '${detail.title}-${page.page}.mp4',
            coverUrl: detail.coverUrl,
            headers: widget.source.playbackHeaders,
          ),
        );
      } else if (playback.videoStreams.isNotEmpty &&
          playback.audioStreams.isNotEmpty) {
        if (!manager.ffmpegAvailable) {
          _message('请先在「设置 → 工具」配置 ffmpeg，再下载 DASH 清晰度');
          return;
        }
        final video = _chooseVideo(playback.videoStreams);
        final audio = [...playback.audioStreams]
          ..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
        await manager.enqueue(
          DownloadRequest(
            sourceKey: widget.source.sourceKey,
            videoId: detail.bvid,
            episodeId: page.cid.toString(),
            title: detail.title,
            episodeTitle: episodeTitle,
            lineName: 'Bilibili · ${_qualityLabel(_quality)}',
            url: video.url.toString(),
            fileName: '${detail.title}-${page.page}.mp4',
            coverUrl: detail.coverUrl,
            headers: widget.source.playbackHeaders,
            mediaKind: 'dash',
            audioUrl: audio.first.url.toString(),
            audioHeaders: widget.source.playbackHeaders,
          ),
        );
      } else {
        _message('Bilibili 没有返回可下载的音视频流');
        return;
      }
      _message('已加入离线下载');
    } catch (error) {
      _message('无法添加下载：$error');
    }
  }

  BilibiliMediaStream _chooseVideo(List<BilibiliMediaStream> streams) {
    final targetHeight = switch (_quality) {
      16 => 360,
      32 => 480,
      64 => 720,
      _ => 1080,
    };
    final filtered =
        streams
            .where((item) => item.height > 0 && item.height <= targetHeight)
            .toList()
          ..sort((a, b) => b.height.compareTo(a.height));
    if (filtered.isNotEmpty) return filtered.first;
    final sorted = [...streams]
      ..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    return sorted.first;
  }

  static String _qualityLabel(int qn) => switch (qn) {
    16 => '360P',
    32 => '480P',
    64 => '720P',
    _ => '1080P',
  };

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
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
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const VeneraLoadingIndicator();
    final detail = _detail;
    if (_error != null || detail == null) {
      return VeneraMessage(
        icon: Icons.cloud_off,
        message: _error ?? '没有详情',
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final page = detail.pages.isEmpty
        ? const BilibiliPage(cid: 0, page: 1, part: '', durationSeconds: 0)
        : detail.pages[_pageIndex.clamp(0, detail.pages.length - 1)];
    return ListView(
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 224,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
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
                    const SizedBox(height: 8),
                    Text(detail.author),
                    if (detail.typename.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        detail.typename,
                        style: TextStyle(color: scheme.primary),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 0.6, color: scheme.outlineVariant),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              const Text('选集', style: TextStyle(fontSize: 20)),
              const Spacer(),
              DropdownButton<int>(
                value: _quality,
                underline: const SizedBox.shrink(),
                onChanged: (value) {
                  if (value != null) setState(() => _quality = value);
                },
                items: const [
                  DropdownMenuItem(value: 16, child: Text('360P')),
                  DropdownMenuItem(value: 32, child: Text('480P')),
                  DropdownMenuItem(value: 64, child: Text('720P')),
                  DropdownMenuItem(value: 80, child: Text('1080P')),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var index = 0; index < detail.pages.length; index++)
                ChoiceChip(
                  label: Text(
                    detail.pages[index].part.isEmpty
                        ? 'P${detail.pages[index].page}'
                        : 'P${detail.pages[index].page} ${detail.pages[index].part}',
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: index == _pageIndex,
                  onSelected: (_) => setState(() => _pageIndex = index),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  side: BorderSide.none,
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: _starting ? null : () => unawaited(_play(detail)),
                icon: _starting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow),
                label: Text('播放 P${page.page}'),
              ),
              if (widget.downloads != null) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => unawaited(_download(detail)),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('下载'),
                ),
              ],
            ],
          ),
        ),
        if (detail.description.isNotEmpty) ...[
          Divider(height: 1, thickness: 0.6, color: scheme.outlineVariant),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 6),
            child: Text('简介', style: TextStyle(fontSize: 20)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(
              detail.description,
              style: const TextStyle(height: 1.55),
            ),
          ),
        ],
      ],
    );
  }
}
