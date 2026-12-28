import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../data/models.dart';
import '../discovery/alist_source.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/discovery_models.dart';
import '../discovery/maccms_source.dart';
import '../discovery/remote_file_models.dart';
import '../discovery/webdav_source.dart';
import '../downloads/download_manager.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/plugin_repository.dart';
import '../plugins/plugin_source.dart';
import '../plugins/ytdlp_bridge.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import '../sync/webdav_sync.dart';
import '../theme/solara_theme.dart';
import 'folder_actions.dart';
import 'folders_page.dart';
import 'format.dart';
import 'downloads_page.dart';
import 'plugin_editor_page.dart';
import 'source_dialogs.dart';
import 'source_session_page.dart';
import 'source_settings_section.dart';
import 'widgets/venera_widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.controller,
    required this.discovery,
    required this.proxy,
    this.plugins,
    this.downloads,
    this.sync,
    this.ytDlp,
  });

  final LibraryController controller;
  final DiscoveryController discovery;
  final StreamProxyService proxy;
  final PluginManager? plugins;
  final DownloadManager? downloads;
  final WebDavSyncService? sync;
  final YtDlpBridge? ytDlp;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _selected = 0;
  late Future<List<DatabaseDiagnostic>> _diagnostics;

  static const _categories = [
    ('外观', Icons.color_lens),
    ('存储', Icons.storage),
    ('视频源', Icons.public),
    ('下载', Icons.download_outlined),
    ('同步', Icons.sync),
    ('工具', Icons.build_outlined),
    ('文件夹', Icons.folder),
    ('关于', Icons.info),
  ];

  @override
  void initState() {
    super.initState();
    _diagnostics = widget.controller.diagnostics();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final twoPane = width > 720;
    if (!twoPane) {
      return Scaffold(
        appBar: const VeneraAppBar(title: Text('设置')),
        body: _buildCategoryList(context, twoPane: false),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 280,
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                child: Column(
                  children: [
                    SizedBox(
                      height: 56,
                      child: Row(
                        children: [
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: '返回',
                            icon: const Icon(Icons.arrow_back),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 24),
                          const Text('设置', style: TextStyle(fontSize: 20)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Expanded(child: _buildCategoryList(context, twoPane: true)),
                  ],
                ),
              ),
            ),
            Container(
              width: 0.6,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            Expanded(
              child: _SettingsDetail(
                title: _categories[_selected].$1,
                body: _buildDetail(context, _selected),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryList(BuildContext context, {required bool twoPane}) {
    final scheme = Theme.of(context).colorScheme;
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: _categories.length,
      itemBuilder: (context, index) {
        final selected = twoPane && _selected == index;
        final item = _categories[index];
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: twoPane ? 8 : 0,
            vertical: 4,
          ),
          child: InkWell(
            onTap: () {
              if (twoPane) {
                setState(() => _selected = index);
              } else {
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => _SettingsDetail(
                      title: item.$1,
                      body: _buildDetail(context, index),
                      appBar: true,
                    ),
                  ),
                );
              }
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: selected
                    ? scheme.primaryContainer.withValues(alpha: 0.36)
                    : null,
                border: Border(
                  left: BorderSide(
                    color: selected ? scheme.primary : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(item.$2),
                  const SizedBox(width: 16),
                  Text(item.$1, style: const TextStyle(fontSize: 16)),
                  const Spacer(),
                  if (selected) const Icon(Icons.arrow_right),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetail(BuildContext context, int index) {
    return switch (index) {
      0 => _AppearanceSettings(controller: widget.controller),
      1 => _StorageSettings(
        controller: widget.controller,
        proxy: widget.proxy,
        diagnostics: _diagnostics,
        onRefresh: () {
          setState(() {
            _diagnostics = widget.controller.diagnostics();
          });
        },
      ),
      2 => SourceSettingsSection(
        discovery: widget.discovery,
        plugins: widget.plugins,
        onAddMacCms: () => _editMacCmsSource(),
        onAddWebDav: () => _editWebDavSource(),
        onAddAlist: () => _editAlistSource(),
        onEdit: _editSource,
        onNewPlugin: _openPluginEditor,
        onEditFailedPlugin: (failure) => _openPluginEditor(
          existingSourceKey: failure.sourceKey,
          initialName: failure.name,
          initialScript: failure.script,
          initialOriginUrl: failure.originUrl,
        ),
        onRemoveFailedPlugin: (sourceKey) async {
          await widget.plugins?.remove(sourceKey);
          if (mounted) setState(() {});
        },
        onBatchImportMacCms: _batchImportMacCms,
        onExportSources: _exportSources,
        onImportPlugin: _importPluginFile,
        onImportPluginUrl: _importPluginUrl,
        onRefreshPlugin: _refreshPlugin,
        onToggleEnabled: _toggleSourceEnabled,
        onManage: _manageSource,
        onRemove: _removeSource,
      ),
      3 => ListTile(
        leading: const Icon(Icons.download_outlined),
        title: const Text('离线下载'),
        subtitle: Text(
          widget.downloads == null
              ? '下载服务不可用'
              : '${widget.downloads!.tasks.where((task) => task.canPause || task.canResume).length} 个进行中的任务',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: widget.downloads == null
            ? null
            : () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) =>
                        DownloadsPage(manager: widget.downloads!),
                  ),
                );
              },
      ),
      4 => _SyncSettings(controller: widget.controller, sync: widget.sync),
      5 => _ToolsSettings(
        controller: widget.controller,
        downloads: widget.downloads,
        ytDlp: widget.ytDlp,
      ),
      6 => ListTile(
        leading: const Icon(Icons.folder_outlined),
        title: const Text('管理文件夹'),
        subtitle: Text('${widget.controller.folders.length} 个已导入文件夹'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (context) => FoldersPage(controller: widget.controller),
            ),
          );
        },
      ),
      _ => const _AboutSettings(),
    };
  }

  Future<void> _editMacCmsSource({MacCmsSource? existing}) async {
    final source = await SourceDialogs.editMacCms(
      context,
      controller: widget.controller,
      discovery: widget.discovery,
      existing: existing,
    );
    if (source == null) return;
    await _persistSources();
    if (mounted) {
      setState(() {});
      _showMessage(existing == null ? '已添加「${source.name}」' : '已保存「${source.name}」');
    }
  }

  Future<void> _batchImportMacCms() async {
    final count = await SourceDialogs.batchImportMacCms(
      context,
      controller: widget.controller,
      discovery: widget.discovery,
    );
    if (count <= 0) return;
    await _persistSources();
    if (mounted) {
      setState(() {});
      _showMessage('已导入 $count 个 MacCMS 视频源');
    }
  }

  Future<void> _exportSources() async {
    await SourceDialogs.exportToClipboard(widget.discovery);
    _showMessage('已复制视频源配置 JSON 到剪贴板');
  }

  Future<void> _editWebDavSource({WebDavSource? existing}) async {
    final source = await SourceDialogs.editWebDav(
      context,
      controller: widget.controller,
      discovery: widget.discovery,
      existing: existing,
    );
    if (source == null) return;
    await _persistSources();
    if (mounted) {
      setState(() {});
      _showMessage(existing == null ? '已添加「${source.name}」' : '已保存「${source.name}」');
    }
  }

  Future<void> _editAlistSource({AlistSource? existing}) async {
    final source = await SourceDialogs.editAlist(
      context,
      controller: widget.controller,
      discovery: widget.discovery,
      existing: existing,
    );
    if (source == null) return;
    await _persistSources();
    if (mounted) {
      setState(() {});
      _showMessage(existing == null ? '已添加「${source.name}」' : '已保存「${source.name}」');
    }
  }

  Future<void> _editSource(VideoDiscoverySource provider) async {
    switch (provider) {
      case MacCmsSource():
        await _editMacCmsSource(existing: provider);
      case WebDavSource():
        await _editWebDavSource(existing: provider);
      case AlistSource():
        await _editAlistSource(existing: provider);
      case PluginSource():
        final record = provider.runtime.repository.getSource(provider.sourceKey);
        await _openPluginEditor(
          existingSourceKey: provider.sourceKey,
          initialName: provider.name,
          initialScript: record?.script,
          initialOriginUrl: record?.originUrl,
        );
    }
  }

  Future<void> _openPluginEditor({
    String? existingSourceKey,
    String? initialName,
    String? initialScript,
    String? initialOriginUrl,
  }) async {
    final manager = widget.plugins;
    if (manager == null) {
      _showMessage('插件运行时不可用');
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => PluginEditorPage(
          plugins: manager,
          discovery: widget.discovery,
          existingSourceKey: existingSourceKey,
          initialName: initialName,
          initialScript: initialScript,
          initialOriginUrl: initialOriginUrl,
        ),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _toggleSourceEnabled(
    VideoDiscoverySource provider,
    bool enabled,
  ) async {
    await widget.discovery.setSourceEnabled(provider.sourceKey, enabled);
    await widget.controller.repository.setSetting(
      'disabled_sources',
      jsonEncode(widget.discovery.disabledKeys.toList()),
    );
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _importPluginFile() async {
    final manager = widget.plugins;
    if (manager == null) {
      _showMessage('插件运行时不可用');
      return;
    }
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Solara 视频插件', extensions: ['js']),
      ],
    );
    if (file == null) {
      return;
    }
    try {
      final script = await file.readAsString();
      final source = await manager.installScript(script, originUrl: file.path);
      widget.discovery.addProvider(source);
      if (mounted) {
        setState(() {});
      }
      _showMessage('已导入插件「${source.name}」');
    } catch (error) {
      _showMessage('导入插件失败：$error');
    }
  }

  Future<void> _importPluginUrl() async {
    final manager = widget.plugins;
    if (manager == null) {
      _showMessage('插件运行时不可用');
      return;
    }
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从订阅地址导入插件'),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'JS 订阅地址',
              hintText: 'https://example.com/video-source.js',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (url == null || url.isEmpty) {
      return;
    }
    try {
      final source = await manager.installFromUrl(url);
      widget.discovery.addProvider(source);
      if (mounted) {
        setState(() {});
      }
      _showMessage('已安装订阅插件「${source.name}」');
    } catch (error) {
      _showMessage('安装插件失败：$error');
    }
  }

  Future<void> _refreshPlugin(PluginSource source) async {
    final manager = widget.plugins;
    if (manager == null) {
      return;
    }
    try {
      final updated = await manager.refresh(source);
      widget.discovery.addProvider(updated);
      if (mounted) {
        setState(() {});
      }
      final version = updated.manifest.version;
      _showMessage('插件已更新${version.isEmpty ? '' : '到 $version'}');
    } catch (error) {
      _showMessage('更新插件失败：$error');
    }
  }

  Future<void> _manageSource(VideoDiscoverySource provider) async {
    if (provider.sourceKey == 'local') {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => SourceSessionPage(
          provider: provider,
          repository: PluginRepository(widget.controller.repository.databases),
        ),
      ),
    );
  }

  Future<void> _removeSource(VideoDiscoverySource provider) async {
    if (provider is PluginSource) {
      if (await widget.discovery.removeProvider(provider.sourceKey)) {
        await widget.plugins?.remove(provider.sourceKey);
        if (mounted) {
          setState(() {});
        }
      }
      return;
    }
    if (provider is! MacCmsSource &&
        provider is! WebDavSource &&
        provider is! AlistSource) {
      return;
    }
    if (await widget.discovery.removeProvider(provider.sourceKey)) {
      switch (provider) {
        case MacCmsSource():
          provider.close();
        case WebDavSource():
          provider.close();
        case AlistSource():
          provider.close();
      }
      await _persistSources();
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _persistSources() async {
    final macCmsConfigs = [
      for (final provider in widget.discovery.providers)
        if (provider is MacCmsSource) provider.config.toJson(),
    ];
    await widget.controller.repository.setSetting(
      'maccms_sources',
      jsonEncode(macCmsConfigs),
    );
    final remoteConfigs = [
      for (final provider in widget.discovery.providers)
        if (provider is RemoteFileSource) provider.config.toJson(),
    ];
    await widget.controller.repository.setSetting(
      'remote_file_sources',
      jsonEncode(remoteConfigs),
    );
  }

  static String _normalizeUrl(String raw) =>
      raw.trim().replaceAll('：', ':').replaceAll('。', '.').replaceAll('／', '/');

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _SettingsDetail extends StatelessWidget {
  const _SettingsDetail({
    required this.title,
    required this.body,
    this.appBar = false,
  });

  final String title;
  final Widget body;
  final bool appBar;

  @override
  Widget build(BuildContext context) {
    if (appBar) {
      return Scaffold(
        appBar: VeneraAppBar(title: Text(title)),
        body: SingleChildScrollView(child: body),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 56,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(title, style: const TextStyle(fontSize: 20)),
            ),
          ),
        ),
        Expanded(child: SingleChildScrollView(child: body)),
      ],
    );
  }
}

class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings({required this.controller});

  final LibraryController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: const Text('主题模式'),
              trailing: DropdownButton<ThemeMode>(
                value: controller.themeMode,
                underline: const SizedBox.shrink(),
                onChanged: (mode) {
                  if (mode != null) {
                    unawaited(controller.setThemeMode(mode));
                  }
                },
                items: const [
                  DropdownMenuItem(value: ThemeMode.system, child: Text('跟随系统')),
                  DropdownMenuItem(value: ThemeMode.light, child: Text('浅色')),
                  DropdownMenuItem(value: ThemeMode.dark, child: Text('深色')),
                ],
              ),
            ),
            ListTile(
              title: const Text('主题颜色'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final option in SolaraTheme.colorOptions)
                      Tooltip(
                        message: option.label,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () =>
                              unawaited(controller.setThemeColor(option.key)),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: option.color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: controller.themeColorKey == option.key
                                    ? scheme.onSurface
                                    : scheme.outlineVariant,
                                width: controller.themeColorKey == option.key
                                    ? 2.4
                                    : 0.8,
                              ),
                            ),
                            child: controller.themeColorKey == option.key
                                ? const Icon(
                                    Icons.check,
                                    size: 16,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              trailing: Text(
                SolaraTheme.colorLabelFor(controller.themeColorKey),
              ),
            ),
            const Divider(),
            ListTile(
              title: const Text('卡片显示模式'),
              trailing: DropdownButton<String>(
                value: controller.cardDisplayMode,
                underline: const SizedBox.shrink(),
                onChanged: (mode) {
                  if (mode != null) {
                    unawaited(controller.setCardDisplayMode(mode));
                  }
                },
                items: const [
                  DropdownMenuItem(value: 'brief', child: Text('简洁网格')),
                  DropdownMenuItem(value: 'detailed', child: Text('详情列表')),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('卡片显示收藏状态'),
              value: controller.showFavoriteStatusOnTile,
              onChanged: (value) =>
                  unawaited(controller.setShowFavoriteStatusOnTile(value)),
            ),
            SwitchListTile(
              title: const Text('卡片显示观看进度'),
              value: controller.showHistoryStatusOnTile,
              onChanged: (value) =>
                  unawaited(controller.setShowHistoryStatusOnTile(value)),
            ),
          ],
        );
      },
    );
  }
}

