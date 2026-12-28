import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'discovery_models.dart';

class MacCmsSourceConfig {
  const MacCmsSourceConfig({
    required this.sourceKey,
    required this.name,
    required this.baseUrl,
    this.headers = const {},
  });

  final String sourceKey;
  final String name;
  final String baseUrl;
  final Map<String, String> headers;

  MacCmsSourceConfig copyWith({
    String? sourceKey,
    String? name,
    String? baseUrl,
    Map<String, String>? headers,
  }) {
    return MacCmsSourceConfig(
      sourceKey: sourceKey ?? this.sourceKey,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      headers: headers ?? this.headers,
    );
  }

  Map<String, dynamic> toJson() => {
    'sourceKey': sourceKey,
    'name': name,
    'baseUrl': baseUrl,
    if (headers.isNotEmpty) 'headers': headers,
  };

  factory MacCmsSourceConfig.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        final key = entry.key.toString().trim();
        final value = entry.value.toString().trim();
        if (key.isNotEmpty && value.isNotEmpty) {
          headers[key] = value;
        }
      }
    }
    return MacCmsSourceConfig(
      sourceKey: json['sourceKey'] as String? ?? '',
      name: json['name'] as String? ?? '',
      baseUrl: json['baseUrl'] as String? ?? '',
      headers: headers,
    );
  }

  static String deriveSourceKey(String baseUrl) {
    final digest = sha1
        .convert(utf8.encode(baseUrl.trim()))
        .toString()
        .substring(0, 10);
    return 'maccms-$digest';
  }
}

Map<String, String> parseHeaderLines(String raw) {
  final headers = <String, String>{};
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) {
      continue;
    }
    final separator = trimmed.indexOf(':');
    if (separator <= 0) {
      continue;
    }
    final key = trimmed.substring(0, separator).trim();
    final value = trimmed.substring(separator + 1).trim();
    if (key.isNotEmpty && value.isNotEmpty) {
      headers[key] = value;
    }
  }
  return headers;
}

String formatHeaderLines(Map<String, String> headers) {
  return [
    for (final entry in headers.entries) '${entry.key}: ${entry.value}',
  ].join('\n');
}

List<MacCmsSourceConfig> parseMacCmsBatchConfig(String raw) {
  final input = raw.trim();
  if (input.isEmpty) {
    return const [];
  }
  final configs = <MacCmsSourceConfig>[];
  final seenKeys = <String>{};

  void addCandidate({
    String? sourceKey,
    String? name,
    required String rawUrl,
    Map<String, String> headers = const {},
  }) {
    final normalized = rawUrl
        .trim()
        .replaceAll('：', ':')
        .replaceAll('。', '.')
        .replaceAll('／', '/');
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return;
    }
    final trimmedKey = sourceKey?.trim() ?? '';
    final key = trimmedKey.isNotEmpty
        ? (trimmedKey.startsWith('maccms-')
              ? trimmedKey
              : 'maccms-${_safeKey(trimmedKey)}')
        : MacCmsSourceConfig.deriveSourceKey(normalized);
    if (!seenKeys.add(key)) {
      return;
    }
    final trimmedName = name?.trim() ?? '';
    configs.add(
      MacCmsSourceConfig(
        sourceKey: key,
        name: trimmedName.isEmpty ? uri.host : trimmedName,
        baseUrl: normalized,
        headers: headers,
      ),
    );
  }

  void parseJsonObject(Map<dynamic, dynamic> map) {
    final url = (map['baseUrl'] ?? map['api'] ?? map['url'] ?? '')
        .toString()
        .trim();
    if (url.isEmpty || (!url.startsWith('http://') && !url.startsWith('https://'))) {
      return;
    }
    final rawType = map['type'];
    if (rawType is int && rawType != 0 && rawType != 1) {
      return;
    }
    final name = (map['name'] ?? map['title'] ?? '').toString();
    final key = (map['sourceKey'] ?? map['key'] ?? '').toString();
    final headers = <String, String>{};
    final rawHeaders = map['headers'] ?? map['header'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        final k = entry.key.toString().trim();
        final v = entry.value.toString().trim();
        if (k.isNotEmpty && v.isNotEmpty) {
          headers[k] = v;
        }
      }
    }
    addCandidate(
      sourceKey: key.isEmpty ? null : key,
      name: name,
      rawUrl: url,
      headers: headers,
    );
  }

  if (input.startsWith('[') || input.startsWith('{')) {
    final decoded = jsonDecode(input);
    if (decoded is List) {
      for (final item in decoded) {
        if (item is Map) {
          parseJsonObject(item);
        }
      }
      return configs;
    }
    if (decoded is Map) {
      final sites = decoded['sites'] ?? decoded['sources'] ?? decoded['list'];
      if (sites is List) {
        for (final item in sites) {
          if (item is Map) {
            parseJsonObject(item);
          }
        }
        return configs;
      }
      parseJsonObject(decoded);
      return configs;
    }
  }

  for (final rawLine in input.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }
    final comma = line.indexOf(',');
    if (comma > 0) {
      final name = line.substring(0, comma).trim();
      final url = line.substring(comma + 1).trim();
      addCandidate(name: name, rawUrl: url);
    } else {
      addCandidate(rawUrl: line);
    }
  }
  return configs;
}

