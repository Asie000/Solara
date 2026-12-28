import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../discovery/discovery_controller.dart';
import '../downloads/download_manager.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'format.dart';
import 'video_navigation.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({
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
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  LibraryController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _play(HistoryEntry entry) => openHistoryEntry(
    context: context,
    entry: entry,
    controller: controller,
    discovery: widget.discovery,
    proxy: widget.proxy,
    downloads: widget.downloads,
  );

  Future<void> _delete(HistoryEntry entry) async {
    await controller.deleteHistory(entry.record.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('已删除「${entry.video?.title ?? entry.record.title}」')),
      );
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空观看历史'),
        content: const Text('确定要清空所有观看记录吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.clearHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = controller.history;
    return Scaffold(
      appBar: VeneraAppBar(
        title: const Text('最近播放'),
        actions: [
          if (entries.isNotEmpty)
            IconButton(
              tooltip: '清空记录',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () => unawaited(_clearAll()),
            ),
        ],
      ),
      body: entries.isEmpty
          ? const VeneraMessage(icon: Icons.history, message: '还没有播放记录')
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: entries.length,
              separatorBuilder: (context, index) => Divider(
                height: 1,
                thickness: 0.6,
                indent: 16,
                endIndent: 16,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final source = widget.discovery.providerByKey(
                  entry.record.sourceKey,
                );
                return _HistoryTile(
                  key: ValueKey('history:${entry.record.id}'),
                  entry: entry,
                  sourceName: entry.record.sourceKey == 'local'
                      ? '本地片库'
                      : (source?.name ?? entry.record.sourceKey),
                  onPlay: () => unawaited(_play(entry)),
                  onDelete: () => unawaited(_delete(entry)),
                );
              },
            ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    super.key,
    required this.entry,
    required this.sourceName,
    required this.onPlay,
    required this.onDelete,
  });

  final HistoryEntry entry;
  final String sourceName;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final record = entry.record;
    final compact = MediaQuery.sizeOf(context).width <= 600;
    final width = compact ? 128.0 : 168.0;
    return InkWell(
      onTap: onPlay,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            SizedBox(
              width: width,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: VeneraCoverFrame(
                  subtleShadow: true,
                  child: MediaThumbnail(
                    imagePath: entry.video?.coverPath ?? record.coverPath,
                    borderRadius: BorderRadius.zero,
                    overlay: Align(
                      alignment: Alignment.bottomCenter,
                      child: LinearProgressIndicator(
                        value: record.progress,
                        minHeight: 3,
                      ),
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
                    entry.video?.title ?? record.title,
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
                      sourceName,
                      if (record.episodeTitle.isNotEmpty)
                        record.episodeTitle
                      else if (record.lastLineName.isNotEmpty &&
                          record.lastLineName != 'local')
                        record.lastLineName,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    record.isCompleted
                        ? '${formatRelativeTime(record.watchedAt)} · 已看完'
                        : '${formatRelativeTime(record.watchedAt)} · '
                              '${formatDuration(record.positionMs)} / '
                              '${formatDuration(record.durationMs)}',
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
              tooltip: record.isCompleted ? '重新播放' : '继续播放',
              onPressed: onPlay,
              icon: Icon(
                record.isCompleted ? Icons.replay : Icons.play_circle_outline,
              ),
            ),
            IconButton(
              tooltip: '删除记录',
              onPressed: onDelete,
              icon: Icon(
                Icons.delete_outline,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
