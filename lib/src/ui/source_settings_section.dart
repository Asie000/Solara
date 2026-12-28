import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../discovery/alist_source.dart';
import '../discovery/bilibili_source.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/discovery_models.dart';
import '../discovery/maccms_source.dart';
import '../discovery/source_health.dart';
import '../discovery/webdav_source.dart';
import '../discovery/ytdlp_source.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/plugin_source.dart';

class SourceSettingsSection extends StatefulWidget {
  const SourceSettingsSection({
    super.key,
    required this.discovery,
    required this.plugins,
    required this.onAddMacCms,
    required this.onAddWebDav,
    required this.onAddAlist,
    required this.onEdit,
    required this.onNewPlugin,
    required this.onEditFailedPlugin,
    required this.onRemoveFailedPlugin,
    required this.onBatchImportMacCms,
    required this.onExportSources,
    required this.onImportPlugin,
    required this.onImportPluginUrl,
    required this.onRefreshPlugin,
    required this.onToggleEnabled,
    required this.onManage,
    required this.onRemove,
  });

  final DiscoveryController discovery;
  final PluginManager? plugins;
  final Future<void> Function() onAddMacCms;
  final Future<void> Function() onAddWebDav;
  final Future<void> Function() onAddAlist;
  final Future<void> Function(VideoDiscoverySource provider) onEdit;
  final Future<void> Function() onNewPlugin;
  final Future<void> Function(PluginLoadFailure failure) onEditFailedPlugin;
  final Future<void> Function(String sourceKey) onRemoveFailedPlugin;
  final Future<void> Function() onBatchImportMacCms;
  final Future<void> Function() onExportSources;
  final Future<void> Function() onImportPlugin;
  final Future<void> Function() onImportPluginUrl;
  final Future<void> Function(PluginSource source) onRefreshPlugin;
  final Future<void> Function(VideoDiscoverySource provider, bool enabled)
  onToggleEnabled;
  final Future<void> Function(VideoDiscoverySource provider) onManage;
  final Future<void> Function(VideoDiscoverySource provider) onRemove;

  @override
  State<SourceSettingsSection> createState() => _SourceSettingsSectionState();
}

class _SourceSettingsSectionState extends State<SourceSettingsSection> {
  final Map<String, SourceCheckResult> _results = {};
  final Set<String> _checking = {};
  bool _checkingAll = false;
  String _groupFilter = 'all';
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _checkOne(VideoDiscoverySource provider) async {
    if (_checking.contains(provider.sourceKey)) return;
    setState(() => _checking.add(provider.sourceKey));
    final result = await SourceHealthChecker.check(provider);
    if (!mounted) return;
    setState(() {
      _checking.remove(provider.sourceKey);
      _results[provider.sourceKey] = result;
    });
  }

  static String _groupOf(VideoDiscoverySource provider) {
    return switch (provider) {
      MacCmsSource() => 'maccms',
      WebDavSource() || AlistSource() => 'storage',
      PluginSource() => 'plugin',
      _ => 'builtin',
    };
  }

  List<({String key, String label, int count})> _groups(
    List<VideoDiscoverySource> providers,
  ) {
    int count(bool Function(VideoDiscoverySource) test) =>
        providers.where(test).length;
    final disabledCount = count(
      (p) => !widget.discovery.isSourceEnabled(p.sourceKey),
    );
    return [
      (key: 'all', label: '全部', count: providers.length),
      (key: 'builtin', label: '内置', count: count((p) => _groupOf(p) == 'builtin')),
      (key: 'maccms', label: 'MacCMS 采集', count: count((p) => _groupOf(p) == 'maccms')),
      (key: 'storage', label: '网盘 / WebDAV', count: count((p) => _groupOf(p) == 'storage')),
      (key: 'plugin', label: 'JS 插件', count: count((p) => _groupOf(p) == 'plugin')),
      if (disabledCount > 0) (key: 'disabled', label: '已禁用', count: disabledCount),
    ];
  }

  List<VideoDiscoverySource> _filteredProviders(
    List<VideoDiscoverySource> providers,
  ) {
    final byGroup = switch (_groupFilter) {
      'disabled' => [
        for (final p in providers)
          if (!widget.discovery.isSourceEnabled(p.sourceKey)) p,
      ],
      'all' => providers,
      _ => [
        for (final p in providers)
          if (_groupOf(p) == _groupFilter) p,
      ],
    };
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return byGroup;
    return [
      for (final p in byGroup)
        if (p.name.toLowerCase().contains(q) ||
            p.sourceKey.toLowerCase().contains(q) ||
            _sourceSubtitle(p).toLowerCase().contains(q))
          p,
    ];
  }

