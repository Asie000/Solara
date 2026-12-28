import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import '../proxy/stream_proxy.dart';
import 'remote_file_models.dart';

class WebDavException implements Exception {
  const WebDavException(this.message);

  final String message;

  @override
  String toString() => 'WebDavException: $message';
}

class WebDavClient {
  WebDavClient({required WebDavSourceConfig config, HttpClient? httpClient})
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

  final WebDavSourceConfig config;
  final HttpClient _httpClient;

  Uri get baseUri => Uri.parse(config.baseUrl);

  List<String> get _basePathSegments =>
      baseUri.pathSegments.where((segment) => segment.isNotEmpty).toList();

  List<String> get _rootSegments => [
    ..._basePathSegments,
    ..._relativeSegments(config.rootPath),
  ];

  Map<String, String> get playbackHeaders => {
    ...authHeaders,
    if (baseUri.hasScheme) 'Referer': '${baseUri.origin}/',
  };

  Map<String, String> get authHeaders {
    if (config.bearerToken.trim().isNotEmpty) {
      final token = config.bearerToken.trim();
      return {
        HttpHeaders.authorizationHeader:
            token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token',
      };
    }
    if (config.username.isNotEmpty) {
      final encoded = base64Encode(
        utf8.encode('${config.username}:${config.password}'),
      );
      return {HttpHeaders.authorizationHeader: 'Basic $encoded'};
    }
    return const {};
  }

  Uri uriForPath(String remotePath) {
    final segments = [..._rootSegments, ..._relativeSegments(remotePath)];
    return _buildUri(segments);
  }

