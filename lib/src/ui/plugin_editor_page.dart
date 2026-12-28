import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../discovery/discovery_controller.dart';
import '../discovery/discovery_models.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/plugin_source.dart';
import 'widgets/media_thumbnail.dart';
import 'widgets/venera_widgets.dart';

class PluginTemplates {
  const PluginTemplates._();

  static const options = <({String key, String label, String script})>[
    (key: 'json', label: 'JSON API 模板', script: jsonApi),
    (key: 'html', label: 'HTML 抓取模板', script: htmlScrape),
    (key: 'blank', label: '最小空白模板', script: blank),
  ];

  static const blank = r'''Solara.registerSource({
  key: "my-source",
  name: "自定义视频源",
  version: "1.0.0",
  explore: [
    { id: "latest", title: "最新", type: "feed", aspectRatio: "16:9" }
  ],
  categories: [
    { id: "catalog", title: "分类", mode: "filter", aspectRatio: "2:3", isDynamic: false }
  ],

  async getExplore(request) {
    Host.log("getExplore page=" + request.page);
    return { items: [], hasMore: false };
  },

  async getCategories(categoryId) {
    return [
      {
        key: "type",
        label: "类型",
        defaultValue: "all",
        options: [{ value: "all", label: "全部" }]
      }
    ];
  },

  async getCategory(request) {
    return { items: [], hasMore: false };
  },

  async search(request) {
    Host.log("search keyword=" + request.keyword);
    return { items: [], hasMore: false };
  },

  async getDetail(videoId) {
    return {
      title: "示例 " + videoId,
      description: "",
      playLines: []
    };
  }
});
''';

  static const jsonApi = r'''Solara.registerSource({
  key: "json-demo",
  name: "JSON API 示例源",
  version: "1.0.0",
  explore: [
    { id: "latest", title: "最新更新", type: "feed", aspectRatio: "2:3" }
  ],
  categories: [
    { id: "catalog", title: "分类筛选", mode: "filter", aspectRatio: "2:3", isDynamic: true }
  ],

  async getExplore(request) {
    const page = request.page || 1;
    const url = "https://example.com/api.php/provide/vod/?ac=detail&pg=" + page;
    Host.log("GET " + url);
    const res = await Host.http({ url, timeout: 15000 });
    if (res.status !== 200) {
      throw new Error("HTTP " + res.status);
    }
    const data = JSON.parse(res.body);
    const items = (data.list || []).map((it) => ({
      videoId: String(it.vod_id),
      title: it.vod_name || "",
      coverUrl: it.vod_pic || "",
      aspectRatio: "2:3",
      author: it.type_name || "",
      statusBadge: it.vod_remarks || "",
      updatedAtText: it.vod_time || ""
    }));
    const pageCount = Number(data.pagecount || 1);
    return { items, hasMore: page < pageCount, nextPage: page + 1 };
  },

  async getCategories(categoryId) {
    const res = await Host.http("https://example.com/api.php/provide/vod/?ac=list");
    const data = res.status === 200 ? JSON.parse(res.body) : {};
    const options = [{ value: "0", label: "全部" }].concat(
      (data.class || []).map((c) => ({ value: String(c.type_id), label: c.type_name }))
    );
    return [{ key: "type", label: "分类", defaultValue: "0", options }];
  },

  async getCategory(request) {
    const page = request.page || 1;
    const type = request.filters && request.filters.type;
    let url = "https://example.com/api.php/provide/vod/?ac=detail&pg=" + page;
    if (type && type !== "0") url += "&t=" + encodeURIComponent(type);
    const res = await Host.http(url);
    const data = JSON.parse(res.body);
    const items = (data.list || []).map((it) => ({
      videoId: String(it.vod_id),
      title: it.vod_name || "",
      coverUrl: it.vod_pic || "",
      aspectRatio: "2:3",
      author: it.type_name || "",
      statusBadge: it.vod_remarks || ""
    }));
    return { items, hasMore: page < Number(data.pagecount || 1), nextPage: page + 1 };
  },

  async search(request) {
    const kw = encodeURIComponent(request.keyword || "");
    const page = request.page || 1;
    const res = await Host.http(
      "https://example.com/api.php/provide/vod/?ac=detail&wd=" + kw + "&pg=" + page
    );
    const data = JSON.parse(res.body);
    return {
      items: (data.list || []).map((it) => ({
        videoId: String(it.vod_id),
        title: it.vod_name || "",
        coverUrl: it.vod_pic || "",
        aspectRatio: "2:3",
        statusBadge: it.vod_remarks || ""
      })),
      hasMore: page < Number(data.pagecount || 1)
    };
  },

  async getDetail(videoId) {
    const res = await Host.http(
      "https://example.com/api.php/provide/vod/?ac=detail&ids=" + encodeURIComponent(videoId)
    );
    const item = ((JSON.parse(res.body)).list || [])[0];
    if (!item) throw new Error("未找到详情");
    const froms = String(item.vod_play_from || "").split("$$$");
    const urls = String(item.vod_play_url || "").split("$$$");
    const playLines = urls.map((line, i) => ({
      name: froms[i] || ("线路 " + (i + 1)),
      episodes: line.split("#").map((seg) => {
        const idx = seg.indexOf("$");
        if (idx <= 0) return null;
        return { name: seg.slice(0, idx), url: seg.slice(idx + 1) };
      }).filter(Boolean)
    })).filter((l) => l.episodes.length > 0);
    return {
      title: item.vod_name || "",
      coverUrl: item.vod_pic || "",
      description: String(item.vod_content || "").replace(/<[^>]+>/g, ""),
      baseUrl: "https://example.com/",
      playLines
    };
  }
});
''';

