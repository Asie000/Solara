import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import 'format.dart';
import 'widgets/venera_widgets.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, required this.manager});

  final DownloadManager manager;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  DownloadManager get manager => widget.manager;

  @override
  void initState() {
    super.initState();
    manager.addListener(_onChanged);
  }

  @override
  void dispose() {
    manager.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _remove(DownloadTaskRecord task, {required bool files}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(files ? '删除任务和文件？' : '删除任务？'),
        content: Text(
          files
              ? '将从磁盘删除「${task.title} · ${task.episodeTitle}」的下载文件。'
              : '仅从下载列表移除「${task.title}」，已下载文件会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await manager.remove(task.id, deleteFiles: files);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = manager.tasks;
    return Scaffold(
      appBar: VeneraAppBar(
        title: const Text('离线下载'),
        actions: [
          IconButton(
            tooltip: '刷新任务',
            icon: const Icon(Icons.refresh),
            onPressed: () => unawaited(manager.refresh()),
          ),
        ],
      ),
      body: tasks.isEmpty
          ? const VeneraMessage(
              icon: Icons.download_for_offline_outlined,
              message: '还没有离线下载任务',
            )
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemCount: tasks.length,
              separatorBuilder: (context, index) => Divider(
                height: 1,
                thickness: 0.6,
                indent: 72,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              itemBuilder: (context, index) {
                final task = tasks[index];
                return _DownloadTile(
                  task: task,
                  onPause: task.canPause ? () => manager.pause(task.id) : null,
                  onResume: task.canResume
                      ? () => unawaited(manager.resume(task.id))
                      : null,
                  onRemove: () => unawaited(_remove(task, files: false)),
                  onDeleteFiles: () => unawaited(_remove(task, files: true)),
                );
              },
            ),
    );
  }
}

class _DownloadTile extends StatelessWidget {
  const _DownloadTile({
    required this.task,
    required this.onPause,
    required this.onResume,
    required this.onRemove,
    required this.onDeleteFiles,
  });

  final DownloadTaskRecord task;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback onRemove;
  final VoidCallback onDeleteFiles;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = task.episodeTitle.isEmpty ? task.lineName : task.episodeTitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              switch (task.status) {
                DownloadStatus.done => Icons.download_done,
                DownloadStatus.failed => Icons.error_outline,
                DownloadStatus.running => Icons.downloading,
                DownloadStatus.paused => Icons.pause_circle_outline,
                DownloadStatus.pending => Icons.schedule,
              },
              color: task.status == DownloadStatus.failed
                  ? scheme.error
                  : scheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (label.isNotEmpty) label,
                    if (task.lineName.isNotEmpty) task.lineName,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value:
                      task.status == DownloadStatus.running ||
                          task.status == DownloadStatus.paused ||
                          task.status == DownloadStatus.done
                      ? task.progress
                      : null,
                  minHeight: 3,
                ),
                const SizedBox(height: 6),
                Text(
                  _statusLine(task),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: task.status == DownloadStatus.failed
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          if (onPause != null)
            IconButton(
              tooltip: '暂停',
              icon: const Icon(Icons.pause),
              onPressed: onPause,
            ),
          if (onResume != null)
            IconButton(
              tooltip: '继续',
              icon: const Icon(Icons.play_arrow),
              onPressed: onResume,
            ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (value) {
              if (value == 'remove') {
                onRemove();
              } else if (value == 'delete') {
                onDeleteFiles();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'remove', child: Text('移除任务')),
              PopupMenuItem(value: 'delete', child: Text('删除任务和文件')),
            ],
          ),
        ],
      ),
    );
  }

  static String _statusLine(DownloadTaskRecord task) {
    if (task.error != null && task.error!.isNotEmpty) {
      return task.error!;
    }
    final progress = task.totalSegments > 0
        ? '${task.completedSegments}/${task.totalSegments} 个分片'
        : task.totalBytes > 0
        ? '${formatFileSize(task.downloadedBytes)} / '
              '${formatFileSize(task.totalBytes)}'
        : formatFileSize(task.downloadedBytes);
    return switch (task.status) {
      DownloadStatus.pending => '等待中 · $progress',
      DownloadStatus.running => '下载中 · $progress',
      DownloadStatus.paused => '已暂停 · $progress',
      DownloadStatus.done => '已完成 · ${formatFileSize(task.totalBytes)}',
      DownloadStatus.failed => '下载失败 · $progress',
    };
  }
}
