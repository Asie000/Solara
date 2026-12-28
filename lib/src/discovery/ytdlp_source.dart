import '../plugins/ytdlp_bridge.dart';
import 'discovery_models.dart';
import 'stream_cache.dart';

class YtDlpSource implements SearchableVideoSource {
  YtDlpSource(this.bridge, {this.cache});

  final YtDlpBridge bridge;
  final StreamCacheStore? cache;

  @override
  String get sourceKey => 'youtube';

  @override
  String get name => 'YouTube (yt-dlp)';

  @override
  List<ExploreConfig> get exploreConfigs => const [];
  @override
  List<CategoryConfig> get categoryConfigs => const [];

  @override
  Future<List<FilterGroup>> getCategories(String categoryId) async => const [];

  @override
  Future<PagedResult<VideoCard>> getExplore({
    required String exploreId,
    String? subTabId,
    int page = 1,
    String? cursor,
  }) async => const PagedResult(items: [], hasMore: false);

  @override
  Future<Map<int, List<VideoCard>>> getSchedule({
    required String exploreId,
  }) async => {for (var day = 1; day <= 7; day++) day: <VideoCard>[]};

  @override
  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  }) async => const PagedResult(items: [], hasMore: false);

  @override
  Future<List<VideoCard>> search(String keyword, {int page = 1}) async {
    if (!bridge.available || page > 1) return const [];
    final entries = await bridge.search(keyword, limit: 20);
    return [
      for (final entry in entries)
        if ((entry['url'] ?? entry['webpage_url'] ?? entry['id']) != null)
          _cardFromEntry(entry),
    ];
  }

  VideoCard _cardFromEntry(Map<String, dynamic> entry) {
    final rawUrl =
        entry['webpage_url']?.toString() ??
        entry['url']?.toString() ??
        entry['id']?.toString() ??
        '';
    final url = rawUrl.startsWith('http')
        ? rawUrl
        : 'https://www.youtube.com/watch?v=$rawUrl';
    final duration = _int(entry['duration']);
    final minutes = duration ~/ 60;
    final seconds = duration % 60;
    return VideoCard(
      sourceKey: sourceKey,
      videoId: url,
      title: entry['title']?.toString() ?? 'YouTube Video',
      coverUrl: _resolveThumbnail(entry),
      aspectRatio: CardAspectRatio.wide,
      author:
          entry['uploader']?.toString() ??
          entry['channel']?.toString() ??
          entry['uploader_id']?.toString(),
      durationText: duration > 0
          ? '${minutes.toString().padLeft(2, '0')}:'
                '${seconds.toString().padLeft(2, '0')}'
          : null,
      payload: {'url': url, 'ytdlp': true},
    );
  }

  static String _resolveThumbnail(Map<String, dynamic> entry) {
    final direct = entry['thumbnail']?.toString().trim() ?? '';
    if (direct.isNotEmpty) {
      return direct.startsWith('//') ? 'https:$direct' : direct;
    }
    final thumbs = entry['thumbnails'];
    if (thumbs is List && thumbs.isNotEmpty) {
      for (final raw in thumbs.reversed) {
        if (raw is Map) {
          final candidate = raw['url']?.toString().trim() ?? '';
          if (candidate.isNotEmpty) {
            return candidate.startsWith('//') ? 'https:$candidate' : candidate;
          }
        }
      }
    }
    final id = entry['id']?.toString().trim() ?? '';
    if (id.isNotEmpty && RegExp(r'^[A-Za-z0-9_-]{8,15}$').hasMatch(id)) {
      return 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
    }
    return '';
  }

  Future<YtDlpPlayback> resolve(String url) async {
    final cached = cache?.read(
      sourceKey: sourceKey,
      videoId: url,
      episodeId: 'playback',
    );
    if (cached != null) {
      try {
        return YtDlpPlayback.fromJson(cached);
      } catch (_) {
        cache?.evict(sourceKey: sourceKey, videoId: url, episodeId: 'playback');
      }
    }
    final json = await bridge.dumpJson(url);
    cache?.write(
      sourceKey: sourceKey,
      videoId: url,
      episodeId: 'playback',
      payload: json,
    );
    return YtDlpPlayback.fromJson(json);
  }

  String buildDashManifest({
    required int durationSeconds,
    required YtDlpStream video,
    required YtDlpStream audio,
    required Uri videoProxyUri,
    required Uri audioProxyUri,
  }) {
    final duration = durationSeconds <= 0 ? 1 : durationSeconds;
    return '''
<?xml version="1.0" encoding="UTF-8"?>
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static"
  mediaPresentationDuration="PT${duration}S" minBufferTime="PT2S"
  profiles="urn:mpeg:dash:profile:isoff-on-demand:2011">
  <Period start="PT0S">
    <AdaptationSet contentType="video" mimeType="video/mp4"
      segmentAlignment="true" startWithSAP="1">
      <Representation id="video" mimeType="video/mp4"
        codecs="${video.codecs}" bandwidth="${video.bandwidth}"
        width="${video.width}" height="${video.height}">
        <BaseURL>$videoProxyUri</BaseURL>
      </Representation>
    </AdaptationSet>
    <AdaptationSet contentType="audio" mimeType="audio/mp4"
      segmentAlignment="true" startWithSAP="1">
      <Representation id="audio" mimeType="audio/mp4"
        codecs="${audio.codecs}" bandwidth="${audio.bandwidth}">
        <BaseURL>$audioProxyUri</BaseURL>
      </Representation>
    </AdaptationSet>
  </Period>
</MPD>
''';
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