class _StorageSettings extends StatelessWidget {
  const _StorageSettings({
    required this.controller,
    required this.proxy,
    required this.diagnostics,
    required this.onRefresh,
  });

  final LibraryController controller;
  final StreamProxyService proxy;
  final Future<List<DatabaseDiagnostic>> diagnostics;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final root = controller.repository.databases.rootDirectory;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.lan_outlined),
          title: const Text('本地流媒体代理'),
          subtitle: Text(
            proxy.isRunning ? 'http://127.0.0.1:${proxy.port}' : '未启动',
          ),
          trailing: Text(proxy.isRunning ? '运行中' : '不可用'),
        ),
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('数据目录'),
          subtitle: Text(root, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: IconButton(
            tooltip: '打开目录',
            icon: const Icon(Icons.open_in_new),
            onPressed: () => unawaited(revealInFileManager(root)),
          ),
        ),
        FutureBuilder<List<DatabaseDiagnostic>>(
          future: diagnostics,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(20),
                child: LinearProgressIndicator(),
              );
            }
            if (snapshot.hasError) {
              return ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text('读取存储信息失败：${snapshot.error}'),
              );
            }
            final rows = snapshot.data ?? const [];
            return Column(
              children: [
                for (final row in rows)
                  ListTile(
                    leading: const Icon(Icons.storage_outlined),
                    title: Text(row.fileName),
                    subtitle: Text(
                      '结构版本 ${row.schemaVersion} · ${row.rowCount} 行',
                    ),
                    trailing: Text(formatFileSize(row.sizeBytes)),
                  ),
              ],
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh),
              label: const Text('刷新存储信息'),
            ),
          ),
        ),
      ],
    );
  }
}

