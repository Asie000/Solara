import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../security/network_guard.dart';
import 'hls_rewriter.dart';

const defaultProxyUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/131.0.0.0 Safari/537.36';

class StreamProxyToken {
  const StreamProxyToken({
    required this.id,
    required this.upstreamUri,
    required this.headers,
    required this.rewriteHls,
    required this.adSegmentPatterns,
    required this.expiresAt,
    this.inlineBody,
  });

  final String id;
  final Uri upstreamUri;
  final Map<String, String> headers;
  final bool rewriteHls;
  final List<String> adSegmentPatterns;
  final DateTime expiresAt;
  final String? inlineBody;
}

class RegisteredStream {
  const RegisteredStream({required this.token, required this.proxyUri});

  final StreamProxyToken token;
  final Uri proxyUri;
}

class StreamTokenRegistry {
  StreamTokenRegistry({this.maxTokens = 2048, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final int maxTokens;
  final DateTime Function() _clock;
  final LinkedHashMap<String, StreamProxyToken> _tokens =
      LinkedHashMap<String, StreamProxyToken>();
  final Random _random = Random.secure();

  StreamProxyToken register({
    required Uri upstreamUri,
    Map<String, String> headers = const {},
    bool rewriteHls = false,
    List<String> adSegmentPatterns = const [],
    Duration ttl = const Duration(hours: 2),
    String? inlineBody,
  }) {
    if (inlineBody == null &&
        ((upstreamUri.scheme != 'http' && upstreamUri.scheme != 'https') ||
            upstreamUri.host.isEmpty)) {
      throw ArgumentError.value(
        upstreamUri,
        'upstreamUri',
        'Must be a valid http/https URI.',
      );
    }
    _removeExpired();
    while (_tokens.length >= maxTokens && _tokens.isNotEmpty) {
      _tokens.remove(_tokens.keys.first);
    }
    final id = _generateId();
    final token = StreamProxyToken(
      id: id,
      upstreamUri: upstreamUri,
      headers: Map.unmodifiable(headers),
      rewriteHls: rewriteHls,
      adSegmentPatterns: List.unmodifiable(adSegmentPatterns),
      expiresAt: _clock().add(ttl),
      inlineBody: inlineBody,
    );
    _tokens[id] = token;
    return token;
  }

  StreamProxyToken? lookup(String id) {
    final token = _tokens[id];
    if (token == null) {
      return null;
    }
    if (!token.expiresAt.isAfter(_clock())) {
      _tokens.remove(id);
      return null;
    }
    // Move to the end so eviction is true LRU rather than FIFO.
    _tokens.remove(id);
    _tokens[id] = token;
    return token;
  }

  bool revoke(String id) => _tokens.remove(id) != null;

  void clear() => _tokens.clear();

  int get activeTokenCount {
    _removeExpired();
    return _tokens.length;
  }

  String _generateId() {
    final bytes = List<int>.generate(24, (_) => _random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  void _removeExpired() {
    final now = _clock();
    _tokens.removeWhere((_, token) => !token.expiresAt.isAfter(now));
  }
}

const _directCdnHostSuffixes = <String>[
  'bilivideo.com',
  'bilivideo.cn',
  'hdslb.com',
  'mountaintoys.cn',
  'szbdyd.com',
  'acgvideo.com',
];

bool shouldBypassProxyForStream(Uri uri) {
  final host = uri.host.toLowerCase();
  for (final suffix in _directCdnHostSuffixes) {
    if (host == suffix || host.endsWith('.$suffix')) {
      return true;
    }
  }
  return false;
}

String resolveStreamProxyRoute(Uri uri) {
  if (shouldBypassProxyForStream(uri)) {
    return 'DIRECT';
  }
  return HttpClient.findProxyFromEnvironment(uri);
}

class StreamProxyService {
  static const int maxPlaylistBytes = 8 * 1024 * 1024;

  StreamProxyService({StreamTokenRegistry? registry, HttpClient? httpClient})
    : registry = registry ?? StreamTokenRegistry(),
      _httpClient = httpClient,
      _ownsHttpClient = httpClient == null;

  final StreamTokenRegistry registry;
  HttpClient? _httpClient;
  final bool _ownsHttpClient;
  HttpServer? _server;
  bool _disposed = false;

  bool get isRunning => _server != null;
  int? get port => _server?.port;
  Uri? get baseUri {
    final server = _server;
    if (server == null) {
      return null;
    }
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
    );
  }

  Future<RegisteredStream> register({
    required Uri upstreamUri,
    Map<String, String> headers = const {},
    bool rewriteHls = false,
    List<String> adSegmentPatterns = const [],
    Duration ttl = const Duration(hours: 2),
  }) async {
    final base = baseUri;
    if (base == null) {
      throw StateError('Stream proxy is not running.');
    }
    final effectiveHeaders = <String, String>{
      'user-agent': defaultProxyUserAgent,
      ...headers,
    };
    final token = registry.register(
      upstreamUri: upstreamUri,
      headers: effectiveHeaders,
      rewriteHls: rewriteHls,
      adSegmentPatterns: adSegmentPatterns,
      ttl: ttl,
    );
    return RegisteredStream(
      token: token,
      proxyUri: base.replace(path: '/proxy/${token.id}'),
    );
  }

  Future<RegisteredStream> registerInline({
    required String content,
    Duration ttl = const Duration(hours: 2),
  }) async {
    final base = baseUri;
    if (base == null) {
      throw StateError('Stream proxy is not running.');
    }
    final token = registry.register(
      upstreamUri: Uri.parse('inline://solara'),
      inlineBody: content,
      ttl: ttl,
    );
    return RegisteredStream(
      token: token,
      proxyUri: base.replace(path: '/proxy/${token.id}'),
    );
  }

  HttpClient _ensureHttpClient() {
    final existing = _httpClient;
    if (existing != null) {
      return existing;
    }
    final created =
        HttpClient()
          ..autoUncompress = false
          ..connectionTimeout = const Duration(seconds: 15)
          ..idleTimeout = const Duration(seconds: 15)
          ..findProxy = resolveStreamProxyRoute;
    _httpClient = created;
    return created;
  }

  Future<void> start({int listenPort = 0}) async {
    if (_disposed) {
      throw StateError('Stream proxy has been disposed.');
    }
    if (_server != null) {
      return;
    }
    _ensureHttpClient();
    _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      listenPort,
      shared: false,
    );
    _server!.listen(
      (request) => unawaited(_handleSafely(request)),
      onError: (_) {},
    );
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    registry.clear();
    await server?.close(force: true);
    if (_ownsHttpClient) {
      final client = _httpClient;
      _httpClient = null;
      client?.close(force: true);
    }
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await stop();
  }

  Future<void> _handleSafely(HttpRequest request) async {
    try {
      await _handle(request);
    } catch (error) {
      try {
        _applyCors(request, request.response);
        request.response.statusCode = HttpStatus.badGateway;
        request.response.write('Proxy error: $error');
      } catch (_) {
        // Headers or the body were already sent; closing is all that remains.
      }
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (!NetworkGuard.isLoopbackProxyHostHeader(
      request.headers.host,
    )) {
      response.statusCode = HttpStatus.forbidden;
      response.write('Forbidden host header.');
      await response.close();
      return;
    }
    final origin = request.headers.value('origin');
    final originAllowed = origin == null ||
        NetworkGuard.isLoopbackWebOrigin(origin);
    if (origin != null && !originAllowed) {
      response.statusCode = HttpStatus.forbidden;
      response.write('Origin not allowed.');
      await response.close();
      return;
    }
    _applyCors(request, response);
    if (request.method == 'OPTIONS') {
      response.statusCode = HttpStatus.noContent;
      await response.close();
      return;
    }
    if (request.uri.path == '/health') {
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({'status': 'ok', 'tokens': registry.activeTokenCount}),
      );
      await response.close();
      return;
    }

    final segments = request.uri.pathSegments;
    if (segments.length != 2 || segments.first != 'proxy') {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD, OPTIONS');
      await response.close();
      return;
    }
    final token = registry.lookup(segments[1]);
    if (token == null) {
      response.statusCode = HttpStatus.notFound;
      response.write('Unknown or expired stream token.');
      await response.close();
      return;
    }
    if (token.inlineBody != null) {
      final body = utf8.encode(token.inlineBody!);
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType(
        'application',
        'dash+xml',
        charset: 'utf-8',
      );
      response.contentLength = body.length;
      if (request.method != 'HEAD') {
        response.add(body);
      }
      await response.close();
      return;
    }

    final upstreamRequest = await _ensureHttpClient().openUrl(
      request.method,
      token.upstreamUri,
    );
    upstreamRequest
      ..followRedirects = true
      ..maxRedirects = 5;
    token.headers.forEach(upstreamRequest.headers.set);
    upstreamRequest.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final range = request.headers.value(HttpHeaders.rangeHeader);
    if (range != null) {
      upstreamRequest.headers.set(HttpHeaders.rangeHeader, range);
    }
    final ifRange = request.headers.value(HttpHeaders.ifRangeHeader);
    if (ifRange != null) {
      upstreamRequest.headers.set(HttpHeaders.ifRangeHeader, ifRange);
    }
    final upstreamResponse = await upstreamRequest.close();

    final finalUri = _resolveFinalUri(
      token.upstreamUri,
      upstreamResponse.redirects,
    );
    if (finalUri.scheme != 'http' && finalUri.scheme != 'https') {
      throw StateError('Upstream redirected to unsupported scheme.');
    }
    final isPlaylist =
        token.rewriteHls &&
        _looksLikePlaylist(finalUri, upstreamResponse.headers.contentType);

    if (request.method == 'GET' &&
        isPlaylist &&
        upstreamResponse.statusCode >= 200 &&
        upstreamResponse.statusCode < 300) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in upstreamResponse) {
        if (builder.length + chunk.length > maxPlaylistBytes) {
          throw StateError('Playlist exceeds $maxPlaylistBytes bytes.');
        }
        builder.add(chunk);
      }
      final source = utf8.decode(builder.takeBytes(), allowMalformed: true);
      final remainingTtl = token.expiresAt.difference(DateTime.now());
      final proxyBase = baseUri;
      if (proxyBase == null) {
        throw StateError('Stream proxy stopped during playlist rewrite.');
      }
      final rewritten = rewriteHlsPlaylist(
        playlist: source,
        upstreamUri: finalUri,
        adSegmentPatterns: token.adSegmentPatterns,
        registerToken: (target, {required playlist}) {
          final child = registry.register(
            upstreamUri: target,
            headers: token.headers,
            rewriteHls: playlist,
            adSegmentPatterns: token.adSegmentPatterns,
            ttl: remainingTtl.inSeconds > 0
                ? remainingTtl
                : const Duration(hours: 2),
          );
          return proxyBase.replace(path: '/proxy/${child.id}');
        },
      );
      final encoded = utf8.encode(rewritten);
      response.statusCode = upstreamResponse.statusCode;
      _copySafeResponseHeaders(upstreamResponse.headers, response.headers);
      response.headers.contentType = ContentType(
        'application',
        'vnd.apple.mpegurl',
        charset: 'utf-8',
      );
      response.contentLength = encoded.length;
      response.add(encoded);
      await response.close();
      return;
    }

    response.statusCode = upstreamResponse.statusCode;
    _copySafeResponseHeaders(upstreamResponse.headers, response.headers);
    if (upstreamResponse.contentLength >= 0) {
      response.contentLength = upstreamResponse.contentLength;
    }
    if (request.method != 'HEAD') {
      await upstreamResponse.pipe(response);
    } else {
      await upstreamResponse.drain<void>();
      await response.close();
    }
  }

