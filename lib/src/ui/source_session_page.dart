import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../discovery/bilibili_source.dart';
import '../discovery/discovery_models.dart';
import '../discovery/maccms_source.dart';
import '../discovery/remote_file_models.dart';
import '../plugins/plugin_repository.dart';
import '../plugins/plugin_source.dart';
import 'widgets/venera_widgets.dart';

class SourceSessionPage extends StatefulWidget {
  const SourceSessionPage({
    super.key,
    required this.provider,
    required this.repository,
  });

  final VideoDiscoverySource provider;
  final PluginRepository repository;

  @override
  State<SourceSessionPage> createState() => _SourceSessionPageState();
}

class _SourceSessionPageState extends State<SourceSessionPage> {
  late final TextEditingController _scopeController;
  late final TextEditingController _domainController;
  late final TextEditingController _cookieController;
  List<String> _kvKeys = const [];
  String? _loginStatus;
  bool _checkingLogin = false;
  bool _savingCookie = false;

  String get _sourceKey => widget.provider.sourceKey;

  @override
  void initState() {
    super.initState();
    final defaults = _defaultCookieScope(widget.provider);
    _scopeController = TextEditingController(text: defaults.$1);
    _domainController = TextEditingController(text: defaults.$2);
    _cookieController = TextEditingController();
    _reload();
  }

  @override
  void dispose() {
    _scopeController.dispose();
    _domainController.dispose();
    _cookieController.dispose();
    super.dispose();
  }

  void _reload() {
    final uri = Uri.tryParse(_scopeController.text.trim());
    _cookieController.text = uri == null
        ? ''
        : widget.repository.cookieHeaderFor(_sourceKey, uri) ?? '';
    _kvKeys = widget.repository.listKvKeys(_sourceKey);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _saveCookies() async {
    if (_savingCookie) return;
    final rawScope = _scopeController.text.trim();
    final uri = Uri.tryParse(rawScope);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      _message('请输入有效的 Cookie 作用域 URL');
      return;
    }
    setState(() => _savingCookie = true);
    try {
      widget.repository.replaceRawCookies(
        _sourceKey,
        scopeUri: uri,
        domain: _domainController.text.trim(),
        rawHeader: _cookieController.text,
      );
      _message(
        _cookieController.text.trim().isEmpty ? 'Cookie 已清空' : 'Cookie 已保存',
      );
      _reload();
    } finally {
      if (mounted) {
        setState(() => _savingCookie = false);
      }
    }
  }

  void _clearCookies() {
    widget.repository.clearCookies(_sourceKey);
    _cookieController.clear();
    setState(() => _loginStatus = 'Cookie 已清空');
  }

  Future<void> _checkLogin() async {
    if (_checkingLogin) return;
    final provider = widget.provider;
    if (provider is! BilibiliSource && provider is! PluginSource) {
      _message('当前视频源没有登录状态检测接口');
      return;
    }
    setState(() {
      _checkingLogin = true;
      _loginStatus = '正在检测登录状态';
    });
    try {
      if (provider is BilibiliSource) {
        final info = await provider.checkLogin();
        _loginStatus = info.loggedIn
            ? '已登录${info.userName.isEmpty ? '' : '：${info.userName}'}'
            : '未登录或 Cookie 已失效';
      } else if (provider is PluginSource) {
        final loggedIn = await provider.checkLogin();
        _loginStatus = loggedIn == null
            ? '该插件未实现 checkLogin'
            : loggedIn
            ? '已登录'
            : '未登录或 Cookie 已失效';
      }
    } catch (error) {
      _loginStatus = '检测失败：$error';
    } finally {
      if (mounted) {
        setState(() => _checkingLogin = false);
      }
    }
  }