  static const htmlScrape = r'''Solara.registerSource({
  key: "html-demo",
  name: "HTML 抓取示例源",
  version: "1.0.0",
  explore: [
    { id: "home", title: "首页推荐", type: "feed", aspectRatio: "16:9" }
  ],
  categories: [
    { id: "list", title: "片库", mode: "filter", aspectRatio: "16:9", isDynamic: false }
  ],

  async getExplore(request) {
    const res = await Host.http("https://example.com/list?page=" + (request.page || 1));
    const doc = Host.html(res.body);
    try {
      const items = doc.querySelectorAll(".video-card").map((el) => {
        const link = el.querySelector("a");
        const img = el.querySelector("img");
        return {
          videoId: (link && link.attr("href")) || "",
          title: (el.querySelector(".title")?.text || "").trim(),
          coverUrl: (img && (img.attr("data-src") || img.attr("src"))) || "",
          aspectRatio: "16:9",
          statusBadge: (el.querySelector(".badge")?.text || "").trim()
        };
      }).filter((it) => it.videoId && it.title);
      return { items, hasMore: items.length > 0, nextPage: (request.page || 1) + 1 };
    } finally {
      doc.dispose();
    }
  },

  async search(request) {
    const url = "https://example.com/search?q=" + encodeURIComponent(request.keyword || "");
    const res = await Host.http(url);
    const doc = Host.html(res.body);
    try {
      return {
        items: doc.querySelectorAll(".search-item").map((el) => ({
          videoId: el.attr("data-id") || "",
          title: (el.querySelector(".title")?.text || "").trim(),
          coverUrl: el.querySelector("img")?.attr("src") || ""
        })),
        hasMore: false
      };
    } finally {
      doc.dispose();
    }
  },

  async getDetail(videoId) {
    const url = videoId.startsWith("http") ? videoId : "https://example.com" + videoId;
    const res = await Host.http(url);
    const doc = Host.html(res.body);
    try {
      const title = (doc.querySelector("h1")?.text || "").trim();
      const desc = (doc.querySelector(".summary")?.text || "").trim();
      const episodes = doc.querySelectorAll(".episode a").map((a) => ({
        name: (a.text || "").trim(),
        url: a.attr("href") || ""
      })).filter((e) => e.url);
      return {
        title,
        description: desc,
        baseUrl: url,
        headers: { Referer: url },
        playLines: episodes.length > 0 ? [{ name: "默认线路", episodes }] : []
      };
    } finally {
      doc.dispose();
    }
  }
});
''';
}

class PluginEditorPage extends StatefulWidget {
  const PluginEditorPage({
    super.key,
    required this.plugins,
    required this.discovery,
    this.existingSourceKey,
    this.initialName,
    this.initialScript,
    this.initialOriginUrl,
  });