String _safeKey(String value) {
  final cleaned = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
  final trimmed = cleaned.replaceAll(RegExp(r'^-+|-+$'), '');
  if (trimmed.isEmpty) {
    return sha1.convert(utf8.encode(value)).toString().substring(0, 10);
  }
  return trimmed;
}

class MacCmsCategory {
  const MacCmsCategory({
    required this.id,
    required this.name,
    this.parentId = 0,
  });

  final int id;
  final String name;
  final int parentId;
}

class MacCmsEpisode {
  const MacCmsEpisode({required this.name, required this.url});

  final String name;
  final String url;
}

class MacCmsPlayLine {
  const MacCmsPlayLine({required this.name, required this.episodes});

  final String name;
  final List<MacCmsEpisode> episodes;
}

class MacCmsVideoSummary {
  const MacCmsVideoSummary({
    required this.id,
    required this.title,
    required this.coverUrl,
    required this.remarks,
    required this.typeName,
    required this.year,
    required this.area,
    required this.language,
    required this.score,
    required this.updatedAt,
  });

  final int id;
  final String title;
  final String coverUrl;
  final String remarks;
  final String typeName;
  final String year;
  final String area;
  final String language;
  final String score;
  final String updatedAt;

  VideoCard toCard(String sourceKey) {
    final stats = [
      if (year.isNotEmpty) year,
      if (area.isNotEmpty) area,
      if (score.isNotEmpty) '评分 $score',
    ].join(' · ');
    return VideoCard(
      sourceKey: sourceKey,
      videoId: id.toString(),
      title: title,
      coverUrl: coverUrl,
      aspectRatio: CardAspectRatio.poster,
      author: typeName.isEmpty ? null : typeName,
      statusBadge: remarks.isEmpty ? null : remarks,
      statText: stats.isEmpty ? null : stats,
      updatedAtText: updatedAt.isEmpty ? null : updatedAt,
      payload: {'macCmsId': id},
    );
  }
}

class MacCmsVideoDetail extends MacCmsVideoSummary {
  const MacCmsVideoDetail({
    required super.id,
    required super.title,
    required super.coverUrl,
    required super.remarks,
    required super.typeName,
    required super.year,
    required super.area,
    required super.language,
    required super.score,
    required super.updatedAt,
    required this.actor,
    required this.director,
    required this.description,
    required this.playLines,
  });

  final String actor;
  final String director;
  final String description;
  final List<MacCmsPlayLine> playLines;
}

class MacCmsListPage {
  const MacCmsListPage({
    required this.items,
    required this.categories,
    required this.page,
    required this.pageCount,
    required this.total,
    required this.hasMore,
  });

  final List<MacCmsVideoSummary> items;
  final List<MacCmsCategory> categories;
  final int page;
  final int pageCount;
  final int total;
  final bool hasMore;
}

List<MacCmsPlayLine> parseMacCmsPlayLines({
  required String playFrom,
  required String playUrl,
}) {
  final fromParts = playFrom.split(r'$$$');
  final urlParts = playUrl.split(r'$$$');
  final lines = <MacCmsPlayLine>[];
  for (var index = 0; index < urlParts.length; index++) {
    final episodes = <MacCmsEpisode>[];
    for (final rawEpisode in urlParts[index].split('#')) {
      final entry = rawEpisode.trim();
      if (entry.isEmpty) {
        continue;
      }
      final separator = entry.indexOf(r'$');
      if (separator <= 0 || separator == entry.length - 1) {
        continue;
      }
      final name = entry.substring(0, separator).trim();
      final url = entry.substring(separator + 1).trim();
      if (name.isEmpty || url.isEmpty) {
        continue;
      }
      episodes.add(MacCmsEpisode(name: name, url: url));
    }
    if (episodes.isEmpty) {
      continue;
    }
    final lineName = index < fromParts.length ? fromParts[index].trim() : '';
    lines.add(
      MacCmsPlayLine(
        name: lineName.isEmpty ? '线路 ${index + 1}' : lineName,
        episodes: episodes,
      ),
    );
  }
  return lines;
}
