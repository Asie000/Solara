import '../discovery/discovery_models.dart';

class PluginSourceRecord {
  const PluginSourceRecord({
    required this.sourceKey,
    required this.name,
    required this.version,
    required this.script,
    required this.updatedAt,
    this.originUrl,
  });

  final String sourceKey;
  final String name;
  final String version;
  final String script;
  final String? originUrl;
  final DateTime updatedAt;
}

class PluginManifest {
  const PluginManifest({
    required this.sourceKey,
    required this.name,
    required this.version,
    required this.exploreConfigs,
    required this.categoryConfigs,
  });

  final String sourceKey;
  final String name;
  final String version;
  final List<ExploreConfig> exploreConfigs;
  final List<CategoryConfig> categoryConfigs;

  factory PluginManifest.fromJson(Map<String, dynamic> json) {
    final sourceKey = _firstString(json, ['key', 'id', 'sourceKey']);
    final name = _firstString(json, ['name', 'title']);
    final rawExplore = json['explore'] ?? json['exploreConfigs'] ?? const [];
    final rawCategories =
        json['categories'] ??
        json['category'] ??
        json['categoryConfigs'] ??
        const [];
    return PluginManifest(
      sourceKey: sourceKey,
      name: name.isEmpty ? sourceKey : name,
      version: _firstString(json, ['version']),
      exploreConfigs: [
        for (final item in _asList(rawExplore))
          if (item is Map)
            ExploreConfig.fromJson(Map<String, dynamic>.from(item)),
      ],
      categoryConfigs: [
        for (final item in _asList(rawCategories))
          if (item is Map)
            CategoryConfig.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }
}

class PluginEpisode {
  const PluginEpisode({
    required this.name,
    required this.url,
    this.headers = const {},
  });

  final String name;
  final String url;
  final Map<String, String> headers;

  factory PluginEpisode.fromJson(Object? raw) {
    if (raw is String) {
      return PluginEpisode(name: '正片', url: raw);
    }
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    final url = _firstString(map, ['url', 'playUrl', 'src']);
    final name = _firstString(map, ['name', 'title', 'label']);
    final headers = map['headers'] is Map
        ? {
            for (final entry in (map['headers'] as Map).entries)
              entry.key.toString(): entry.value.toString(),
          }
        : const <String, String>{};
    return PluginEpisode(
      name: name.isEmpty ? '正片' : name,
      url: url,
      headers: headers,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    if (headers.isNotEmpty) 'headers': headers,
  };
}

class PluginPlayLine {
  const PluginPlayLine({required this.name, required this.episodes});

  final String name;
  final List<PluginEpisode> episodes;

  factory PluginPlayLine.fromJson(Object? raw, int index) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    final name = _firstString(map, ['name', 'title', 'label']);
    final rawEpisodes = map['episodes'] ?? map['items'] ?? const [];
    return PluginPlayLine(
      name: name.isEmpty ? '线路 ${index + 1}' : name,
      episodes: [
        for (final item in _asList(rawEpisodes)) PluginEpisode.fromJson(item),
      ].where((episode) => episode.url.isNotEmpty).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'episodes': episodes.map((episode) => episode.toJson()).toList(),
  };
}

class PluginVideoDetail {
  const PluginVideoDetail({
    required this.title,
    required this.coverUrl,
    required this.description,
    required this.playLines,
    this.baseUrl = '',
    this.headers = const {},
    this.author = '',
    this.director = '',
    this.year = '',
    this.area = '',
    this.language = '',
    this.score = '',
    this.remarks = '',
    this.typeName = '',
  });

  final String title;
  final String coverUrl;
  final String description;
  final String baseUrl;
  final Map<String, String> headers;
  final String author;
  final String director;
  final String year;
  final String area;
  final String language;
  final String score;
  final String remarks;
  final String typeName;
  final List<PluginPlayLine> playLines;

  factory PluginVideoDetail.fromJson(Map<String, dynamic> map) {
    final rawLines = map['playLines'] ?? map['lines'] ?? map['play_lines'];
    final rawHeaders = map['headers'];
    return PluginVideoDetail(
      title: _firstString(map, ['title', 'name']),
      coverUrl: _firstString(map, ['coverUrl', 'cover', 'pic']),
      description: _firstString(map, ['description', 'desc', 'content']),
      baseUrl: _firstString(map, ['baseUrl', 'baseURL', 'referer']),
      headers: rawHeaders is Map
          ? {
              for (final entry in rawHeaders.entries)
                entry.key.toString(): entry.value.toString(),
            }
          : const {},
      author: _firstString(map, ['author', 'actor', 'cast']),
      director: _firstString(map, ['director']),
      year: _firstString(map, ['year']),
      area: _firstString(map, ['area', 'region']),
      language: _firstString(map, ['language', 'lang']),
      score: _firstString(map, ['score', 'rating']),
      remarks: _firstString(map, ['remarks', 'note', 'status']),
      typeName: _firstString(map, ['typeName', 'type']),
      playLines: [
        for (var index = 0; index < _asList(rawLines).length; index++)
          PluginPlayLine.fromJson(_asList(rawLines)[index], index),
      ].where((line) => line.episodes.isNotEmpty).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'coverUrl': coverUrl,
    'description': description,
    if (baseUrl.isNotEmpty) 'baseUrl': baseUrl,
    if (headers.isNotEmpty) 'headers': headers,
    'author': author,
    'director': director,
    'year': year,
    'area': area,
    'language': language,
    'score': score,
    'remarks': remarks,
    'typeName': typeName,
    'playLines': playLines.map((line) => line.toJson()).toList(),
  };
}

Map<String, dynamic> normalizePluginCardJson(
  Map<String, dynamic> json,
  String sourceKey, {
  CardAspectRatio defaultAspect = CardAspectRatio.wide,
}) {
  final result = Map<String, dynamic>.from(json);
  result['sourceKey'] = sourceKey;
  result['videoId'] = _firstString(json, ['videoId', 'id', 'key']);
  result['title'] = _firstString(json, ['title', 'name']);
  result['coverUrl'] = _firstString(json, [
    'coverUrl',
    'cover',
    'pic',
    'thumbnail',
  ]);
  if (result['coverUrl'] == '') {
    result.remove('coverUrl');
  }
  if (json['aspectRatio'] == null) {
    result['aspectRatio'] = json['poster'] == true
        ? CardAspectRatio.poster.wireValue
        : defaultAspect.wireValue;
  }
  if (json['author'] == null) {
    result['author'] = _firstString(json, ['uploader', 'owner', 'artist']);
  }
  if (json['durationText'] == null) {
    final duration = _firstString(json, ['duration', 'durationLabel']);
    if (duration.isNotEmpty) {
      result['durationText'] = duration;
    }
  }
  if (json['statusBadge'] == null) {
    final badge = _firstString(json, ['badge', 'note', 'status']);
    if (badge.isNotEmpty) {
      result['statusBadge'] = badge;
    }
  }
  return result;
}

List<T> pluginAsList<T>(Object? value) {
  return [for (final item in _asList(value)) item as T];
}

List<dynamic> _asList(Object? value) {
  if (value is List) {
    return value;
  }
  if (value == null) {
    return const [];
  }
  return [value];
}

String _firstString(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString().trim();
    }
  }
  return '';
}
