import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../discovery/stream_cache.dart';
import 'plugin_models.dart';
import 'plugin_runtime.dart';
import 'plugin_repository.dart';
import 'plugin_source.dart';
import 'ytdlp_bridge.dart';

class PluginLoadFailure {
  const PluginLoadFailure({
    required this.sourceKey,
    required this.name,
    required this.error,
    required this.script,
    this.originUrl,
  });

  final String sourceKey;
  final String name;
  final String error;
  final String script;
  final String? originUrl;
}

class PluginManager {
  PluginManager({
    required this.repository,
    this.ytDlpBridge,
    this.streamCache,
    this.allowPrivateNetwork = false,
    HttpClient? httpClient,
  }) : _httpClient =
           httpClient ??
           (HttpClient()
             ..connectionTimeout = const Duration(seconds: 15)
             ..idleTimeout = const Duration(seconds: 15)
             ..autoUncompress = true);

  final PluginRepository repository;
  final YtDlpBridge? ytDlpBridge;
  final StreamCacheStore? streamCache;
  final bool allowPrivateNetwork;
  final HttpClient _httpClient;
  final Map<String, PluginSource> _sources = {};
  final List<PluginLoadFailure> _loadFailures = [];

  List<PluginSource> get sources => _sources.values.toList(growable: false);
  List<PluginLoadFailure> get loadFailures =>
      List.unmodifiable(_loadFailures);

  Future<List<PluginSource>> loadAll() async {
    _loadFailures.clear();
    final loaded = <PluginSource>[];
    for (final record in repository.listSources()) {
      try {
        final source = await _installRecord(record);
        loaded.add(source);
      } catch (error) {
        final message = error.toString();
        debugPrint('Unable to load plugin ${record.sourceKey}: $message');
        _loadFailures.add(
          PluginLoadFailure(
            sourceKey: record.sourceKey,
            name: record.name,
            error: message,
            script: record.script,
            originUrl: record.originUrl,
          ),
        );
      }
    }
    return loaded;
  }

  Future<PluginSource> createDraftSource(
    String script, {
    String? expectedSourceKey,
  }) async {
    if (utf8.encode(script).length > 2 * 1024 * 1024) {
      throw const PluginException('Plugin script exceeds 2 MB.');
    }
    final runtime = PluginRuntime(
      repository: repository,
      hintSourceKey: expectedSourceKey ?? '__draft__',
      ytDlpBridge: ytDlpBridge,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    try {
      await runtime.initialize(script, expectedSourceKey: expectedSourceKey);
      return PluginSource(runtime);
    } catch (_) {
      await runtime.dispose();
      rethrow;
    }
  }

  Future<PluginSource> installScript(
    String script, {
    String? originUrl,
    String? expectedSourceKey,
  }) async {
    if (utf8.encode(script).length > 2 * 1024 * 1024) {
      throw const PluginException('Plugin script exceeds 2 MB.');
    }
    final runtime = PluginRuntime(
      repository: repository,
      hintSourceKey: expectedSourceKey ?? '__draft__',
      ytDlpBridge: ytDlpBridge,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    try {
      await runtime.initialize(script, expectedSourceKey: expectedSourceKey);
      final manifest = runtime.manifest;
      if (expectedSourceKey != null &&
          manifest.sourceKey != expectedSourceKey) {
        throw PluginException(
          'Updated plugin changed its source key from "$expectedSourceKey" '
          'to "${manifest.sourceKey}".',
        );
      }
      final record = repository.upsertSource(
        sourceKey: manifest.sourceKey,
        name: manifest.name,
        version: manifest.version,
        script: script,
        originUrl: originUrl,
      );
      _loadFailures.removeWhere((item) => item.sourceKey == manifest.sourceKey);
      return await _activate(record, runtime);
    } catch (_) {
      await runtime.dispose();
      rethrow;
    }
  }

  Future<PluginSource> installFromUrl(String rawUrl) async {
    final uri = _validUri(rawUrl);
    final script = await _downloadScript(uri);
    return installScript(script, originUrl: uri.toString());
  }

  Future<PluginSource> refresh(PluginSource source) async {
    final record = repository.getSource(source.sourceKey);
    final rawOrigin = record?.originUrl?.trim() ?? '';
    if (rawOrigin.isEmpty) {
      throw const PluginException('这个插件没有可更新的订阅地址。');
    }
    final uri = _validUri(rawOrigin);
    final script = await _downloadScript(uri);
    return installScript(
      script,
      originUrl: uri.toString(),
      expectedSourceKey: source.sourceKey,
    );
  }

  Future<void> remove(String sourceKey) async {
    final source = _sources.remove(sourceKey);
    _loadFailures.removeWhere((item) => item.sourceKey == sourceKey);
    repository.removeSource(sourceKey);
    await source?.runtime.dispose();
  }

  Future<PluginSource> _installRecord(PluginSourceRecord record) async {
    final runtime = PluginRuntime(
      repository: repository,
      hintSourceKey: record.sourceKey,
      ytDlpBridge: ytDlpBridge,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    try {
      await runtime.initialize(
        record.script,
        expectedSourceKey: record.sourceKey,
      );
      return await _activate(record, runtime);
    } catch (_) {
      await runtime.dispose();
      rethrow;
    }
  }

  Future<PluginSource> _activate(
    PluginSourceRecord record,
    PluginRuntime runtime,
  ) async {
    final previous = _sources.remove(record.sourceKey);
    if (previous != null) {
      await previous.runtime.dispose();
    }
    final source = PluginSource(runtime, cache: streamCache);
    _sources[record.sourceKey] = source;
    return source;
  }

  Future<String> _downloadScript(Uri uri) async {
    final request = await _httpClient.getUrl(uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers
      ..set(
        HttpHeaders.acceptHeader,
        'application/javascript, text/javascript, */*',
      )
      ..set('user-agent', 'Solara Plugin Installer');
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      throw PluginException('下载插件失败：HTTP ${response.statusCode}');
    }
    const maxBytes = 2 * 1024 * 1024;
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > maxBytes) {
        throw const PluginException('插件脚本超过 2 MB 限制。');
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  static Uri _validUri(String rawUrl) {
    final value = rawUrl
        .trim()
        .replaceAll('：', ':')
        .replaceAll('。', '.')
        .replaceAll('／', '/');
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const PluginException('请输入有效的 http 或 https 订阅地址。');
    }
    return uri;
  }

  Future<void> dispose() async {
    final sources = _sources.values.toList();
    _sources.clear();
    _httpClient.close(force: true);
    for (final source in sources) {
      await source.runtime.dispose();
    }
  }
}
