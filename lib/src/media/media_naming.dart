import 'dart:io';

import 'package:path/path.dart' as p;

class ParsedVideoName {
  const ParsedVideoName({
    required this.groupTitle,
    required this.episodeTitle,
    required this.kind,
    required this.seasonNumber,
    required this.episodeNumber,
    this.year,
  });

  final String groupTitle;
  final String episodeTitle;
  final String kind;
  final int seasonNumber;
  final int episodeNumber;
  final int? year;
}

class SubtitleMatch {
  const SubtitleMatch({
    required this.file,
    required this.language,
    required this.label,
    required this.format,
  });

  final File file;
  final String language;
  final String label;
  final String format;
}

ParsedVideoName parseVideoFileName(String fileName) {
  var stem = p.basenameWithoutExtension(fileName);
  stem = stem.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
  stem = stem.replaceAll(RegExp(r'[._]+'), ' ');
  stem = stem.replaceAll(RegExp(r'\s+'), ' ').trim();

  final yearMatch = RegExp(r'(?:^|\s)((?:19|20)\d{2})(?=$|\s)')
      .firstMatch(stem);
  final year = int.tryParse(yearMatch?.group(1) ?? '');

  final patterns = <RegExp>[
    RegExp(
      r'^(.*?)\bS(\d{1,2})[\s._-]*E(\d{1,3})\b(.*)$',
      caseSensitive: false,
    ),
    RegExp(r'^(.*?)第\s*(\d{1,4})\s*[集话話](.*)$'),
    RegExp(
      r'^(.*?)(?:^|[\s._-])(?:EP?|Episode)\s*[-_.]?\s*(\d{1,4})(?=$|[\s._-])(.*)$',
      caseSensitive: false,
    ),
  ];

  String? prefix;
  String? suffix;
  int? season;
  int? episode;
  for (final pattern in patterns) {
    final match = pattern.firstMatch(stem);
    if (match == null) {
      continue;
    }
    if (match.groupCount >= 4 && pattern.pattern.contains(r'S(\d')) {
      prefix = match.group(1);
      season = int.tryParse(match.group(2) ?? '');
      episode = int.tryParse(match.group(3) ?? '');
      suffix = match.group(4);
    } else if (match.groupCount == 3 && pattern.pattern.contains('第')) {
      prefix = match.group(1);
      season = 1;
      episode = int.tryParse(match.group(2) ?? '');
      suffix = match.group(3);
    } else {
      prefix = match.group(1);
      season = 1;
      episode = int.tryParse(match.group(2) ?? '');
      suffix = match.group(3);
    }
    break;
  }

  if (episode != null) {
    final prefixWithoutYear = year == null
        ? (prefix ?? '')
        : (prefix ?? '').replaceAll(year.toString(), '');
    final seriesTitle = _cleanTitle(prefixWithoutYear);
    final safeSeriesTitle = seriesTitle.isEmpty ? '未命名系列' : seriesTitle;
    final tail = _cleanTitle(suffix ?? '');
    final episodeTitle = tail.isEmpty
        ? '第 ${episode.toString().padLeft(2, '0')} 集'
        : '第 ${episode.toString().padLeft(2, '0')} 集 · $tail';
    return ParsedVideoName(
      groupTitle: safeSeriesTitle,
      episodeTitle: episodeTitle,
      kind: 'series',
      seasonNumber: season ?? 1,
      episodeNumber: episode,
      year: year,
    );
  }

  final stemWithoutYear = year == null
      ? stem
      : stem.replaceAll(year.toString(), '');
  final title = _cleanTitle(stemWithoutYear);
  final safeTitle = title.isEmpty
      ? p.basenameWithoutExtension(fileName)
      : title;
  return ParsedVideoName(
    groupTitle: safeTitle,
    episodeTitle: safeTitle,
    kind: 'standalone',
    seasonNumber: 1,
    episodeNumber: 1,
    year: year,
  );
}

