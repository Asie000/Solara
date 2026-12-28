import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../discovery/alist_source.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/maccms_models.dart';
import '../discovery/maccms_source.dart';
import '../discovery/remote_file_models.dart';
import '../discovery/stream_cache.dart';
import '../discovery/webdav_source.dart';
import '../services/library_controller.dart';

class SourceDialogs {
  const SourceDialogs._();

  static String _normalizeUrl(String raw) =>
      raw.trim().replaceAll('：', ':').replaceAll('。', '.').replaceAll('／', '/');

  static bool _isValidHttpUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.hasScheme &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static Future<MacCmsSource?> editMacCms(
    BuildContext context, {
    required LibraryController controller,
    required DiscoveryController discovery,
    MacCmsSource? existing,
  }) async {
    final nameController = TextEditingController(text: existing?.name ?? '');
    final urlController = TextEditingController(
      text: existing?.config.baseUrl ?? '',
    );
    final headersController = TextEditingController(
      text: existing == null ? '' : formatHeaderLines(existing.config.headers),
    );
    String? error;
    final submitted = await showDialog<(String, String, Map<String, String>)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? '添加 MacCMS 视频源' : '编辑 MacCMS 视频源'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: '名称',
                      hintText: '例如：测试采集站',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlController,
                    decoration: const InputDecoration(
                      labelText: 'MacCMS JSON 地址',
                      hintText: 'https://example.com/api.php/provide/vod/',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: headersController,
                    minLines: 2,
                    maxLines: 5,
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontFamilyFallback: ['monospace'],
                      fontSize: 12.5,
                    ),
                    decoration: const InputDecoration(
                      labelText: '自定义请求头（可选）',
                      hintText: 'Referer: https://example.com/\nUser-Agent: ...',
                      helperText: '每行一条，格式 Key: Value，请求与播放代理都会携带',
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
                final url = _normalizeUrl(urlController.text);
                if (!_isValidHttpUrl(url)) {
                  setDialogState(() => error = '请输入有效的 http 或 https 地址');
                  return;
                }
                final uri = Uri.parse(url);
                final name = nameController.text.trim().isEmpty
                    ? uri.host
                    : nameController.text.trim();
                Navigator.pop(context, (
                  name,
                  url,
                  parseHeaderLines(headersController.text),
                ));
              },
              child: Text(existing == null ? '添加' : '保存'),
            ),
          ],
        ),
      ),
    );
    nameController.dispose();
    urlController.dispose();
    headersController.dispose();
    if (submitted == null) return null;
    final (name, url, headers) = submitted;
    final config = MacCmsSourceConfig(
      sourceKey: existing?.sourceKey ?? MacCmsSourceConfig.deriveSourceKey(url),
      name: name,
      baseUrl: url,
      headers: headers,
    );
    existing?.close();
    final source = MacCmsSource.fromConfig(
      config,
      cache: StreamCacheStore(databases: controller.repository.databases),
    );
    discovery.addProvider(source);
    return source;
  }

  static Future<int> batchImportMacCms(
    BuildContext context, {
    required LibraryController controller,
    required DiscoveryController discovery,
  }) async {
    final textController = TextEditingController();
    String? error;
    final submitted = await showDialog<List<MacCmsSourceConfig>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('批量导入 MacCMS 源'),
          content: SizedBox(
            width: 540,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '支持 JSON 数组、TVBox 配置（sites 字段）或每行「名称,URL」。',
                  style: TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: textController,
                  minLines: 6,
                  maxLines: 12,
                  style: const TextStyle(
                    fontFamily: 'Consolas',
                    fontFamilyFallback: ['monospace'],
                    fontSize: 12,
                  ),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText:
                        '站点一,https://a.example.com/api.php/provide/vod/\n'
                        '或粘贴 [{"name":"站点","baseUrl":"https://..."}]',
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final list = parseMacCmsBatchConfig(textController.text);
                  if (list.isEmpty) {
                    setDialogState(() => error = '未解析到有效的 HTTP/HTTPS 视频源');
                    return;
                  }
                  Navigator.pop(context, list);
                } catch (e) {
                  setDialogState(() => error = '解析失败：$e');
                }
              },
              child: const Text('导入'),
            ),
          ],
        ),
      ),
    );
    textController.dispose();
    if (submitted == null || submitted.isEmpty) return 0;
    final cache = StreamCacheStore(databases: controller.repository.databases);
    for (final config in submitted) {
      discovery.addProvider(MacCmsSource.fromConfig(config, cache: cache));
    }
    return submitted.length;
  }

  static Future<WebDavSource?> editWebDav(
    BuildContext context, {
    required LibraryController controller,
    required DiscoveryController discovery,
    WebDavSource? existing,
  }) async {
    final nameController = TextEditingController(text: existing?.name ?? '');
    final urlController = TextEditingController(
      text: existing?.config.baseUrl ?? '',
    );
    final rootController = TextEditingController(
      text: existing?.config.rootPath ?? '/',
    );
    final usernameController = TextEditingController(
      text: existing?.config.username ?? '',
    );
    final passwordController = TextEditingController(
      text: existing?.config.password ?? '',
    );
    final tokenController = TextEditingController(
      text: existing?.config.bearerToken ?? '',
    );
    String? error;
    final submitted =
        await showDialog<(String, String, String, String, String, String)>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(existing == null ? '添加 WebDAV 视频源' : '编辑 WebDAV 视频源'),
              content: SizedBox(
                width: 500,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: nameController,
                        autofocus: true,
                        decoration: const InputDecoration(
                          labelText: '名称',
                          hintText: '例如：家庭 NAS',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: urlController,
                        decoration: const InputDecoration(
                          labelText: 'WebDAV 地址',
                          hintText: 'https://nas.example.com/dav',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: rootController,
                        decoration: const InputDecoration(
                          labelText: '起始目录',
                          hintText: '/',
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
                          helperText: '填写后优先于用户名和密码',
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
                    final url = _normalizeUrl(urlController.text);
                    if (!_isValidHttpUrl(url)) {
                      setDialogState(() => error = '请输入有效的 http 或 https 地址');
                      return;
                    }
                    final uri = Uri.parse(url);
                    final name = nameController.text.trim().isEmpty
                        ? uri.host
                        : nameController.text.trim();
                    Navigator.pop(context, (
                      name,
                      url,
                      normalizeRemotePath(rootController.text),
                      usernameController.text.trim(),
                      passwordController.text,
                      tokenController.text.trim(),
                    ));
                  },
                  child: Text(existing == null ? '添加' : '保存'),
                ),
              ],
            ),
          ),
        );
    nameController.dispose();
    urlController.dispose();
    rootController.dispose();
    usernameController.dispose();
    passwordController.dispose();
    tokenController.dispose();
    if (submitted == null) return null;
    final (name, url, root, username, password, token) = submitted;
    final digest = sha1
        .convert(utf8.encode('webdav:$url:$root:$username'))
        .toString()
        .substring(0, 10);
    final config = WebDavSourceConfig(
      sourceKey: existing?.sourceKey ?? 'webdav-$digest',
      name: name,
      baseUrl: url,
      rootPath: root,
      username: username,
      password: password,
      bearerToken: token,
    );
    existing?.close();
    final source = WebDavSource(
      config: config,
      cache: StreamCacheStore(databases: controller.repository.databases),
    );
    discovery.addProvider(source);
    return source;
  }

  static Future<AlistSource?> editAlist(
    BuildContext context, {
    required LibraryController controller,
    required DiscoveryController discovery,
    AlistSource? existing,
  }) async {
    final nameController = TextEditingController(text: existing?.name ?? '');
    final urlController = TextEditingController(
      text: existing?.config.baseUrl ?? '',
    );
    final rootController = TextEditingController(
      text: existing?.config.rootPath ?? '/',
    );
    final tokenController = TextEditingController(
      text: existing?.config.token ?? '',
    );
    final passwordController = TextEditingController(
      text: existing?.config.pathPassword ?? '',
    );
    String? error;
    final submitted =
        await showDialog<(String, String, String, String, String)>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(existing == null ? '添加 Alist 视频源' : '编辑 Alist 视频源'),
              content: SizedBox(
                width: 500,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: nameController,
                        autofocus: true,
                        decoration: const InputDecoration(
                          labelText: '名称',
                          hintText: '例如：Alist 网盘',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: urlController,
                        decoration: const InputDecoration(
                          labelText: 'Alist 地址',
                          hintText: 'http://127.0.0.1:5244',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: rootController,
                        decoration: const InputDecoration(
                          labelText: '起始目录',
                          hintText: '/',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: tokenController,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'API Token（公开目录可留空）',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: passwordController,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '目录密码（可选）',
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
                    final url = _normalizeUrl(urlController.text);
                    if (!_isValidHttpUrl(url)) {
                      setDialogState(() => error = '请输入有效的 http 或 https 地址');
                      return;
                    }
                    final uri = Uri.parse(url);
                    final name = nameController.text.trim().isEmpty
                        ? uri.host
                        : nameController.text.trim();
                    Navigator.pop(context, (
                      name,
                      url,
                      normalizeRemotePath(rootController.text),
                      tokenController.text.trim(),
                      passwordController.text,
                    ));
                  },
                  child: Text(existing == null ? '添加' : '保存'),
                ),
              ],
            ),
          ),
        );
    nameController.dispose();
    urlController.dispose();
    rootController.dispose();
    tokenController.dispose();
    passwordController.dispose();
    if (submitted == null) return null;
    final (name, url, root, token, pathPassword) = submitted;
    final digest = sha1
        .convert(utf8.encode('alist:$url:$root'))
        .toString()
        .substring(0, 10);
    final config = AlistSourceConfig(
      sourceKey: existing?.sourceKey ?? 'alist-$digest',
      name: name,
      baseUrl: url,
      rootPath: root,
      token: token,
      pathPassword: pathPassword,
    );
    existing?.close();
    final source = AlistSource(
      config: config,
      cache: StreamCacheStore(databases: controller.repository.databases),
    );
    discovery.addProvider(source);
    return source;
  }

  static Future<void> exportToClipboard(DiscoveryController discovery) async {
    final payload = {
      'maccms': [
        for (final provider in discovery.providers)
          if (provider is MacCmsSource) provider.config.toJson(),
      ],
      'remoteFiles': [
        for (final provider in discovery.providers)
          if (provider is RemoteFileSource) provider.config.toJson(),
      ],
      'disabled': discovery.disabledKeys.toList(),
    };
    await Clipboard.setData(
      ClipboardData(text: const JsonEncoder.withIndent('  ').convert(payload)),
    );
  }
}