  final PluginManager plugins;
  final DiscoveryController discovery;
  final String? existingSourceKey;
  final String? initialName;
  final String? initialScript;
  final String? initialOriginUrl;

  @override
  State<PluginEditorPage> createState() => _PluginEditorPageState();
}

class _PluginEditorPageState extends State<PluginEditorPage> {
  late final TextEditingController _scriptController;
  late final TextEditingController _originController;
  final _keywordController = TextEditingController(text: '测试');
  final _videoIdController = TextEditingController();

  bool _dirty = false;
  bool _saving = false;
  bool _testing = false;
  String? _statusMessage;
  bool _statusOk = true;
  int? _lastLatencyMs;
  List<VideoCard> _previewCards = const [];
  String _rawOutput = '';
  List<String> _logs = const [];

  bool get _isEditing =>
      widget.existingSourceKey != null && widget.existingSourceKey!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _scriptController = TextEditingController(
      text: widget.initialScript ?? PluginTemplates.jsonApi,
    )..addListener(() {
      if (!_dirty && mounted) {
        setState(() => _dirty = true);
      } else if (mounted) {
        setState(() {});
      }
    });
    _originController = TextEditingController(
      text: widget.initialOriginUrl ?? '',
    );
  }

  @override
  void dispose() {
    _scriptController.dispose();
    _originController.dispose();
    _keywordController.dispose();
    _videoIdController.dispose();
    super.dispose();
  }

  int get _byteCount => utf8.encode(_scriptController.text).length;

  Future<void> _applyTemplate(String script) async {
    final replace = !_dirty ||
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('替换脚本内容'),
            content: const Text('当前编辑器中有未保存的修改，确定使用模板覆盖吗？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('覆盖'),
              ),
            ],
          ),
        ) ==
            true;
    if (replace) {
      _scriptController.text = script;
      setState(() => _dirty = true);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _statusMessage = null;
    });
    try {
      final origin = _originController.text.trim();
      final source = await widget.plugins.installScript(
        _scriptController.text,
        originUrl: origin.isEmpty ? null : origin,
        expectedSourceKey: widget.existingSourceKey,
      );
      widget.discovery.addProvider(source);
      if (mounted) {
        setState(() {
          _dirty = false;
          _statusOk = true;
          _statusMessage =
              '已保存并加载「${source.name}」(${source.sourceKey})';
        });
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(_statusMessage!)));
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _statusOk = false;
          _statusMessage = '保存失败：$error';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _runTest(String action) async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _statusMessage = null;
      _previewCards = const [];
      _rawOutput = '';
      _logs = const [];
    });
    PluginSource? draft;
    final sw = Stopwatch()..start();
    try {
      draft = await widget.plugins.createDraftSource(
        _scriptController.text,
        expectedSourceKey: widget.existingSourceKey,
      );
      switch (action) {
        case 'manifest':
          sw.stop();
          _rawOutput = const JsonEncoder.withIndent('  ').convert({
            'sourceKey': draft.sourceKey,
            'name': draft.name,
            'version': draft.manifest.version,
            'explore': [
              for (final e in draft.exploreConfigs)
                {'id': e.id, 'title': e.title, 'type': e.type.name},
            ],
            'categories': [
              for (final c in draft.categoryConfigs)
                {'id': c.id, 'title': c.title, 'mode': c.mode.name},
            ],
          });
          _statusMessage = '清单解析成功：${draft.name} (${draft.sourceKey})';
        case 'explore':
          if (draft.exploreConfigs.isEmpty) {
            throw const FormatException('插件未定义 explore 列表');
          }
          final cfg = draft.exploreConfigs.first;
          final page = await draft.getExplore(
            exploreId: cfg.id,
            subTabId: cfg.subTabs.isEmpty ? null : cfg.subTabs.first.id,
            page: 1,
          );
          sw.stop();
          _previewCards = page.items;
          if (_videoIdController.text.trim().isEmpty && page.items.isNotEmpty) {
            _videoIdController.text = page.items.first.videoId;
          }
          _rawOutput = const JsonEncoder.withIndent('  ').convert({
            'count': page.items.length,
            'hasMore': page.hasMore,
            'nextPage': page.nextPage,
            'nextCursor': page.nextCursor,
            'sample': page.items.take(3).map((e) => e.toJson()).toList(),
          });
          _statusMessage = '探索测试成功：返回 ${page.items.length} 条';
        case 'categories':
          if (draft.categoryConfigs.isEmpty) {
            throw const FormatException('插件未定义 categories 列表');
          }
          final cfg = draft.categoryConfigs.first;
          final groups = await draft.getCategories(cfg.id);
          final filters = <String, String>{
            for (final g in groups) g.key: g.defaultValue,
          };
          final page = await draft.getCategory(
            categoryId: cfg.id,
            filters: filters,
            page: 1,
          );
          sw.stop();
          _previewCards = page.items;
          if (_videoIdController.text.trim().isEmpty && page.items.isNotEmpty) {
            _videoIdController.text = page.items.first.videoId;
          }
          _rawOutput = const JsonEncoder.withIndent('  ').convert({
            'groups': [
              for (final g in groups)
                {
                  'key': g.key,
                  'label': g.label,
                  'options': g.options.length,
                },
            ],
            'items': page.items.length,
            'hasMore': page.hasMore,
          });
          _statusMessage =
              '分类测试成功：${groups.length} 组筛选 · ${page.items.length} 条';
        case 'search':
          final kw = _keywordController.text.trim();
          final items = await draft.search(kw, page: 1);
          sw.stop();
          _previewCards = items;
          if (_videoIdController.text.trim().isEmpty && items.isNotEmpty) {
            _videoIdController.text = items.first.videoId;
          }
          _rawOutput = const JsonEncoder.withIndent('  ').convert({
            'keyword': kw,
            'count': items.length,
            'sample': items.take(3).map((e) => e.toJson()).toList(),
          });
          _statusMessage = '搜索测试成功：返回 ${items.length} 条';
        case 'detail':
          final id = _videoIdController.text.trim();
          if (id.isEmpty) {
            throw const FormatException('请先填入要测试的 videoId');
          }
          final detail = await draft.getDetail(id);
          sw.stop();
          if (detail == null) {
            throw const FormatException('getDetail 返回空');
          }
          _rawOutput = const JsonEncoder.withIndent('  ').convert(detail.toJson());
          final epCount = detail.playLines.fold<int>(
            0,
            (sum, line) => sum + line.episodes.length,
          );
          _statusMessage =
              '详情测试成功：${detail.title} · ${detail.playLines.length} 线路 · $epCount 集';
        case 'login':
          final loggedIn = await draft.checkLogin();
          sw.stop();
          _rawOutput = 'checkLogin() => $loggedIn';
          _statusMessage = switch (loggedIn) {
            true => '登录检测：已登录',
            false => '登录检测：未登录',
            null => '插件未实现 checkLogin 或返回空',
          };
      }
      _logs = draft.runtime.logs;
      _lastLatencyMs = sw.elapsedMilliseconds;
      _statusOk = true;
    } catch (error) {
      sw.stop();
      _logs = draft?.runtime.logs ?? const [];
      _lastLatencyMs = sw.elapsedMilliseconds;
      _statusOk = false;
      _statusMessage = '测试失败：$error';
      _rawOutput = error.toString();
    } finally {
      await draft?.runtime.dispose();
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final kb = (_byteCount / 1024).toStringAsFixed(1);
    final tooLarge = _byteCount > 2 * 1024 * 1024;
    return Scaffold(
      appBar: VeneraAppBar(
        title: Text(
          _isEditing
              ? '编辑插件 · ${widget.initialName ?? widget.existingSourceKey}'
              : '新建 JS 视频插件',
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: '插入模板',
            icon: const Icon(Icons.description_outlined),
            onSelected: (script) => unawaited(_applyTemplate(script)),
            itemBuilder: (context) => [
              for (final t in PluginTemplates.options)
                PopupMenuItem(value: t.script, child: Text(t.label)),
            ],
          ),
          IconButton(
            tooltip: '复制脚本',
            icon: const Icon(Icons.copy_outlined),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _scriptController.text));
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(const SnackBar(content: Text('已复制脚本到剪贴板')));
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              onPressed: _saving || tooLarge ? null : () => unawaited(_save()),
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined, size: 18),
              label: Text(_isEditing ? '保存更新' : '安装插件'),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 960;
          final editorPane = _buildEditorPane(scheme, kb, tooLarge);
          final debugPane = _buildDebugPane(scheme);
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: editorPane),
                VerticalDivider(width: 1, color: scheme.outlineVariant),
                Expanded(flex: 2, child: debugPane),
              ],
            );
          }
          return Column(
            children: [
              Expanded(flex: 3, child: editorPane),
              Divider(height: 1, color: scheme.outlineVariant),
              Expanded(flex: 2, child: debugPane),
            ],
          );
        },
      ),
    );
  }

  Widget _buildEditorPane(ColorScheme scheme, String kb, bool tooLarge) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _originController,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: '订阅地址（可选，用于后续一键更新）',
                    hintText: 'https://example.com/plugin.js',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '$kb KB / 2048 KB',
                style: TextStyle(
                  fontSize: 12,
                  color: tooLarge ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: scheme.outlineVariant, width: 0.6),
            ),
            child: TextField(
              controller: _scriptController,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontFamilyFallback: ['Cascadia Mono', 'Menlo', 'monospace'],
                fontSize: 13,
                height: 1.45,
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                contentPadding: EdgeInsets.all(12),
                hintText: '在此编写 Solara.registerSource({...}) 插件脚本...',
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDebugPane(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    '实时调试台',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                  const Spacer(),
                  if (_lastLatencyMs != null)
                    Text(
                      '${_lastLatencyMs}ms',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _TestButton(
                    label: '解析清单',
                    loading: _testing,
                    onTap: () => unawaited(_runTest('manifest')),
                  ),
                  _TestButton(
                    label: '探索',
                    loading: _testing,
                    onTap: () => unawaited(_runTest('explore')),
                  ),
                  _TestButton(
                    label: '分类',
                    loading: _testing,
                    onTap: () => unawaited(_runTest('categories')),
                  ),
                  _TestButton(
                    label: '搜索',
                    loading: _testing,
                    onTap: () => unawaited(_runTest('search')),
                  ),
                  _TestButton(
                    label: '详情',
                    loading: _testing,
                    onTap: () => unawaited(_runTest('detail')),
                  ),
                  _TestButton(
                    label: '登录态',
                    loading: _testing,
                    onTap: () => unawaited(_runTest('login')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _keywordController,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: '搜索关键词',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _videoIdController,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: '详情 videoId',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_statusMessage != null)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _statusOk
                  ? scheme.primaryContainer.withValues(alpha: 0.6)
                  : scheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _statusMessage!,
              style: TextStyle(
                fontSize: 12.5,
                color: _statusOk
                    ? scheme.onPrimaryContainer
                    : scheme.onErrorContainer,
              ),
            ),
          ),
        if (_testing)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: LinearProgressIndicator(),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
            children: [
              if (_previewCards.isNotEmpty) ...[
                Text(
                  '卡片预览 (${_previewCards.length})',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                for (final card in _previewCards.take(8))
                  ListTile(
                    key: ValueKey('preview:${card.videoId}:${card.coverUrl}'),
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: SizedBox(
                      width: 48,
                      height: 36,
                      child: MediaThumbnail(imagePath: card.coverUrl),
                    ),
                    title: Text(
                      card.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      'id: ${card.videoId}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: TextButton(
                      onPressed: () {
                        _videoIdController.text = card.videoId;
                      },
                      child: const Text('测详情'),
                    ),
                  ),
                const Divider(height: 16),
              ],
              if (_rawOutput.isNotEmpty) ...[
                Text(
                  '输出摘要',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.outlineVariant, width: 0.6),
                  ),
                  child: SelectableText(
                    _rawOutput,
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontFamilyFallback: ['monospace'],
                      fontSize: 11.5,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_logs.isNotEmpty) ...[
                Text(
                  'Host.log (${_logs.length})',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.outlineVariant, width: 0.6),
                  ),
                  child: SelectableText(
                    _logs.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontFamilyFallback: ['monospace'],
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _TestButton extends StatelessWidget {
  const _TestButton({
    required this.label,
    required this.loading,
    required this.onTap,
  });

  final String label;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: loading ? null : onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