class _ToolsSettings extends StatefulWidget {
  const _ToolsSettings({
    required this.controller,
    required this.downloads,
    required this.ytDlp,
  });

  final LibraryController controller;
  final DownloadManager? downloads;
  final YtDlpBridge? ytDlp;

  @override
  State<_ToolsSettings> createState() => _ToolsSettingsState();
}

class _ToolsSettingsState extends State<_ToolsSettings> {
  bool _checkingFfmpeg = false;
  bool _checkingYtDlp = false;

  Future<void> _recheckFfmpeg() async {
    final manager = widget.downloads;
    if (manager == null || _checkingFfmpeg) return;
    setState(() => _checkingFfmpeg = true);
    final available = await manager.setFfmpegPath(manager.configuredFfmpegPath);
    if (mounted) {
      setState(() => _checkingFfmpeg = false);
      _message(available ? 'ffmpeg 可用' : '没有检测到 ffmpeg');
    }
  }

  Future<void> _editFfmpegPath() async {
    final manager = widget.downloads;
    if (manager == null) return;
    final path = await _editPath(
      title: 'FFmpeg 路径',
      initialValue: manager.configuredFfmpegPath ?? '',
      hint: '留空时自动从 PATH 和 SOLARA_FFMPEG 检测',
    );
    if (path == null) return;
    final available = await manager.setFfmpegPath(path);
    await widget.controller.repository.setSetting('ffmpeg_path', path.trim());
    if (mounted) {
      setState(() {});
      _message(available ? '已保存，ffmpeg 可用' : '路径已保存，但未检测到 ffmpeg');
    }
  }

