import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../services/library_controller.dart';
import 'folder_actions.dart';
import 'widgets/venera_widgets.dart';

class FoldersPage extends StatefulWidget {
  const FoldersPage({super.key, required this.controller});

  final LibraryController controller;

  @override
  State<FoldersPage> createState() => _FoldersPageState();
}

class _FoldersPageState extends State<FoldersPage> {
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

  Future<void> _remove(FolderRecord folder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除文件夹？'),
        content: Text('从片库移除「${folder.name}」，不会删除磁盘上的文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.removeFolder(folder.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final folders = controller.folders;
    return Scaffold(
      appBar: VeneraAppBar(
        title: const Text('文件夹'),
        actions: [
          IconButton(
            tooltip: '扫描全部',
            icon: const Icon(Icons.refresh),
            onPressed: controller.isScanning
                ? null
                : () => unawaited(controller.scanAll()),
          ),
          IconButton(
            tooltip: '导入文件夹',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: controller.isScanning
                ? null
                : () => pickAndImportFolder(context, controller),
          ),
        ],
      ),
      body: Column(
        children: [
          if (controller.isScanning)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    controller.scanLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: controller.scanFraction > 0
                        ? controller.scanFraction
                        : null,
                  ),
                ],
              ),
            ),
          if (controller.lastScanMessage != null && !controller.isScanning)
            ListTile(
              leading: Icon(
                controller.lastScanMessage!.startsWith('扫描失败')
                    ? Icons.error_outline
                    : Icons.check_circle_outline,
              ),
              title: Text(
                controller.lastScanMessage!,
                style: const TextStyle(fontSize: 13),
              ),
              dense: true,
            ),
          Expanded(
            child: folders.isEmpty
                ? VeneraMessage(
                    icon: Icons.folder_open,
                    message: '还没有导入文件夹',
                    action: FilledButton.icon(
                      onPressed: controller.isScanning
                          ? null
                          : () => pickAndImportFolder(context, controller),
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('导入文件夹'),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: folders.length,
                    separatorBuilder: (context, index) => Divider(
                      height: 1,
                      thickness: 0.6,
                      indent: 72,
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    itemBuilder: (context, index) {
                      final folder = folders[index];
                      return ListTile(
                        leading: Icon(
                          folder.isDemo
                              ? Icons.movie_filter_outlined
                              : Icons.folder_outlined,
                        ),
                        title: Text(folder.name),
                        subtitle: Text(
                          '${folder.path}\n${folder.videoCount} 个片目'
                          '${folder.lastScannedAt == null ? ' · 尚未扫描' : ''}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        isThreeLine: true,
                        trailing: PopupMenuButton<String>(
                          tooltip: '更多',
                          onSelected: (action) {
                            switch (action) {
                              case 'scan':
                                unawaited(controller.scanFolder(folder.id));
                              case 'open':
                                unawaited(revealInFileManager(folder.path));
                              case 'remove':
                                unawaited(_remove(folder));
                            }
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'scan',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.refresh),
                                title: Text('重新扫描'),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'open',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.folder_open),
                                title: Text('打开文件夹'),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'remove',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.delete_outline),
                                title: Text('移除'),
                              ),
                            ),
                          ],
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