String videoGroupKey({
  required String relativePath,
  required ParsedVideoName parsed,
}) {
  final normalized = relativePath.replaceAll(r'\', '/');
  if (parsed.kind == 'series') {
    final directory = p.posix.dirname(normalized);
    return 'series:$directory:${_slug(parsed.groupTitle)}';
  }
  return 'file:${normalized.toLowerCase()}';
}

List<SubtitleMatch> matchSubtitles({
  required File videoFile,
  required List<File> subtitleFiles,
}) {
  final videoStem = p.basenameWithoutExtension(videoFile.path);
  final videoDirectory = p.dirname(videoFile.path);
  final matches = <SubtitleMatch>[];
  for (final subtitle in subtitleFiles) {
    if (p.dirname(subtitle.path) != videoDirectory) {
      continue;
    }
    final subtitleStem = p.basenameWithoutExtension(subtitle.path);
    if (!subtitleStem.startsWith(videoStem)) {
      continue;
    }
    final remainder = subtitleStem.substring(videoStem.length);
    if (remainder.isNotEmpty && !RegExp(r'^[._\-\s]').hasMatch(remainder)) {
      continue;
    }
    final language = _languageFromSuffix(remainder);
    matches.add(
      SubtitleMatch(
        file: subtitle,
        language: language.code,
        label: language.label,
        format: p.extension(subtitle.path).replaceFirst('.', '').toLowerCase(),
      ),
    );
  }
  matches.sort((a, b) => a.file.path.compareTo(b.file.path));
  return matches;
}

String _cleanTitle(String value) {
  var result = value
      .replaceAll(RegExp(r'\((?:19|20)\d{2}\)'), ' ')
      .replaceAll(
        RegExp(
          r'\b(?:2160p|1080p|720p|480p|4k|uhd|web-dl|webrip|bluray|blu-ray|brrip|hdtv|x264|x265|h\.?264|h\.?265|hevc|av1|10bit|hdr10?|remux)\b',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(RegExp(r'[-_]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  result = result.replaceAll(RegExp(r'^[-–—:]+|[-–—:]+$'), '').trim();
  if (result.isNotEmpty &&
      !RegExp(r'[\u3400-\u9fff]').hasMatch(result) &&
      result == result.toLowerCase()) {
    result = result
        .split(' ')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }
  return result;
}

String _slug(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{N}]+', unicode: true),
  '-',
);

({String code, String label}) _languageFromSuffix(String suffix) {
  final normalized = suffix
      .toLowerCase()
      .replaceAll(RegExp(r'^[._\-\s]+'), '')
      .trim();
  if (normalized.isEmpty) {
    return (code: 'und', label: '默认字幕');
  }
  final compact = normalized.replaceAll('_', '-');
  if (RegExp(r'^(zh[-_]?(tw|hant|hk)|cht|tc)(?:$|[.-])').hasMatch(compact)) {
    return (code: 'zh-TW', label: '繁體中文');
  }
  if (RegExp(r'^(zh[-_]?(cn|hans|sg)?|chs|sc)(?:$|[.-])').hasMatch(compact)) {
    return (code: 'zh-CN', label: '简体中文');
  }
  if (RegExp(r'^(en|eng)(?:$|[.-])').hasMatch(compact)) {
    return (code: 'en', label: 'English');
  }
  if (RegExp(r'^(ja|jpn|jp)(?:$|[.-])').hasMatch(compact)) {
    return (code: 'ja', label: '日本語');
  }
  if (RegExp(r'^(ko|kor)(?:$|[.-])').hasMatch(compact)) {
    return (code: 'ko', label: '한국어');
  }
  final tokens = compact
      .split(RegExp(r'[.-]'))
      .where((token) => token.isNotEmpty)
      .toList();
  if (tokens.isNotEmpty) {
    final token = tokens.first;
    if (const {'zh', 'chs', 'cht', 'sc', 'tc'}.contains(token)) {
      return token == 'cht' || token == 'tc'
          ? (code: 'zh-TW', label: '繁體中文')
          : (code: 'zh-CN', label: '简体中文');
    }
  }
  return (
    code: 'und',
    label: suffix.replaceAll(RegExp(r'[._\-\s]+'), ' ').trim(),
  );
}
