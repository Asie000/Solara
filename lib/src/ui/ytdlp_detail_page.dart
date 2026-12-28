import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../discovery/discovery_models.dart';
import '../discovery/ytdlp_source.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../plugins/ytdlp_bridge.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'player_page.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class YtDlpDetailPage extends StatefulWidget {
  const YtDlpDetailPage({
    super.key,
    required this.source,
    required this.card,
    required this.proxy,
    required this.controller,
    this.downloads,
    this.autoPlay = false,
  });

  final YtDlpSource source;
  final VideoCard card;
  final StreamProxyService proxy;
  final LibraryController controller;
  final DownloadManager? downloads;
  final bool autoPlay;

  @override
  State<YtDlpDetailPage> createState() => _YtDlpDetailPageState();
}

class _YtDlpDetailPageState extends State<YtDlpDetailPage> {
  YtDlpPlayback? _playback;
  String? _error;
  bool _loading = true;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final playback = await widget.source.resolve(widget.card.videoId);
      if (mounted) {
        setState(() {
          _playback = playback;
          _loading = false;
        });
        if (widget.autoPlay) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(_play(playback));
            }
          });
        }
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

  Future<void> _play(YtDlpPlayback playback) async {
    if (_starting || !widget.proxy.isRunning) return;
    setState(() => _starting = true);
    try {
      Uri? uri;
      String container = 'MP4';
      if (playback.videoStreams.isNotEmpty &&
          playback.audioStreams.isNotEmpty) {
        final video = playback.videoStreams.first;
        final audio = playback.audioStreams.first;
        final videoProxy = await widget.proxy.register(
          upstreamUri: video.url,
          headers: video.headers,
        );
        final audioProxy = await widget.proxy.register(
          upstreamUri: audio.url,
          headers: audio.headers,
        );
        final manifest = widget.source.buildDashManifest(
          durationSeconds: playback.durationSeconds,
          video: video,
          audio: audio,
          videoProxyUri: videoProxy.proxyUri,
          audioProxyUri: audioProxy.proxyUri,
        );
        uri = (await widget.proxy.registerInline(content: manifest)).proxyUri;
        container = 'DASH';
      } else if (playback.progressiveStreams.isNotEmpty) {
        final stream = playback.progressiveStreams.first;
        uri = (await widget.proxy.register(
          upstreamUri: stream.url,
          headers: stream.headers,
        )).proxyUri;
      }
      if (uri == null) throw StateError('yt-dlp 没有返回可用格式');
      final now = DateTime.now();
      final hash = _negativeId(widget.card.videoId);
      final episode = LocalEpisode(
        id: hash,
        videoId: hash,
        filePath: uri.toString(),
        fileName: '${widget.card.title}.mp4',
        fileSize: 0,
        fileMtime: now.millisecondsSinceEpoch,
        extension: container == 'DASH' ? '.mpd' : '.mp4',
        title: widget.card.title,
        seasonNumber: 1,
        episodeNumber: 1,
        durationMs: playback.durationSeconds * 1000,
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
        id: hash,
        folderId: -1,
        groupKey: 'youtube::${widget.card.videoId}',
        title: playback.title.isEmpty ? widget.card.title : playback.title,
        originalTitle: playback.uploader,
        kind: 'standalone',
        relativePath: widget.card.videoId,
        coverPath: playback.thumbnail.isEmpty
            ? widget.card.coverUrl
            : playback.thumbnail,
        episodeCount: 1,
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
            progressVideoKey: widget.card.videoId,
            progressLineName: 'yt-dlp',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('无法播放：$error')));
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _download(YtDlpPlayback playback) async {
    final manager = widget.downloads;
    if (manager == null) {
      return;
    }
    if (playback.progressiveStreams.isEmpty &&
        (playback.videoStreams.isEmpty || playback.audioStreams.isEmpty)) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('当前 YouTube 格式不支持直接下载')));
      }
      return;
    }
    if (playback.progressiveStreams.isEmpty && !manager.ffmpegAvailable) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('请先在「设置 → 工具」配置 ffmpeg，再下载高画质 DASH')),
          );
      }
      return;
    }
    final progressive = playback.progressiveStreams.firstOrNull;
    final video = playback.videoStreams.firstOrNull;
    final audio = playback.audioStreams.firstOrNull;
    final useDash = progressive == null && video != null && audio != null;
    await manager.enqueue(
      DownloadRequest(
        sourceKey: widget.source.sourceKey,
        videoId: widget.card.videoId,
        episodeId: widget.card.videoId,
        title: playback.title.isEmpty ? widget.card.title : playback.title,
        episodeTitle: playback.uploader,
        lineName: useDash ? 'yt-dlp · DASH' : 'yt-dlp',
        url: (useDash ? video.url : progressive!.url).toString(),
        fileName: '${widget.card.title}.mp4',
        coverUrl: playback.thumbnail,
        headers: useDash ? video.headers : progressive!.headers,
        mediaKind: useDash ? 'dash' : 'http',
        audioUrl: useDash ? audio.url.toString() : '',
        audioHeaders: useDash ? audio.headers : const {},
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已加入离线下载')));
    }
  }

  static int _negativeId(String key) {
    final bytes = sha1.convert(utf8.encode(key)).bytes;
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
    if (_loading) return const VeneraLoadingIndicator();
    if (_error != null || _playback == null) {
      final rawError = _error ?? '无法解析视频';
      final isBotCheck =
          rawError.contains('Sign in to confirm') ||
          rawError.contains('not a bot');
      final message = isBotCheck
          ? 'YouTube 触发了人机验证（需登录态）。\n请在「设置 → 工具 → yt-dlp Cookies」配置 cookies.txt 或浏览器名称后重试。'
          : rawError;
      return VeneraMessage(
        icon: Icons.cloud_off,
        message: message,
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }
    final playback = _playback!;
    final title = playback.title.isEmpty ? widget.card.title : playback.title;
    final cover = playback.thumbnail.isEmpty
        ? widget.card.coverUrl
        : playback.thumbnail;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: MediaThumbnail(imagePath: cover, semanticLabel: title),
        ),
        const SizedBox(height: 16),
        Text(title, style: const TextStyle(fontSize: 21)),
        const SizedBox(height: 6),
        Text(playback.uploader),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _starting ? null : () => unawaited(_play(playback)),
              icon: const Icon(Icons.play_arrow),
              label: Text(_starting ? '正在解析' : '播放'),
            ),
            if (widget.downloads != null)
              OutlinedButton.icon(
                onPressed: () => unawaited(_download(playback)),
                icon: const Icon(Icons.download_outlined),
                label: const Text('下载'),
              ),
          ],
        ),
      ],
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
