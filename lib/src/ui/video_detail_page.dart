import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/favorite_repository.dart';
import '../data/models.dart';
import '../services/library_controller.dart';
import 'folder_actions.dart';
import 'format.dart';
import 'video_navigation.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class VideoDetailPage extends StatefulWidget {
  const VideoDetailPage({
    super.key,
    required this.controller,
    required this.video,
  });

  final LibraryController controller;
  final LibraryVideo video;

  @override
  State<VideoDetailPage> createState() => _VideoDetailPageState();
}

class _VideoDetailPageState extends State<VideoDetailPage> {
  List<LocalEpisode> _episodes = const [];
  bool _loading = true;
  bool _favorite = false;
  late final FavoriteRepository _favorites;

  @override
  void initState() {
    super.initState();
    _favorites = FavoriteRepository(widget.controller.repository.databases);
    _favorite = _favorites.isFavorite(
      itemType: 'local',
      itemId: widget.video.id.toString(),
      sourceKey: 'local',
    );
    _load();
  }

  void _toggleFavorite() {
    final value = _favorites.toggle(
      itemType: 'local',
      itemId: widget.video.id.toString(),
      sourceKey: 'local',
      title: widget.video.title,
      subtitle: widget.video.originalTitle,
      coverPath: widget.video.coverPath,
      payload: {'localVideoId': widget.video.id},
    );
    setState(() => _favorite = value);
  }

  Future<void> _load() async {
    final episodes = await widget.controller.episodesFor(widget.video.id);
    if (mounted) {
      setState(() {
        _episodes = episodes;
        _loading = false;
      });
    }
  }

  Future<void> _play({int? episodeId}) async {
    await openLocalPlayer(
      context,
      widget.controller,
      widget.video,
      preferredEpisodeId: episodeId,
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final video = widget.video;
    final primary = _episodes.firstOrNull;
    final lastWatch = widget.controller.latestWatchForLocalVideo(video.id);
    final canResume = lastWatch != null && lastWatch.canResume;
    final resumeEpisodeId = canResume
        ? int.tryParse(lastWatch.episodeId)
        : null;
    final width = MediaQuery.sizeOf(context).width;
    final coverWidth = width <= 500 ? 144.0 : 216.0;
    return Scaffold(
      appBar: VeneraAppBar(
        title: const SizedBox.shrink(),
        actions: [
          IconButton(
            tooltip: _favorite ? '取消收藏' : '收藏',
            icon: Icon(_favorite ? Icons.bookmark : Icons.bookmark_border),
            onPressed: _toggleFavorite,
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: coverWidth,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: VeneraCoverFrame(
                        subtleShadow: true,
                        child: MediaThumbnail(
                          imagePath: video.coverPath,
                          borderRadius: BorderRadius.zero,
                          semanticLabel: video.title,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          style: TextStyle(
                            fontSize: width <= 500 ? 20 : 24,
                            height: 1.25,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          video.originalTitle.isEmpty
                              ? (primary?.fileName ?? video.relativePath)
                              : video.originalTitle,
                          maxLines: 2,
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
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: primary == null
                        ? null
                        : () => revealInFileManager(
                            primary.filePath,
                            selectFile: true,
                          ),
                    icon: const Icon(Icons.folder_open, size: 18),
                    label: const Text('在文件夹中显示'),
                  ),
                  FilledButton.icon(
                    onPressed: primary == null
                        ? null
                        : () => unawaited(_play(episodeId: resumeEpisodeId)),
                    icon: const Icon(Icons.play_arrow, size: 19),
                    label: Text(canResume ? '继续播放' : '播放'),
                  ),
                ],
              ),
            ),
          ),
          if (lastWatch != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.history, size: 18, color: Colors.teal),
                        const SizedBox(width: 8),
                        Text(
                          lastWatch.isCompleted
                              ? '上次观看：已看完'
                              : '上次观看：${lastWatch.episodeTitle.isEmpty ? '' : '${lastWatch.episodeTitle} '}'
                                    '${formatDuration(lastWatch.positionMs)} / '
                                    '${formatDuration(lastWatch.durationMs)}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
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
              child: Text(
                '信息',
                style: TextStyle(fontSize: 20, color: scheme.onSurface),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _InfoTag(
                    label: video.kind == 'series' ? '剧集' : '单片',
                    color: scheme.primaryContainer,
                    textColor: scheme.onPrimaryContainer,
                  ),
                  if (video.width > 0)
                    _InfoTag(
                      label: resolutionLabel(video.width, video.height),
                      color: scheme.secondaryContainer,
                      textColor: scheme.onSecondaryContainer,
                    ),
                  _InfoTag(
                    label: formatDuration(video.durationMs),
                    color: scheme.tertiaryContainer,
                    textColor: scheme.onTertiaryContainer,
                  ),
                  if (video.container.isNotEmpty)
                    _InfoTag(
                      label: video.container,
                      color: scheme.surfaceContainerHigh,
                      textColor: scheme.onSurface,
                    ),
                  if (video.episodeCount > 0)
                    _InfoTag(
                      label: '${video.episodeCount} 个文件',
                      color: scheme.surfaceContainerHigh,
                      textColor: scheme.onSurface,
                    ),
                ],
              ),
            ),
          ),
          if (_loading)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              ),
            )
          else if (_episodes.isNotEmpty) ...[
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
                child: Text(
                  _episodes.length > 1 ? '选集' : '文件',
                  style: const TextStyle(fontSize: 20),
                ),
              ),
            ),
            SliverList.builder(
              itemCount: _episodes.length,
              itemBuilder: (context, index) {
                final episode = _episodes[index];
                final isLast = lastWatch?.episodeId == episode.id.toString();
                return ListTile(
                  leading: Icon(
                    isLast ? Icons.play_circle : Icons.play_circle_outline,
                    color: isLast ? scheme.primary : null,
                  ),
                  title: Text(
                    episode.title,
                    style: TextStyle(
                      fontWeight: isLast ? FontWeight.w600 : FontWeight.w400,
                      color: isLast ? scheme.primary : null,
                    ),
                  ),
                  subtitle: Text(
                    '${formatDuration(episode.durationMs)} · '
                    '${formatFileSize(episode.fileSize)}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => unawaited(_play(episodeId: episode.id)),
                );
              },
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: TextStyle(fontSize: 13, color: textColor)),
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
