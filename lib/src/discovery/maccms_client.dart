import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:enough_convert/enough_convert.dart';

import '../proxy/stream_proxy.dart';
import 'maccms_models.dart';
import 'stream_cache.dart';

typedef MacCmsJsonFetcher = Future<Map<String, dynamic>> Function(
  Uri uri,
  Map<String, String> headers,
);

class MacCmsException implements Exception {
  const MacCmsException(this.message);

  final String message;

  @override
  String toString() => 'MacCmsException: $message';
}

class IoMacCmsTransport {
  IoMacCmsTransport({HttpClient? client})
    : _client =
          client ??
          (HttpClient()
            ..connectionTimeout = const Duration(seconds: 15)
            ..idleTimeout = const Duration(seconds: 15)
            ..autoUncompress = true);

  final HttpClient _client;

  Future<Map<String, dynamic>> fetch(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final request = await _client.getUrl(uri);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/json,text/plain,*/*',
    );
    request.headers.set('user-agent', defaultProxyUserAgent);
    headers.forEach(request.headers.set);
    final response = await request.close();
    final bytes = await response.fold<List<int>>(
      <int>[],
      (buffer, chunk) => buffer..addAll(chunk),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw MacCmsException(
        'HTTP ${response.statusCode} while requesting $uri',
      );
    }
    final charset = response.headers.contentType?.charset?.toLowerCase() ?? '';
    final String body;
    if (charset.contains('gbk') || charset.contains('gb2312')) {
      body = const GbkCodec().decode(bytes);
    } else {
      body = utf8.decode(bytes, allowMalformed: true);
    }
    return decodeMacCmsJson(body);
  }

  void close() {
    _client.close(force: true);
  }
}

Map<String, dynamic> decodeMacCmsJson(String body) {
  var text = body.replaceFirst('\uFEFF', '').trim();
  if (!text.startsWith('{') && !text.startsWith('[')) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) {
      text = text.substring(start, end + 1);
    }
  }
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw const MacCmsException('MacCMS response root is not an object.');
  } on MacCmsException {
    rethrow;
  } catch (error) {
    throw MacCmsException('Invalid MacCMS JSON: $error');
  }
}

class MacCmsClient {
  MacCmsClient({
    required String baseUrl,
    this.fetcher,
    this.headers = const {},
    this.sourceKey = 'maccms',
    this.cache,
  }) : _baseUri = Uri.parse(baseUrl.trim()),
       _transport = null;

  final Uri _baseUri;
  final MacCmsJsonFetcher? fetcher;
  final Map<String, String> headers;
  final String sourceKey;
  final StreamCacheStore? cache;
  IoMacCmsTransport? _transport;

  Uri get baseUri => _baseUri;

  String get origin {
    final port = _baseUri.hasPort ? ':${_baseUri.port}' : '';
    return '${_baseUri.scheme}://${_baseUri.host}$port';
  }

  String? get referer => _baseUri.hasScheme ? '$origin/' : null;

  Future<Map<String, dynamic>> _fetch(Map<String, String?> parameters) {
    final query = <String, String>{..._baseUri.queryParameters};
    for (final entry in parameters.entries) {
      if (entry.value != null && entry.value!.isNotEmpty) {
        query[entry.key] = entry.value!;
      }
    }
    final uri = _baseUri.replace(queryParameters: query);
    final localFetcher = fetcher;
    if (localFetcher != null) {
      return localFetcher(uri, headers);
    }
    _transport ??= IoMacCmsTransport();
    return _transport!.fetch(uri, headers);
  }

  Future<MacCmsListPage> list({
    int page = 1,
    String? typeId,
    String? keyword,
  }) async {
    final json = await _fetch({
      'ac': 'detail',
      'pg': page.toString(),
      if (typeId != null && typeId != '0' && typeId.isNotEmpty) 't': typeId,
      if (keyword != null && keyword.trim().isNotEmpty) 'wd': keyword.trim(),
    });
    final rawItems = json['list'];
    final items = <MacCmsVideoSummary>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map) {
          items.add(_parseSummary(Map<String, dynamic>.from(raw)));
        }
      }
    }
    final categories = <MacCmsCategory>[];
    final rawClasses = json['class'];
    if (rawClasses is List) {
      for (final raw in rawClasses) {
        if (raw is! Map) {
          continue;
        }
        final map = Map<String, dynamic>.from(raw);
        final id = _asInt(map['type_id'] ?? map['tid'] ?? map['id']);
        final name = _asString(map['type_name'] ?? map['name']);
        if (id != null && name.isNotEmpty) {
          categories.add(
            MacCmsCategory(
              id: id,
              name: name,
              parentId: _asInt(map['type_pid'] ?? map['pid']) ?? 0,
            ),
          );
        }
      }
    }
    final currentPage = _asInt(json['page']) ?? page;
    final pageCount = _asInt(json['pagecount'] ?? json['page_count']) ?? 0;
    final total = _asInt(json['total']) ?? items.length;
    final limit = _asInt(json['limit']) ?? 20;
    final hasMore = pageCount > 0
        ? currentPage < pageCount
        : (total > 0 && currentPage * limit < total);
    return MacCmsListPage(
      items: items,
      categories: categories,
      page: currentPage,
      pageCount: pageCount,
      total: total,
      hasMore: hasMore,
    );
  }

  Future<MacCmsVideoDetail?> detail(int id) async {
    final cached = cache?.read(
      sourceKey: sourceKey,
      videoId: id.toString(),
      episodeId: 'detail',
    );
    if (cached != null) {
      try {
        return _parseDetail(cached);
      } catch (_) {
        cache?.evict(
          sourceKey: sourceKey,
          videoId: id.toString(),
          episodeId: 'detail',
        );
      }
    }
    final json = await _fetch({'ac': 'detail', 'ids': id.toString()});
    final rawItems = json['list'];
    if (rawItems is! List || rawItems.isEmpty || rawItems.first is! Map) {
      return null;
    }
    final map = Map<String, dynamic>.from(rawItems.first as Map);
    final detail = _parseDetail(map);
    cache?.write(
      sourceKey: sourceKey,
      videoId: id.toString(),
      episodeId: 'detail',
      payload: map,
    );
    return detail;
  }

  MacCmsVideoSummary _parseSummary(Map<String, dynamic> json) {
    return MacCmsVideoSummary(
      id: _asInt(json['vod_id'] ?? json['id']) ?? 0,
      title: _asString(json['vod_name'] ?? json['name']),
      coverUrl: _asString(json['vod_pic'] ?? json['pic']),
      remarks: _asString(json['vod_remarks'] ?? json['note']),
      typeName: _asString(json['type_name'] ?? json['type']),
      year: _asString(json['vod_year'] ?? json['year']),
      area: _asString(json['vod_area'] ?? json['area']),
      language: _asString(json['vod_lang'] ?? json['lang']),
      score: _asString(json['vod_score'] ?? json['score']),
      updatedAt: _asString(json['vod_time'] ?? json['last']),
    );
  }

  MacCmsVideoDetail _parseDetail(Map<String, dynamic> json) {
    final summary = _parseSummary(json);
    return MacCmsVideoDetail(
      id: summary.id,
      title: summary.title,
      coverUrl: summary.coverUrl,
      remarks: summary.remarks,
      typeName: summary.typeName,
      year: summary.year,
      area: summary.area,
      language: summary.language,
      score: summary.score,
      updatedAt: summary.updatedAt,
      actor: _asString(json['vod_actor'] ?? json['actor']),
      director: _asString(json['vod_director'] ?? json['director']),
      description: _stripHtml(_asString(json['vod_content'] ?? json['des'])),
      playLines: parseMacCmsPlayLines(
        playFrom: _asString(json['vod_play_from'] ?? json['from']),
        playUrl: _asString(json['vod_play_url'] ?? json['url']),
      ),
    );
  }

  void close() {
    _transport?.close();
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '');
  }

  static String _asString(Object? value) => value?.toString().trim() ?? '';

  static String _stripHtml(String value) {
    return value
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}
