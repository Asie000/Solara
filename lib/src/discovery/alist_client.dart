import 'dart:convert';
import 'dart:io';

import '../proxy/stream_proxy.dart';
import 'remote_file_models.dart';

class AlistException implements Exception {
  const AlistException(this.message);

  final String message;

  @override
  String toString() => 'AlistException: $message';
}

class AlistClient {
  AlistClient({required AlistSourceConfig config, HttpClient? httpClient})
    : config = config.copyWith(
        baseUrl: config.baseUrl.trim(),
        rootPath: normalizeRemotePath(config.rootPath),
      ),
      _httpClient =
          httpClient ??
          (HttpClient()
            ..connectionTimeout = const Duration(seconds: 15)
            ..idleTimeout = const Duration(seconds: 15)
            ..autoUncompress = true);

  final AlistSourceConfig config;
  final HttpClient _httpClient;

  Uri get baseUri => Uri.parse(config.baseUrl);

  Map<String, String> get authHeaders {
    final token = config.token.trim();
    if (token.isEmpty) {
      return const {};
    }
    return {
      HttpHeaders.authorizationHeader: token.toLowerCase().startsWith('bearer ')
          ? token
          : token,
    };
  }

  Map<String, String> get playbackHeaders => {
    ...authHeaders,
    if (baseUri.hasScheme) 'Referer': '${baseUri.origin}/',
  };

  Future<RemoteFilePage> list({
    String path = '/',
    int page = 1,
    int perPage = 100,
  }) async {
    final normalized = normalizeRemotePath(path);
    final fullPath = joinRemotePath(config.rootPath, normalized);
    final json = await _postJson('api/fs/list', {
      'path': fullPath,
      'password': config.pathPassword,
      'page': page,
      'per_page': perPage,
      'refresh': false,
    });
    final data = _asMap(json['data']);
    final rawContent = data['content'];
    final entries = <RemoteFileEntry>[];
    if (rawContent is List) {
      for (final item in rawContent) {
        if (item is! Map) {
          continue;
        }
        final map = Map<String, dynamic>.from(item);
        final name = map['name']?.toString().trim() ?? '';
        if (name.isEmpty) {
          continue;
        }
        final isDirectory = map['is_dir'] == true;
        if (!isDirectory && !isRemoteVideoFile(name)) {
          continue;
        }
        final relativePath = normalizeRemotePath(
          normalized == '/' ? '/$name' : '$normalized/$name',
        );
        final thumbnail = _asString(map['thumb']);
        entries.add(
          RemoteFileEntry(
            name: name,
            path: relativePath,
            isDirectory: isDirectory,
            size: _asInt(map['size']),
            modifiedAt: DateTime.tryParse(_asString(map['modified'])),
            contentType: _asString(map['type']),
            thumbnailUrl: thumbnail.isEmpty
                ? ''
                : _resolveApiUri(thumbnail).toString(),
          ),
        );
      }
    }
    entries.sort(_compareEntries);
    final total = _asInt(data['total']);
    final hasMore = total > 0 && page * perPage < total;
    return RemoteFilePage(
      entries: entries,
      hasMore: hasMore,
      nextPage: hasMore ? page + 1 : null,
      total: total,
    );
  }

  Future<RemoteStreamInfo> resolveStream(RemoteFileEntry entry) async {
    if (entry.isDirectory) {
      throw const AlistException('文件夹不能直接播放');
    }
    final fullPath = joinRemotePath(config.rootPath, entry.path);
    final json = await _postJson('api/fs/get', {
      'path': fullPath,
      'password': config.pathPassword,
    });
    final data = _asMap(json['data']);
    if (data['is_dir'] == true) {
      throw const AlistException('目标条目是文件夹');
    }
    var rawUrl = _asString(data['raw_url']);
    if (rawUrl.isEmpty) {
      final encodedPath = fullPath
          .split('/')
          .where((segment) => segment.isNotEmpty)
          .map(Uri.encodeComponent)
          .join('/');
      rawUrl = '/d/$encodedPath';
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) {
      throw AlistException('Alist 返回了无效的播放地址：$rawUrl');
    }
    final resolved = uri.hasScheme ? uri : _resolveApiUri(rawUrl);
    final name = _asString(data['name']).isEmpty
        ? entry.name
        : _asString(data['name']);
    final mimeType = _asString(data['type']);
    return RemoteStreamInfo(
      uri: resolved,
      headers: playbackHeaders,
      fileName: name,
      isHls:
          name.toLowerCase().endsWith('.m3u8') ||
          name.toLowerCase().endsWith('.m3u') ||
          mimeType.contains('mpegurl'),
      mimeType: mimeType,
      size: _asInt(data['size']),
    );
  }

  Future<Map<String, dynamic>> _postJson(
    String apiPath,
    Map<String, dynamic> payload,
  ) async {
    if (!baseUri.hasScheme || baseUri.host.isEmpty) {
      throw AlistException('Alist 地址缺少协议或主机名：${config.baseUrl}');
    }
    final uri = _apiUri(apiPath);
    final request = await _httpClient.postUrl(uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers
      ..set(HttpHeaders.acceptHeader, 'application/json')
      ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8')
      ..set('user-agent', defaultProxyUserAgent);
    authHeaders.forEach(request.headers.set);
    final body = utf8.encode(jsonEncode(payload));
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    final bytes = await _readLimited(response);
    final text = utf8.decode(bytes, allowMalformed: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AlistException(
        'Alist API ${uri.path} 返回 HTTP ${response.statusCode}',
      );
    }
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const AlistException('Alist 响应不是 JSON 对象');
      }
      json = Map<String, dynamic>.from(decoded);
    } catch (error) {
      if (error is AlistException) {
        rethrow;
      }
      throw AlistException('无法解析 Alist 响应：$error');
    }
    final code = _asInt(json['code']);
    if (code != 0 && code != 200) {
      final message = _asString(json['message']);
      throw AlistException(message.isEmpty ? 'Alist API 返回错误码 $code' : message);
    }
    return json;
  }

  Uri _apiUri(String apiPath) {
    final baseSegments = baseUri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    return Uri(
      scheme: baseUri.scheme,
      host: baseUri.host,
      port: baseUri.hasPort ? baseUri.port : null,
      pathSegments: [...baseSegments, ...apiPath.split('/')],
    );
  }

  Uri _resolveApiUri(String raw) {
    final parsed = Uri.parse(raw);
    if (parsed.hasScheme) {
      return parsed;
    }
    if (raw.startsWith('/')) {
      return Uri(
        scheme: baseUri.scheme,
        host: baseUri.host,
        port: baseUri.hasPort ? baseUri.port : null,
        pathSegments: parsed.pathSegments,
        query: parsed.hasQuery ? parsed.query : null,
      );
    }
    return baseUri.resolveUri(parsed);
  }

  Future<List<int>> _readLimited(HttpClientResponse response) async {
    const maxBytes = 8 * 1024 * 1024;
    final buffer = <int>[];
    await for (final chunk in response) {
      if (buffer.length + chunk.length > maxBytes) {
        throw const AlistException('Alist 响应超过 8 MB 限制');
      }
      buffer.addAll(chunk);
    }
    return buffer;
  }

  static Map<String, dynamic> _asMap(Object? value) {
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return const {};
  }

  static String _asString(Object? value) => value?.toString().trim() ?? '';

  static int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static int _compareEntries(RemoteFileEntry a, RemoteFileEntry b) {
    if (a.isDirectory != b.isDirectory) {
      return a.isDirectory ? -1 : 1;
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  void close() {
    _httpClient.close(force: true);
  }
}
