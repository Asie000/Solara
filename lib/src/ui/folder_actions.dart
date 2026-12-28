import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../services/library_controller.dart';

Future<void> pickAndImportFolder(
  BuildContext context,
  LibraryController controller,
) async {
  if (controller.isScanning) {
    return;
  }
  final path = await getDirectoryPath(confirmButtonText: '导入此文件夹');
  if (path == null) {
    return;
  }
  await controller.addFolder(path);
  if (!context.mounted) {
    return;
  }
  final message = controller.lastScanMessage;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message ?? '文件夹已加入片库')));
}

Future<void> revealInFileManager(String path, {bool selectFile = false}) async {
  if (Platform.isWindows) {
    if (selectFile) {
      await Process.run('explorer', ['/select,', path]);
    } else {
      await Process.run('explorer', [path]);
    }
    return;
  }
  if (Platform.isMacOS) {
    await Process.run('open', selectFile ? ['-R', path] : [path]);
    return;
  }
  if (Platform.isLinux) {
    final target = selectFile ? File(path).parent.path : path;
    await Process.run('xdg-open', [target]);
  }
}