  Future<void> _recheckYtDlp() async {
    final bridge = widget.ytDlp;
    if (bridge == null || _checkingYtDlp) return;
    setState(() => _checkingYtDlp = true);
    final available = await bridge.setExecutable(bridge.configuredExecutable);
    if (mounted) {
      setState(() => _checkingYtDlp = false);
      _message(available ? 'yt-dlp 可用' : '没有检测到 yt-dlp');
    }
  }

  Future<void> _editYtDlpPath() async {
    final bridge = widget.ytDlp;
    if (bridge == null) return;
    final path = await _editPath(
      title: 'yt-dlp 路径',
      initialValue: bridge.configuredExecutable ?? '',
      hint: '留空时自动从 PATH 和 SOLARA_YTDLP 检测',
    );
    if (path == null) return;
    final available = await bridge.setExecutable(path);
    await widget.controller.repository.setSetting('ytdlp_path', path.trim());
    if (mounted) {
      setState(() {});
      _message(available ? '已保存，yt-dlp 可用' : '路径已保存，但未检测到 yt-dlp');
    }
  }

  Future<void> _editYtDlpCookies() async {
    final bridge = widget.ytDlp;
    if (bridge == null) return;
    final fileController = TextEditingController(
      text: bridge.cookiesFile ?? '',
    );
    final browserController = TextEditingController(
      text: bridge.cookiesFromBrowser ?? '',
    );
    final saved = await showDialog<(String, String)>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('配置 yt-dlp Cookies'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: fileController,
                decoration: const InputDecoration(
                  labelText: 'Cookies 文件路径（Netscape cookies.txt，优先）',
                  hintText: r'C:\path\to\cookies.txt',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: browserController,
                decoration: const InputDecoration(
                  labelText: '或从浏览器读取（--cookies-from-browser）',
                  hintText: 'chrome / edge / firefox',
                  helperText: '两项均留空时禁用 Cookies',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              (fileController.text.trim(), browserController.text.trim()),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    fileController.dispose();
    browserController.dispose();
    if (saved == null) return;
    final (file, browser) = saved;
    bridge.setCookiesOptions(cookiesFile: file, cookiesFromBrowser: browser);
    await widget.controller.repository.setSetting('ytdlp_cookies_file', file);
    await widget.controller.repository.setSetting(
      'ytdlp_cookies_browser',
      browser,
    );
    if (mounted) {
      setState(() {});
      _message('已保存 yt-dlp Cookies 配置');
    }
  }

  Future<String?> _editPath({
    required String title,
    required String initialValue,
    required String hint,
  }) async {
    final controller = TextEditingController(text: initialValue);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(labelText: '可执行文件路径', hintText: hint),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('保存并检测'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.downloads;
    final bridge = widget.ytDlp;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.movie_filter_outlined),
          title: const Text('FFmpeg'),
          subtitle: Text(
            manager == null
                ? '下载服务不可用'
                : manager.ffmpegAvailable
                ? '${manager.ffmpegVersion ?? '版本未知'}\n${manager.ffmpegPath}'
                : '未检测到',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '重新检测 ffmpeg',
                onPressed: manager == null || _checkingFfmpeg
                    ? null
                    : () => unawaited(_recheckFfmpeg()),
                icon: _checkingFfmpeg
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
              TextButton(
                onPressed: manager == null
                    ? null
                    : () => unawaited(_editFfmpegPath()),
                child: const Text('路径'),
              ),
            ],
          ),
        ),
        Divider(
          height: 1,
          thickness: 0.6,
          indent: 72,
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        ListTile(
          leading: const Icon(Icons.smart_display_outlined),
          title: const Text('yt-dlp'),
          subtitle: Text(
            bridge == null
                ? '桥接服务不可用'
                : bridge.available
                ? '${bridge.version ?? '版本未知'}\n${bridge.executable}'
                : '未检测到',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '重新检测 yt-dlp',
                onPressed: bridge == null || _checkingYtDlp
                    ? null
                    : () => unawaited(_recheckYtDlp()),
                icon: _checkingYtDlp
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
              TextButton(
                onPressed: bridge == null
                    ? null
                    : () => unawaited(_editYtDlpPath()),
                child: const Text('路径'),
              ),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.cookie_outlined),
          title: const Text('yt-dlp Cookies'),
          subtitle: Text(
            bridge == null
                ? '桥接服务不可用'
                : (bridge.cookiesFile != null
                      ? '文件：${bridge.cookiesFile}'
                      : (bridge.cookiesFromBrowser != null
                            ? '浏览器：${bridge.cookiesFromBrowser}'
                            : '未配置（遇到 YouTube 人机验证时可设置）')),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: TextButton(
            onPressed: bridge == null
                ? null
                : () => unawaited(_editYtDlpCookies()),
            child: const Text('配置'),
          ),
        ),
      ],
    );
  }
}

class _SyncSettings extends StatefulWidget {
  const _SyncSettings({required this.controller, required this.sync});

