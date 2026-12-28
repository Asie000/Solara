import 'dart:convert';

typedef PlaylistTokenRegistrar = Uri Function(
  Uri targetUri, {
  required bool playlist,
});

String rewriteHlsPlaylist({
  required String playlist,
  required Uri upstreamUri,
  required PlaylistTokenRegistrar registerToken,
  List<String> adSegmentPatterns = const [],
}) {
  final lines = const LineSplitter().convert(playlist);
  final patterns = [for (final pattern in adSegmentPatterns) RegExp(pattern)];
  final output = <String>[];
  var afterStreamInf = false;

  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      output.add(line);
      continue;
    }
    if (trimmed.startsWith('#')) {
      if (trimmed.contains('URI="')) {
        final isPlaylist =
            trimmed.startsWith('#EXT-X-MEDIA:') ||
            trimmed.startsWith('#EXT-X-I-FRAME-STREAM-INF:');
        final rewrittenTag = line.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (
          match,
        ) {
          final raw = match.group(1)!;
          final target = upstreamUri.resolve(raw);
          final proxy = registerToken(target, playlist: isPlaylist);
          return 'URI="$proxy"';
        });
        output.add(rewrittenTag);
      } else {
        output.add(line);
      }
      afterStreamInf = trimmed.startsWith('#EXT-X-STREAM-INF:');
      continue;
    }

    final target = upstreamUri.resolve(trimmed);
    final original = target.toString();
    if (patterns.any(
      (pattern) => pattern.hasMatch(trimmed) || pattern.hasMatch(original),
    )) {
      afterStreamInf = false;
      continue;
    }
    final isPlaylist =
        afterStreamInf || target.path.toLowerCase().endsWith('.m3u8');
    afterStreamInf = false;
    output.add(registerToken(target, playlist: isPlaylist).toString());
  }

  return output.join('\n');
}
