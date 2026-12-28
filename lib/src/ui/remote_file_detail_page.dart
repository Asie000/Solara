import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../data/favorite_repository.dart';
import '../data/models.dart';
import '../discovery/discovery_models.dart';
import '../discovery/remote_file_models.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'player_page.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class RemoteFileDetailPage extends StatefulWidget {
  const RemoteFileDetailPage({
    super.key,
    required this.source,
    required this.card,
    required this.proxy,
    required this.controller,
    this.downloads,
    this.autoPlay = false,
  });

  final RemoteFileSource source;
  final VideoCard card;
  final StreamProxyService proxy;
  final LibraryController controller;
  final DownloadManager? downloads;
  final bool autoPlay;

  @override
  State<RemoteFileDetailPage> createState() => _RemoteFileDetailPageState();
}

class _RemoteFileDetailPageState extends State<RemoteFileDetailPage> {
  bool _starting = false;
  bool _addingDownload = false;
  bool _favorite = false;
  late final FavoriteRepository _favorites;

  RemoteFileEntry get _entry =>
      remoteEntryFromCard(widget.card, widget.source.sourceKey);

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(widget.controller.repository.databases);
    _favorite = _favorites.isFavorite(
      itemType: 'remote',
      itemId: _entry.path,
      sourceKey: widget.source.sourceKey,
    );
    if (widget.autoPlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_play());
        }
      });
    }
  }

  void _toggleFavorite() {
    final value = _favorites.toggle(
      itemType: 'remote',
      itemId: _entry.path,
      sourceKey: widget.source.sourceKey,
      title: widget.card.title,
      subtitle: widget.source.name,
      coverPath: widget.card.coverUrl,
      payload: {'card': widget.card.toJson()},
    );
    setState(() => _favorite = value);
  }

  Future<void> _play() async {
    if (_starting) {
      return;
    }
    if (!widget.proxy.isRunning) {
      _showMessage('本地流媒体代理未启动');
      return;
    }
    setState(() => _starting = true);
    try {
      final stream = await widget.source.resolveStream(_entry);
      final registered = await widget.proxy.register(
        upstreamUri: stream.uri,
        headers: stream.headers,
        rewriteHls: stream.isHls,
        adSegmentPatterns: stream.isHls
            ? const [r'(^|/)(?:ad|ads|advert)(?:/|[-_.])']
            : const [],
      );
      final now = DateTime.now();
      final digest = sha1
          .convert(utf8.encode('${widget.source.sourceKey}:${_entry.path}'))
          .bytes;
      var hash = 0;
      for (final byte in digest.take(4)) {
        hash = ((hash << 8) | byte) & 0x3fffffff;
      }
      final videoId = -(hash + 1);
      final extension = stream.isHls ? '.m3u8' : '.mp4';
      final episode = LocalEpisode(
        id: videoId * 100 - 1,
        videoId: videoId,
        filePath: registered.proxyUri.toString(),
        fileName: stream.fileName,
        fileSize: stream.size,
        fileMtime:
            _entry.modifiedAt?.millisecondsSinceEpoch ??
            now.millisecondsSinceEpoch,
        extension: extension,
        title: stream.fileName,
        seasonNumber: 1,
        episodeNumber: 1,
        durationMs: 0,
        width: 0,
        height: 0,
        videoCodec: '',
        audioCodec: '',
        container: stream.isHls ? 'HLS' : '',
        probeStatus: 'ready',
        createdAt: now,
        updatedAt: now,
      );
      final video = LibraryVideo(
        id: videoId,
        folderId: -1,
        groupKey: '${widget.source.sourceKey}::${_entry.path}',
        title: _entry.name,
        originalTitle: widget.source.name,
        kind: 'standalone',
        relativePath: _entry.path,
        coverPath: widget.card.coverUrl,
        episodeCount: 1,
        primaryEpisodeId: episode.id,
        primaryFilePath: episode.filePath,
        createdAt: now,
        updatedAt: now,
      );
      if (!mounted) {
        return;
      }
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
            progressVideoKey: _entry.path,
            progressLineName: widget.source.name,
          ),
        ),
      );
    } catch (error) {
      _showMessage('无法开始播放：$error');
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      }
    }
  }

  Future<void> _download() async {
    final manager = widget.downloads;
    if (manager == null || _addingDownload) {
      return;
    }
    setState(() => _addingDownload = true);
    try {
      final stream = await widget.source.resolveStream(_entry);
      await manager.enqueue(
        DownloadRequest(
          sourceKey: widget.source.sourceKey,
          videoId: _entry.path,
          episodeId: _entry.path,
          title: _entry.name,
          episodeTitle: stream.fileName,
          lineName: widget.source.name,
          url: stream.uri.toString(),
          fileName: stream.fileName,
          coverUrl: widget.card.coverUrl,
          headers: stream.headers,
          mediaKind: stream.isHls ? 'hls' : 'http',
        ),
      );
      _showMessage('已加入离线下载');
    } catch (error) {
      _showMessage('无法添加下载：$error');
    } finally {
      if (mounted) {
        setState(() => _addingDownload = false);
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entry = _entry;
    final size = formatRemoteSize(entry.size);
    return Scaffold(
      appBar: VeneraAppBar(
        title: Text(widget.source.name),
        actions: [
          IconButton(
            tooltip: _favorite ? '取消收藏' : '收藏',
            icon: Icon(_favorite ? Icons.bookmark : Icons.bookmark_border),
            onPressed: _toggleFavorite,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 176,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: MediaThumbnail(
                      imagePath: widget.card.coverUrl,
                      semanticLabel: entry.name,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        style: const TextStyle(fontSize: 21, height: 1.25),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        entry.path,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _InfoTag(
                  label: widget.source.config.kind == RemoteSourceKind.alist
                      ? 'Alist'
                      : 'WebDAV',
                  color: scheme.primaryContainer,
                  textColor: scheme.onPrimaryContainer,
                ),
                if (size.isNotEmpty)
                  _InfoTag(
                    label: size,
                    color: scheme.secondaryContainer,
                    textColor: scheme.onSecondaryContainer,
                  ),
                if (entry.contentType.isNotEmpty)
                  _InfoTag(
                    label: entry.contentType,
                    color: scheme.surfaceContainerHigh,
                    textColor: scheme.onSurface,
                  ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 0.6, color: scheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
            child: Row(
              children: [
                FilledButton.icon(
                  onPressed: _starting ? null : () => unawaited(_play()),
                  icon: _starting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow),
                  label: Text(_starting ? '正在解析地址' : '播放'),
                ),
                if (widget.downloads != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _addingDownload
                        ? null
                        : () => unawaited(_download()),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('下载'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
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