  Future<List<RemoteFileEntry>> list(String path) async {
    final normalized = normalizeRemotePath(path);
    final uri = uriForPath(normalized);
    final request = await _httpClient.openUrl('PROPFIND', uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set('depth', '1')
      ..set(HttpHeaders.contentTypeHeader, 'application/xml; charset=utf-8')
      ..set(HttpHeaders.acceptHeader, 'application/xml, text/xml, */*');
    authHeaders.forEach(request.headers.set);
    final body = utf8.encode('''
<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:">
  <d:prop>
    <d:displayname/>
    <d:getcontentlength/>
    <d:getlastmodified/>
    <d:getcontenttype/>
    <d:resourcetype/>
  </d:prop>
</d:propfind>
''');
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    final bytes = await _readLimited(response);
    if (response.statusCode != 207 &&
        response.statusCode != 200 &&
        response.statusCode != HttpStatus.notFound) {
      throw WebDavException(
        'PROPFIND ${uri.path} failed with HTTP ${response.statusCode}',
      );
    }
    if (response.statusCode == HttpStatus.notFound) {
      throw WebDavException('目录不存在：$normalized');
    }
    return _parseMultistatus(
      utf8.decode(bytes, allowMalformed: true),
      requestedPath: normalized,
    );
  }

  Future<bool> exists(Uri uri) async {
    final request = await _httpClient.openUrl('PROPFIND', uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set('depth', '0')
      ..set(HttpHeaders.contentTypeHeader, 'application/xml; charset=utf-8');
    authHeaders.forEach(request.headers.set);
    request.contentLength = 0;
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode == 207 ||
        response.statusCode == 200 ||
        response.statusCode == 204) {
      return true;
    }
    if (response.statusCode == HttpStatus.notFound ||
        response.statusCode == HttpStatus.gone) {
      return false;
    }
    throw WebDavException(
      'PROPFIND ${uri.path} failed with HTTP ${response.statusCode}',
    );
  }

  Future<bool> download(Uri uri, String destinationPath) async {
    final request = await _httpClient.getUrl(uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set(HttpHeaders.acceptEncodingHeader, 'identity');
    authHeaders.forEach(request.headers.set);
    final response = await request.close();
    if (response.statusCode == HttpStatus.notFound ||
        response.statusCode == HttpStatus.gone) {
      await response.drain<void>();
      return false;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      throw WebDavException(
        'GET ${uri.path} failed with HTTP ${response.statusCode}',
      );
    }
    final file = File(destinationPath);
    await file.parent.create(recursive: true);
    final sink = file.openWrite();
    try {
      await for (final chunk in response) {
        sink.add(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return true;
  }

  Future<void> upload(Uri uri, File file) async {
    final request = await _httpClient.openUrl('PUT', uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
    authHeaders.forEach(request.headers.set);
    request.contentLength = await file.length();
    await request.addStream(file.openRead());
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw WebDavException(
        'PUT ${uri.path} failed with HTTP ${response.statusCode}',
      );
    }
  }

  Future<void> move(
    Uri source,
    Uri destination, {
    bool overwrite = true,
  }) async {
    final request = await _httpClient.openUrl('MOVE', source);
    request
      ..followRedirects = false
      ..maxRedirects = 0;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set('destination', destination.toString())
      ..set('overwrite', overwrite ? 'T' : 'F');
    authHeaders.forEach(request.headers.set);
    request.contentLength = 0;
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw WebDavException(
        'MOVE ${source.path} failed with HTTP ${response.statusCode}',
      );
    }
  }

  Future<void> ensureCollection(Uri uri) async {
    final request = await _httpClient.openUrl('MKCOL', uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers.set('user-agent', defaultProxyUserAgent);
    authHeaders.forEach(request.headers.set);
    request.contentLength = 0;
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode == 200 ||
        response.statusCode == 201 ||
        response.statusCode == 204 ||
        response.statusCode == 301 ||
        response.statusCode == 302 ||
        response.statusCode == 405) {
      return;
    }
    throw WebDavException(
      'MKCOL ${uri.path} failed with HTTP ${response.statusCode}',
    );
  }

  Future<void> ensureRemotePath(String remotePath) async {
    final relative = _relativeSegments(remotePath);
    final segments = <String>[..._rootSegments, ...relative];
    for (var length = 1; length <= segments.length; length++) {
      await ensureCollection(_buildUri(segments.sublist(0, length)));
    }
  }

  Future<void> delete(Uri uri) async {
    final request = await _httpClient.openUrl('DELETE', uri);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers.set('user-agent', defaultProxyUserAgent);
    authHeaders.forEach(request.headers.set);
    request.contentLength = 0;
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode == HttpStatus.notFound ||
        response.statusCode == HttpStatus.gone ||
        (response.statusCode >= 200 && response.statusCode < 300)) {
      return;
    }
    throw WebDavException(
      'DELETE ${uri.path} failed with HTTP ${response.statusCode}',
    );
  }

  List<RemoteFileEntry> _parseMultistatus(
    String xml, {
    required String requestedPath,
  }) {
    late final XmlDocument document;
    try {
      document = XmlDocument.parse(xml);
    } catch (error) {
      throw WebDavException('无法解析 WebDAV 响应：$error');
    }
    final currentPath = normalizeRemotePath(requestedPath);
    final entries = <RemoteFileEntry>[];
    for (final response in document.descendants.whereType<XmlElement>()) {
      if (response.name.local != 'response') {
        continue;
      }
      final responseChildren = _childElements(response);
      final hrefElement = _firstNamed(responseChildren, 'href');
      final href = hrefElement?.innerText.trim() ?? '';
      final path = _remotePathFromHref(href);
      if (path == null || normalizeRemotePath(path) == currentPath) {
        continue;
      }
      final prop = _findDescendant(response, 'prop');
      final resourcetype = _findDescendant(response, 'resourcetype');
      final isDirectory =
          resourcetype != null &&
          _childElements(resourcetype)
              .any((element) => element.name.local == 'collection');
      final displayName = _findDescendant(
        prop,
        'displayname',
      )?.innerText.trim();
      final name = displayName == null || displayName.isEmpty
          ? remoteBaseName(path)
          : displayName;
      final size =
          int.tryParse(
            _findDescendant(prop, 'getcontentlength')?.innerText.trim() ?? '',
          ) ??
          0;
      final contentType =
          _findDescendant(prop, 'getcontenttype')?.innerText.trim() ?? '';
      final modifiedRaw =
          _findDescendant(prop, 'getlastmodified')?.innerText.trim() ?? '';
      DateTime? modifiedAt;
      if (modifiedRaw.isNotEmpty) {
        try {
          modifiedAt = HttpDate.parse(modifiedRaw);
        } catch (_) {
          modifiedAt = DateTime.tryParse(modifiedRaw);
        }
      }
      if (!isDirectory && !isRemoteVideoFile(name)) {
        continue;
      }
      entries.add(
        RemoteFileEntry(
          name: name,
          path: normalizeRemotePath(path),
          isDirectory: isDirectory,
          size: size,
          modifiedAt: modifiedAt,
          contentType: contentType,
        ),
      );
    }
    entries.sort(_compareEntries);
    return entries;
  }

  String? _remotePathFromHref(String href) {
    if (href.isEmpty) {
      return null;
    }
    final parsed = Uri.tryParse(href);
    if (parsed == null) {
      return null;
    }
    final segments = parsed.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.length < _rootSegments.length) {
      return null;
    }
    for (var index = 0; index < _rootSegments.length; index++) {
      if (segments[index] != _rootSegments[index]) {
        return null;
      }
    }
    final relative = segments.sublist(_rootSegments.length);
    return relative.isEmpty ? '/' : '/${relative.join('/')}';
  }

  Uri _buildUri(List<String> segments) {
    if (!baseUri.hasScheme || baseUri.host.isEmpty) {
      throw WebDavException('WebDAV 地址缺少协议或主机名：${config.baseUrl}');
    }
    return Uri(
      scheme: baseUri.scheme,
      userInfo: baseUri.userInfo.isEmpty ? null : baseUri.userInfo,
      host: baseUri.host,
      port: baseUri.hasPort ? baseUri.port : null,
      pathSegments: segments,
    );
  }

  static List<String> _relativeSegments(String path) {
    final normalized = normalizeRemotePath(path);
    if (normalized == '/') {
      return const [];
    }
    return normalized.substring(1).split('/');
  }

  static List<XmlElement> _childElements(XmlElement? element) {
    if (element == null) {
      return const [];
    }
    return element.children.whereType<XmlElement>().toList();
  }

  static XmlElement? _firstNamed(List<XmlElement> elements, String localName) {
    for (final element in elements) {
      if (element.name.local == localName) {
        return element;
      }
    }
    return null;
  }

  static XmlElement? _findDescendant(XmlElement? root, String localName) {
    if (root == null) {
      return null;
    }
    for (final element in root.descendants.whereType<XmlElement>()) {
      if (element.name.local == localName) {
        return element;
      }
    }
    return null;
  }

  Future<List<int>> _readLimited(HttpClientResponse response) async {
    const maxBytes = 8 * 1024 * 1024;
    final buffer = <int>[];
    await for (final chunk in response) {
      if (buffer.length + chunk.length > maxBytes) {
        throw const WebDavException('WebDAV 响应超过 8 MB 限制');
      }
      buffer.addAll(chunk);
    }
    return buffer;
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