  Uri _resolveFinalUri(Uri original, List<RedirectInfo> redirects) {
    if (redirects.isEmpty) {
      return original;
    }
    final location = redirects.last.location;
    return location.hasScheme ? location : original.resolveUri(location);
  }

  bool _looksLikePlaylist(Uri uri, ContentType? contentType) {
    final path = uri.path.toLowerCase();
    final mime = contentType?.mimeType.toLowerCase() ?? '';
    return path.endsWith('.m3u8') ||
        mime.contains('mpegurl') ||
        mime == 'audio/x-mpegurl';
  }

  void _copySafeResponseHeaders(HttpHeaders source, HttpHeaders target) {
    const excluded = {
      'connection',
      'keep-alive',
      'proxy-authenticate',
      'proxy-authorization',
      'te',
      'trailer',
      'transfer-encoding',
      'upgrade',
      'content-length',
      'access-control-allow-origin',
      'access-control-allow-headers',
      'access-control-allow-methods',
    };
    source.forEach((name, values) {
      if (!excluded.contains(name.toLowerCase())) {
        target.set(name, values.join(', '));
      }
    });
  }

  void _applyCors(HttpRequest request, HttpResponse response) {
    final origin = request.headers.value('origin');
    if (origin != null && NetworkGuard.isLoopbackWebOrigin(origin)) {
      response.headers
        ..set('access-control-allow-origin', origin)
        ..set('vary', 'Origin')
        ..set('access-control-allow-methods', 'GET, HEAD, OPTIONS')
        ..set('access-control-allow-headers', 'Range, If-Range, Content-Type')
        ..set('access-control-expose-headers', 'Content-Length, Content-Range');
    }
  }
}