  Future<void> _checkAll() async {
    if (_checkingAll) return;
    setState(() => _checkingAll = true);
    try {
      final targets = [
        for (final provider in widget.discovery.providers)
          if (widget.discovery.isSourceEnabled(provider.sourceKey)) provider,
      ];
      await Future.wait([for (final provider in targets) _checkOne(provider)]);
    } finally {
      if (mounted) setState(() => _checkingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final providers = widget.discovery.providers;
    final failures = widget.plugins?.loadFailures ?? const <PluginLoadFailure>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              Text(
                '共 ${providers.length} 个来源，已启用 ${widget.discovery.activeProviders.length} 个',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _checkingAll ? null : () => unawaited(_checkAll()),
                icon: _checkingAll
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.network_check, size: 17),
                label: const Text('一键测活'),
              ),
            ],
          ),
        ),
        for (final failure in failures)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.error_outline, color: scheme.onErrorContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '插件加载失败：${failure.name} (${failure.sourceKey})',
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: scheme.onErrorContainer,
                        ),
                      ),
                      Text(
                        failure.error,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(widget.onEditFailedPlugin(failure)),
                  child: const Text('修复'),
                ),
                IconButton(
                  tooltip: '移除损坏插件',
                  icon: Icon(
                    Icons.delete_outline,
                    color: scheme.onErrorContainer,
                  ),
                  onPressed: () =>
                      unawaited(widget.onRemoveFailedPlugin(failure.sourceKey)),
                ),
              ],
            ),
          ),
        if (providers.length > 4)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _searchQuery = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索视频源名称 / Key / 地址',
                prefixIcon: const Icon(Icons.search, size: 19),
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      ),
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
                contentPadding: const EdgeInsets.symmetric(vertical: 9),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Row(
            children: [
              for (final group in _groups(providers))
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${group.label} (${group.count})'),
                    selected: _groupFilter == group.key,
                    onSelected: (_) => setState(() => _groupFilter = group.key),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    side: BorderSide.none,
                  ),
                ),
            ],
          ),
        ),
        Builder(
          builder: (context) {
            final visible = _filteredProviders(providers);
            if (visible.isEmpty) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(
                  '当前分类下暂无视频源',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              );
            }
            return Column(
              children: [
                for (final provider in visible)
                  _buildProviderTile(context, scheme, provider),
              ],
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => unawaited(widget.onAddMacCms()),
                icon: const Icon(Icons.add),
                label: const Text('MacCMS 源'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.onBatchImportMacCms()),
                icon: const Icon(Icons.playlist_add),
                label: const Text('批量导入源'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.onAddWebDav()),
                icon: const Icon(Icons.folder_shared_outlined),
                label: const Text('WebDAV 源'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.onAddAlist()),
                icon: const Icon(Icons.cloud_queue_outlined),
                label: const Text('Alist 源'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.onNewPlugin()),
                icon: const Icon(Icons.code),
                label: const Text('新建 JS 插件'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.onImportPlugin()),
                icon: const Icon(Icons.extension_outlined),
                label: const Text('导入插件'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.onImportPluginUrl()),
                icon: const Icon(Icons.link),
                label: const Text('插件订阅'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.onExportSources()),
                icon: const Icon(Icons.content_copy),
                label: const Text('导出配置'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildProviderTile(
    BuildContext context,
    ColorScheme scheme,
    VideoDiscoverySource provider,
  ) {
    final enabled = widget.discovery.isSourceEnabled(provider.sourceKey);
    final checking = _checking.contains(provider.sourceKey);
    final result = _results[provider.sourceKey];
    return Opacity(
      opacity: enabled ? 1.0 : 0.56,
      child: ListTile(
        leading: Icon(_sourceIcon(provider)),
        title: Row(
          children: [
            Flexible(
              child: Text(
                provider.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (result != null) ...[
              const SizedBox(width: 8),
              Tooltip(
                message: result.error ?? result.summary,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: result.ok
                        ? Colors.green.withValues(alpha: 0.16)
                        : scheme.errorContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    result.ok
                        ? '${result.latencyMs}ms · ${result.summary}'
                        : '失败 · ${result.latencyMs}ms',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: result.ok
                          ? Colors.green.shade700
                          : scheme.onErrorContainer,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _sourceSubtitle(provider),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final cap in _capabilities(provider))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      cap,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '测试连接',
              icon: checking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check, size: 20),
              onPressed: checking ? null : () => unawaited(_checkOne(provider)),
            ),
            if (_isEditable(provider))
              IconButton(
                tooltip: provider is PluginSource ? '编辑插件脚本' : '编辑视频源',
                icon: Icon(
                  provider is PluginSource ? Icons.code : Icons.edit_outlined,
                  size: 20,
                ),
                onPressed: () => unawaited(widget.onEdit(provider)),
              ),
            if (provider.sourceKey != 'local')
              IconButton(
                tooltip: 'Cookie 与 KV 参数',
                icon: const Icon(Icons.tune, size: 20),
                onPressed: () => unawaited(widget.onManage(provider)),
              ),
            if (provider is PluginSource && _canRefresh(provider))
              IconButton(
                tooltip: '更新插件',
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: () => unawaited(widget.onRefreshPlugin(provider)),
              ),
            if (_isRemovable(provider))
              IconButton(
                tooltip: '移除视频源',
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: () => unawaited(widget.onRemove(provider)),
              ),
            if (provider.sourceKey == 'local')
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text('内置', style: TextStyle(fontSize: 12)),
              )
            else
              Switch(
                value: enabled,
                onChanged: (value) =>
                    unawaited(widget.onToggleEnabled(provider, value)),
              ),
          ],
        ),
      ),
    );
  }

  static IconData _sourceIcon(VideoDiscoverySource provider) {
    return switch (provider) {
      MacCmsSource() => Icons.cloud_outlined,
      WebDavSource() => Icons.folder_shared_outlined,
      AlistSource() => Icons.cloud_queue_outlined,
      PluginSource() => Icons.extension_outlined,
      BilibiliSource() => Icons.smart_display_outlined,
      YtDlpSource() => Icons.ondemand_video_outlined,
      _ => Icons.video_library_outlined,
    };
  }

  static String _sourceSubtitle(VideoDiscoverySource provider) {
    return switch (provider) {
      MacCmsSource() => [
        'MacCMS · ${provider.config.baseUrl}',
        if (provider.config.headers.isNotEmpty)
          '${provider.config.headers.length} 个请求头',
      ].join(' · '),
      WebDavSource() => 'WebDAV · ${provider.config.endpoint}',
      AlistSource() => 'Alist · ${provider.config.endpoint}',
      PluginSource() => _pluginSubtitle(provider),
      BilibiliSource() => 'Bilibili · 内置公开源',
      YtDlpSource() => 'YouTube · yt-dlp 搜索源',
      _ => '内置本地视频源',
    };
  }

  static List<String> _capabilities(VideoDiscoverySource provider) {
    final caps = <String>[];
    if (provider.exploreConfigs.isNotEmpty) caps.add('探索');
    if (provider.categoryConfigs.isNotEmpty) {
      final hasDir = provider.categoryConfigs.any(
        (c) => c.mode == CategoryMode.directory,
      );
      caps.add(hasDir ? '目录' : '分类');
    }
    if (provider is SearchableVideoSource) caps.add('搜索');
    return caps;
  }

  static bool _isEditable(VideoDiscoverySource provider) =>
      provider is MacCmsSource ||
      provider is WebDavSource ||
      provider is AlistSource ||
      provider is PluginSource;

  static bool _isRemovable(VideoDiscoverySource provider) =>
      provider is MacCmsSource ||
      provider is WebDavSource ||
      provider is AlistSource ||
      provider is PluginSource;

  static String _pluginSubtitle(PluginSource provider) {
    final record = provider.runtime.repository.getSource(provider.sourceKey);
    final version = provider.manifest.version;
    final origin = record?.originUrl;
    return [
      'JS 插件',
      if (version.isNotEmpty) 'v$version',
      if (origin != null && origin.isNotEmpty) origin else '本地导入',
    ].join(' · ');
  }

  static bool _canRefresh(PluginSource provider) {
    final origin = provider.runtime.repository
        .getSource(provider.sourceKey)
        ?.originUrl;
    return origin != null && origin.isNotEmpty && origin.startsWith('http');
  }
}