  Future<void> _editKv([String? key]) async {
    final keyController = TextEditingController(text: key ?? '');
    final valueController = TextEditingController();
    if (key != null) {
      final current = widget.repository.getKv(_sourceKey, key);
      valueController.text = const JsonEncoder.withIndent('  ')
          .convert(current);
    }
    String? error;
    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(key == null ? '添加 KV 参数' : '编辑 KV 参数'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: keyController,
                  autofocus: key == null,
                  readOnly: key != null,
                  decoration: const InputDecoration(labelText: '键'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: valueController,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    labelText: '值',
                    hintText: '支持 JSON、布尔值、数字或普通文本',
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
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final targetKey = key ?? keyController.text.trim();
                if (targetKey.isEmpty) {
                  setDialogState(() => error = '键不能为空');
                  return;
                }
                try {
                  widget.repository.setKv(
                    _sourceKey,
                    targetKey,
                    _parseKvValue(valueController.text),
                  );
                  Navigator.pop(context, true);
                } catch (exception) {
                  setDialogState(() => error = exception.toString());
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    keyController.dispose();
    valueController.dispose();
    if (submitted == true && mounted) {
      _reload();
    }
  }

  static Object? _parseKvValue(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '';
    try {
      return jsonDecode(value);
    } catch (_) {
      return raw;
    }
  }

  void _deleteKv(String key) {
    widget.repository.deleteKv(_sourceKey, key);
    _reload();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final supportsLogin =
        widget.provider is BilibiliSource || widget.provider is PluginSource;
    return Scaffold(
      appBar: VeneraAppBar(title: Text(widget.provider.name)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Cookie',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                TextField(
                  controller: _scopeController,
                  decoration: const InputDecoration(
                    labelText: '作用域 URL',
                    hintText: 'https://www.bilibili.com',
                  ),
                  onChanged: (_) {
                    if (_cookieController.text.isEmpty) {
                      final uri = Uri.tryParse(_scopeController.text.trim());
                      if (uri != null) {
                        _domainController.text = uri.host;
                      }
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _domainController,
                  decoration: const InputDecoration(
                    labelText: 'Cookie 域',
                    hintText: '以点开头可匹配子域名，如 .bilibili.com',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _cookieController,
                  minLines: 3,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    labelText: 'Cookie 字符串',
                    hintText: 'SESSDATA=...; bili_jct=...; buvid3=...',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: _savingCookie
                          ? null
                          : () => unawaited(_saveCookies()),
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('保存 Cookie'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _clearCookies,
                      icon: const Icon(Icons.delete_sweep_outlined),
                      label: const Text('清空'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.verified_user_outlined),
            title: const Text('登录状态'),
            subtitle: Text(_loginStatus ?? '尚未检测'),
            trailing: FilledButton.tonal(
              onPressed: !supportsLogin || _checkingLogin
                  ? null
                  : () => unawaited(_checkLogin()),
              child: _checkingLogin
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('检测登录'),
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.6,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
            child: Row(
              children: [
                const Text('KV 参数', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                Text(
                  '${_kvKeys.length}',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: () => unawaited(_editKv()),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加'),
                ),
              ],
            ),
          ),
          if (_kvKeys.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Text('还没有自定义参数', style: TextStyle(color: Colors.grey)),
            )
          else
            for (final key in _kvKeys)
              ListTile(
                leading: const Icon(Icons.data_object),
                title: Text(key),
                subtitle: Text(
                  const JsonEncoder.withIndent('  ')
                      .convert(widget.repository.getKv(_sourceKey, key)),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '编辑',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => unawaited(_editKv(key)),
                    ),
                    IconButton(
                      tooltip: '删除参数',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _deleteKv(key),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  static (String, String) _defaultCookieScope(VideoDiscoverySource provider) {
    if (provider is BilibiliSource) {
      return ('https://www.bilibili.com', '.bilibili.com');
    }
    String? rawUrl;
    if (provider is MacCmsSource) {
      rawUrl = provider.config.baseUrl;
    } else if (provider is RemoteFileSource) {
      rawUrl = provider.config.baseUrl;
    } else if (provider is PluginSource) {
      rawUrl = provider.runtime.repository
          .getSource(provider.sourceKey)
          ?.originUrl;
    }
    final uri = rawUrl == null ? null : Uri.tryParse(rawUrl);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      return (uri.toString(), uri.host);
    }
    return ('https://example.com', '');
  }
}