  final LibraryController controller;
  final WebDavSyncService? sync;

  @override
  State<_SyncSettings> createState() => _SyncSettingsState();
}

class _SyncSettingsState extends State<_SyncSettings> {
  WebDavSyncConfig _config = const WebDavSyncConfig(baseUrl: '');
  bool _loading = true;
  bool _running = false;
  String _status = '';
  double? _progress;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final raw = await widget.controller.repository.getSetting(
      'webdav_sync_config',
    );
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          _config = WebDavSyncConfig.fromJson(map);
          if (Platform.isWindows && mounted) {
            final pass = (map['password'] as String? ?? '');
            final token = (map['bearerToken'] as String? ?? '');
            final hasPlaintext = (pass.isNotEmpty && !pass.startsWith('dpapi:')) ||
                (token.isNotEmpty && !token.startsWith('dpapi:'));
            if (hasPlaintext) {
              await widget.controller.repository.setSetting(
                'webdav_sync_config',
                jsonEncode(_config.toJson()),
              );
            }
          }
        }
      } catch (_) {
        // Keep the default configuration when the stored value is invalid.
      }
    }
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _configure() async {
    final urlController = TextEditingController(text: _config.baseUrl);
    final pathController = TextEditingController(text: _config.remotePath);
    final usernameController = TextEditingController(text: _config.username);
    final passwordController = TextEditingController(text: _config.password);
    final tokenController = TextEditingController(text: _config.bearerToken);
    String? error;
    final result = await showDialog<WebDavSyncConfig>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('配置 WebDAV 同步'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: urlController,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'WebDAV 地址',
                      hintText: 'https://nas.example.com/dav',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pathController,
                    decoration: const InputDecoration(
                      labelText: '远端目录',
                      hintText: '/Solara',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: usernameController,
                    decoration: const InputDecoration(labelText: '用户名'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: '密码'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: tokenController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Bearer Token（可选）',
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final url = _SettingsPageState._normalizeUrl(
                  urlController.text,
                );
                final uri = Uri.tryParse(url);
                if (uri == null ||
                    !uri.hasScheme ||
                    (uri.scheme != 'http' && uri.scheme != 'https') ||
                    uri.host.isEmpty) {
                  setDialogState(() {
                    error = '请输入有效的 http 或 https 地址';
                  });
                  return;
                }
                Navigator.pop(
                  context,
                  WebDavSyncConfig(
                    baseUrl: url,
                    remotePath: normalizeRemotePath(pathController.text),
                    username: usernameController.text.trim(),
                    password: passwordController.text,
                    bearerToken: tokenController.text.trim(),
                  ),
                );
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    urlController.dispose();
    pathController.dispose();
    usernameController.dispose();
    passwordController.dispose();
    tokenController.dispose();
    if (result == null) {
      return;
    }
    setState(() => _config = result);
    await widget.controller.repository.setSetting(
      'webdav_sync_config',
      jsonEncode(result.toJson()),
    );
  }

  Future<void> _runSync() async {
    final service = widget.sync;
    if (service == null || _running || !_config.isConfigured) {
      return;
    }
    setState(() {
      _running = true;
      _progress = null;
      _status = '准备同步';
    });
    try {
      final result = await service.sync(
        _config,
        onStatus: (status) {
          if (mounted) {
            setState(() {
              _status = status.message;
              _progress = switch (status.stage) {
                'prepare' => 0.1,
                'download' => 0.25,
                'merge' => 0.45,
                'snapshot' => 0.65,
                'upload' => 0.8,
                'done' => 1,
                _ => null,
              };
            });
          }
        },
      );
      await widget.controller.refresh();
      if (mounted) {
        setState(() {
          _progress = 1;
          _status =
              '${result.remoteExisted ? '已合并 ${result.totalChanges} 行' : '已创建远端数据'}'
              ' · 上传 ${formatFileSize(result.uploadedBytes)}';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _status = '同步失败：$error';
          _progress = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _running = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.cloud_sync_outlined),
          title: const Text('WebDAV 服务器'),
          subtitle: Text(
            _config.isConfigured ? _config.baseUrl : '尚未配置',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: TextButton(
            onPressed: _configure,
            child: Text(_config.isConfigured ? '修改' : '配置'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.folder_shared_outlined),
          title: const Text('远端目录'),
          subtitle: Text(_config.remotePath),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: _running || !_config.isConfigured
                    ? null
                    : () => unawaited(_runSync()),
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
                label: Text(_running ? '正在同步' : '立即同步'),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _running ? null : _configure,
                icon: const Icon(Icons.settings_outlined),
                label: const Text('服务器设置'),
              ),
            ],
          ),
        ),
        if (_progress != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: LinearProgressIndicator(value: _progress),
          ),
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _status,
                style: TextStyle(
                  fontSize: 12,
                  color: _status.startsWith('同步失败')
                      ? scheme.error
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _AboutSettings extends StatefulWidget {
  const _AboutSettings();

  @override
  State<_AboutSettings> createState() => _AboutSettingsState();
}

class _AboutSettingsState extends State<_AboutSettings> {
  late final Future<PackageInfo> _packageInfo;

  @override
  void initState() {
    super.initState();
    _packageInfo = PackageInfo.fromPlatform();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/app_icon.png',
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Solara', style: TextStyle(fontSize: 20)),
                  FutureBuilder<PackageInfo>(
                    future: _packageInfo,
                    builder: (context, snapshot) {
                      final info = snapshot.data;
                      final version = info == null
                          ? '版本读取中'
                          : info.buildNumber.isEmpty
                          ? '版本 ${info.version}'
                          : '版本 ${info.version} (${info.buildNumber})';
                      return Text(version);
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Text('本地优先的视频片库与播放内核'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const [
              Chip(label: Text('三库 SQLite')),
              Chip(label: Text('FTS5')),
              Chip(label: Text('media_kit')),
            ],
          ),
        ],
      ),
    );
  }
}
