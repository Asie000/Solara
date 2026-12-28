import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../proxy/stream_proxy.dart';
import '../media/danmaku_protobuf.dart';
import 'bilibili_models.dart';
import 'stream_cache.dart';

class BilibiliException implements Exception {
  const BilibiliException(this.message);

  final String message;

  @override
  String toString() => 'BilibiliException: $message';
}

class BilibiliClient {
  BilibiliClient({
    HttpClient? httpClient,
    DateTime Function()? clock,
    this.apiBase = 'https://api.bilibili.com',
    this.commentBase = 'https://comment.bilibili.com',
    this.cookieProvider,
    this.cache,
  }) : _httpClient =
           httpClient ??
           (HttpClient()
             ..connectionTimeout = const Duration(seconds: 12)
             ..idleTimeout = const Duration(seconds: 15)
             ..autoUncompress = true),
       _clock = clock ?? DateTime.now;

  final HttpClient _httpClient;
  final DateTime Function() _clock;
  final String apiBase;
  final String commentBase;
  final String? Function(Uri uri)? cookieProvider;
  final StreamCacheStore? cache;
  ({String img, String sub, DateTime fetchedAt})? _wbiKeys;
  static const _wbiTtl = Duration(hours: 12);

  static const _mixinKeyEncTab = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
    37,
    48,
    7,
    16,
    24,
    55,
    40,
    61,
    26,
    17,
    0,
    1,
    60,
    51,
    30,
    4,
    22,
    25,
    54,
    21,
    56,
    59,
    6,
    63,
    57,
    62,
    11,
    36,
    20,
    34,
    44,
    52,
  ];

  Future<List<BilibiliVideo>> ranking({int page = 1}) async {
    if (page > 1) {
      return const [];
    }
    final json = await _getJson(
      _apiUri('/x/web-interface/ranking/v2', {'rid': '0', 'type': 'all'}),
    );
    final list = _map(json['data'])['list'];
    return [
      for (final item in list is List ? list : const [])
        if (item is Map) _parseVideo(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<BilibiliVideo>> popular({int page = 1}) async {
    final json = await _getJson(
      _apiUri('/x/web-interface/popular', {'pn': page.toString(), 'ps': '30'}),
    );
    final list = _map(json['data'])['list'];
    return [
      for (final item in list is List ? list : const [])
        if (item is Map) _parseVideo(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<BilibiliVideo>> region({required int rid, int page = 1}) async {
    if (page > 1) {
      return const [];
    }
    final json = await _getJson(
      _apiUri('/x/web-interface/ranking/region', {
        'rid': rid.toString(),
        'day': '3',
      }),
    );
    final list = json['data'];
    return [
      for (final item in list is List ? list : const [])
        if (item is Map) _parseVideo(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<BilibiliVideo>> search(
    String keyword, {
    int page = 1,
    String order = 'totalrank',
  }) async {
    final json = await _getJson(
      await _signedUri('/x/web-interface/wbi/search/type', {
        'search_type': 'video',
        'keyword': keyword,
        'page': page.toString(),
        'page_size': '30',
        'order': order,
      }),
    );
    final results = _map(json['data'])['result'];
    return [
      for (final item in results is List ? results : const [])
        if (item is Map) _parseVideo(Map<String, dynamic>.from(item)),
    ];
  }

  Future<BilibiliVideoDetail?> detail(String bvid) async {
    final json = await _getJson(
      _apiUri('/x/web-interface/view', {'bvid': bvid}),
    );
    final data = _map(json['data']);
    final rawPages = data['pages'];
    final pages = <BilibiliPage>[];
    if (rawPages is List) {
      for (final raw in rawPages) {
        if (raw is! Map) continue;
        final page = Map<String, dynamic>.from(raw);
        pages.add(
          BilibiliPage(
            cid: _int(page['cid']),
            page: _int(page['page'], fallback: pages.length + 1),
            part: page['part']?.toString() ?? '',
            durationSeconds: _int(page['duration']),
          ),
        );
      }
    }
    if (pages.isEmpty) {
      final cid = _int(data['cid']);
      if (cid > 0) {
        pages.add(
          BilibiliPage(
            cid: cid,
            page: 1,
            part: data['title']?.toString() ?? '',
            durationSeconds: _int(data['duration']),
          ),
        );
      }
    }
    final owner = _map(data['owner']);
    return BilibiliVideoDetail(
      bvid: data['bvid']?.toString() ?? bvid,
      title: data['title']?.toString() ?? '',
      coverUrl: _https(data['pic']?.toString() ?? ''),
      description: data['desc']?.toString() ?? '',
      author: owner['name']?.toString() ?? '',
      typename: data['tname']?.toString() ?? '',
      pages: pages,
    );
  }

  Future<BilibiliPlayback> playback({
    required String bvid,
    required int cid,
    int quality = 80,
    bool dash = true,
  }) async {
    final episodeId = '$cid:$quality:${dash ? 'dash' : 'progressive'}';
    final cached = cache?.read(
      sourceKey: 'bilibili',
      videoId: bvid,
      episodeId: episodeId,
    );
    if (cached != null) {
      try {
        return _parsePlayback(cached);
      } catch (_) {
        cache?.evict(
          sourceKey: 'bilibili',
          videoId: bvid,
          episodeId: episodeId,
        );
      }
    }
    final json = await _getJson(
      await _signedUri('/x/player/wbi/playurl', {
        'bvid': bvid,
        'cid': cid.toString(),
        'qn': quality.toString(),
        'fnval': dash ? '4048' : '1',
        'fourk': '1',
      }),
    );
    final data = _map(json['data']);
    final playback = _parsePlayback(data);
    if (playback.videoStreams.isNotEmpty ||
        playback.progressiveUrls.isNotEmpty) {
      cache?.write(
        sourceKey: 'bilibili',
        videoId: bvid,
        episodeId: episodeId,
        payload: data,
      );
    }
    return playback;
  }

  BilibiliPlayback _parsePlayback(Map<String, dynamic> data) {
    final dash = _map(data['dash']);
    final videos = <BilibiliMediaStream>[];
    final audios = <BilibiliMediaStream>[];
    for (final raw
        in dash['video'] is List ? dash['video'] as List : const []) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final url = _https(
        item['baseUrl']?.toString() ?? item['base_url']?.toString() ?? '',
      );
      if (url.isEmpty) continue;
      videos.add(
        BilibiliMediaStream(
          url: Uri.parse(url),
          bandwidth: _int(item['bandwidth']),
          codecs: item['codecs']?.toString() ?? 'avc1.64001f',
          width: _int(item['width']),
          height: _int(item['height']),
        ),
      );
    }
    for (final raw
        in dash['audio'] is List ? dash['audio'] as List : const []) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final url = _https(
        item['baseUrl']?.toString() ?? item['base_url']?.toString() ?? '',
      );
      if (url.isEmpty) continue;
      audios.add(
        BilibiliMediaStream(
          url: Uri.parse(url),
          bandwidth: _int(item['bandwidth']),
          codecs: item['codecs']?.toString() ?? 'mp4a.40.2',
        ),
      );
    }
    final progressive = <Uri>[];
    final durl = data['durl'];
    if (durl is List) {
      for (final raw in durl) {
        if (raw is! Map) continue;
        final url = _https(
          Map<String, dynamic>.from(raw)['url']?.toString() ?? '',
        );
        if (url.isNotEmpty) progressive.add(Uri.parse(url));
      }
    }
    return BilibiliPlayback(
      durationSeconds: _int(data['timelength']) ~/ 1000,
      quality: _int(data['quality']),
      videoStreams: videos,
      audioStreams: audios,
      progressiveUrls: progressive,
    );
  }

  Future<List<BilibiliDanmakuData>> danmaku(int cid) async {
    try {
      final bytes = await _getBytes(
        _apiUri('/x/v2/dm/web/seg.so', {
          'type': '1',
          'oid': cid.toString(),
          'segment_index': '1',
        }),
      );
      final protobuf = parseDanmakuProtobuf(bytes);
      if (protobuf.isNotEmpty) {
        return [
          for (final item in protobuf)
            BilibiliDanmakuData(
              timeMs: item.timeMs,
              mode: item.mode,
              color: item.color,
              text: item.text,
            ),
        ];
      }
    } catch (_) {
      // Older deployments expose XML danmaku only; fall back below.
    }
    final json = await _getText(Uri.parse('$commentBase/$cid.xml'));
    final pattern = RegExp(r'<d p="([^"]+)">(.*?)</d>', dotAll: true);
    final result = <BilibiliDanmakuData>[];
    for (final match in pattern.allMatches(json)) {
      final parts = match.group(1)!.split(',');
      if (parts.length < 4) continue;
      result.add(
        BilibiliDanmakuData(
          timeMs: ((double.tryParse(parts[0]) ?? 0) * 1000).round(),
          mode: int.tryParse(parts[1]) ?? 1,
          color: int.tryParse(parts[3]) ?? 0xFFFFFF,
          text: _decodeXml(match.group(2)!),
        ),
      );
    }
    return result;
  }

  Future<({bool loggedIn, String userName})> loginInfo() async {
    final json = await _getJson(
      _apiUri('/x/web-interface/nav', const {}),
      allowApiError: true,
    );
    final data = _map(json['data']);
    return (
      loggedIn: data['isLogin'] == true,
      userName: data['uname']?.toString() ?? '',
    );
  }

  Future<Uri> _signedUri(String path, Map<String, String> parameters) async {
    final keys = await _loadWbiKeys();
    final raw = [
      ...keys.img.codeUnits,
      ...keys.sub.codeUnits,
    ].map((value) => String.fromCharCode(value)).toList();
    final mixin = _mixinKeyEncTab.take(32).map((index) => raw[index]).join();
    final params = <String, String>{
      ...parameters,
      'wts': (_clock().millisecondsSinceEpoch ~/ 1000).toString(),
    };
    final sorted = params.keys.toList()..sort();
    final query = sorted
        .map(
          (key) =>
              '${Uri.encodeQueryComponent(key)}='
              '${Uri.encodeQueryComponent(params[key]!.replaceAll(RegExp(r"[!'()*]"), ''))}',
        )
        .join('&');
    final signature = md5.convert(utf8.encode('$query$mixin')).toString();
    final base = apiBase.replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$base$path?$query&w_rid=$signature');
  }

  Future<({String img, String sub})> _loadWbiKeys() async {
    final cached = _wbiKeys;
    final now = _clock();
    if (cached != null && now.difference(cached.fetchedAt) < _wbiTtl) {
      return (img: cached.img, sub: cached.sub);
    }
    final json = await _getJson(
      _apiUri('/x/web-interface/nav', const {}),
      allowApiError: true,
    );
    final image = _map(_map(json['data'])['wbi_img']);
    final imgUrl = image['img_url']?.toString() ?? '';
    final subUrl = image['sub_url']?.toString() ?? '';
    String keyPart(String url) {
      final name = url.split('/').last;
      final dot = name.indexOf('.');
      return dot < 0 ? name : name.substring(0, dot);
    }

    final img = keyPart(imgUrl);
    final sub = keyPart(subUrl);
    if (img.isEmpty || sub.isEmpty || img.length + sub.length < 64) {
      throw const BilibiliException('无法获取有效的 WBI 签名密钥');
    }
    _wbiKeys = (img: img, sub: sub, fetchedAt: now);
    return (img: img, sub: sub);
  }

  Uri _apiUri(String path, Map<String, String> query) {
    final base = Uri.parse(apiBase);
    final basePath = base.path.replaceAll(RegExp(r'/$'), '');
    return base.replace(
      path: '$basePath$path',
      queryParameters: query.isEmpty ? null : query,
    );
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    bool allowApiError = false,
  }) async {
    final body = await _getText(uri);
    final Map<String, dynamic> json;
    try {
      json = Map<String, dynamic>.from(jsonDecode(body) as Map);
    } catch (error) {
      throw BilibiliException('无法解析响应：$error');
    }
    final code = _int(json['code']);
    if (!allowApiError && code != 0) {
      throw BilibiliException(
        'Bilibili API 错误 $code：${json['message'] ?? json['msg'] ?? ''}',
      );
    }
    return json;
  }

  Future<String> _getText(Uri uri) async {
    final bytes = await _getBytes(uri);
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<Uint8List> _getBytes(Uri uri) async {
    const timeout = Duration(seconds: 15);
    final request = await _httpClient.getUrl(uri).timeout(timeout);
    request
      ..followRedirects = true
      ..maxRedirects = 5;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set('referer', 'https://www.bilibili.com/')
      ..set('origin', 'https://www.bilibili.com')
      ..set(HttpHeaders.acceptEncodingHeader, 'identity');
    final cookie = cookieProvider?.call(uri)?.trim() ?? '';
    if (cookie.isNotEmpty) {
      request.headers.set(HttpHeaders.cookieHeader, cookie);
    }
    final response = await request.close().timeout(timeout);
    final bytes = await response
        .timeout(timeout)
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BilibiliException('HTTP ${response.statusCode}');
    }
    return Uint8List.fromList(bytes);
  }

  BilibiliVideo _parseVideo(Map<String, dynamic> json) {
    var title = json['title']?.toString() ?? '';
    title = _decodeXml(title.replaceAll(RegExp(r'<[^>]+>'), ''));
    final owner = _map(json['owner']);
    final stat = _map(json['stat']);
    final pubdate = _int(json['pubdate'] ?? json['ctime']);
    return BilibiliVideo(
      bvid: json['bvid']?.toString() ?? '',
      title: title,
      coverUrl: _https(json['pic']?.toString() ?? ''),
      author: _decodeXml(
        owner['name']?.toString() ?? json['author']?.toString() ?? '',
      ),
      durationSeconds: _durationSeconds(json['duration']),
      playCount: _int(stat['view'] ?? json['play']),
      typename: json['tname']?.toString() ?? json['typename']?.toString() ?? '',
      pubdate: pubdate > 0
          ? DateTime.fromMillisecondsSinceEpoch(pubdate * 1000)
          : null,
    );
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static int _int(Object? value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static int _durationSeconds(Object? value) {
    final text = value?.toString() ?? '';
    if (text.contains(':')) {
      final parts = text.split(':').map(int.tryParse).whereType<int>().toList();
      if (parts.length == 2) return parts[0] * 60 + parts[1];
      if (parts.length == 3) {
        return parts[0] * 3600 + parts[1] * 60 + parts[2];
      }
    }
    return _int(value);
  }

  static String _https(String value) {
    if (value.startsWith('//')) return 'https:$value';
    if (value.startsWith('http://')) {
      return 'https://${value.substring('http://'.length)}';
    }
    return value;
  }

  static String _decodeXml(String value) {
    var decoded = value
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ');
    decoded = decoded.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
      final code = int.tryParse(match.group(1)!, radix: 16);
      return code == null ? match.group(0)! : String.fromCharCode(code);
    });
    decoded = decoded.replaceAllMapped(RegExp(r'&#([0-9]+);'), (match) {
      final code = int.tryParse(match.group(1)!);
      return code == null ? match.group(0)! : String.fromCharCode(code);
    });
    return decoded.replaceAll('&amp;', '&');
  }

  void close() {
    _httpClient.close(force: true);
  }
}

class BilibiliDanmakuData {
  const BilibiliDanmakuData({
    required this.timeMs,
    required this.mode,
    required this.color,
    required this.text,
  });

  final int timeMs;
  final int mode;
  final int color;
  final String text;
}
