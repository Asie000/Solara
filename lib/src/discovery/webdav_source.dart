import 'remote_directory_source.dart';
import 'remote_file_models.dart';
import 'stream_cache.dart';
import 'webdav_client.dart';

class WebDavSource extends RemoteDirectoryDiscoverySource {
  WebDavSource({
    required WebDavSourceConfig config,
    WebDavClient? client,
    this.cache,
  }) : config = config.copyWith(
         baseUrl: config.baseUrl.trim(),
         rootPath: normalizeRemotePath(config.rootPath),
       ),
       client = client ?? WebDavClient(config: config);

  @override
  final WebDavSourceConfig config;
  final WebDavClient client;
  final StreamCacheStore? cache;

  @override
  Future<RemoteFilePage> listDirectory({
    String path = '/',
    int page = 1,
  }) async {
    final entries = await client.list(path);
    return RemoteFilePage(entries: entries, total: entries.length);
  }

  @override
  Future<RemoteStreamInfo> resolveStream(RemoteFileEntry entry) async {
    final cached = cache?.read(
      sourceKey: sourceKey,
      videoId: entry.path,
      episodeId: 'stream',
    );
    if (cached != null) {
      try {
        return RemoteStreamInfo.fromJson(cached);
      } catch (_) {
        cache?.evict(
          sourceKey: sourceKey,
          videoId: entry.path,
          episodeId: 'stream',
        );
      }
    }
    final lower = entry.name.toLowerCase();
    final isHls = lower.endsWith('.m3u8') || lower.endsWith('.m3u');
    final stream = RemoteStreamInfo(
      uri: client.uriForPath(entry.path),
      headers: client.playbackHeaders,
      fileName: entry.name,
      isHls: isHls,
      mimeType: entry.contentType,
      size: entry.size,
    );
    cache?.write(
      sourceKey: sourceKey,
      videoId: entry.path,
      episodeId: 'stream',
      payload: stream.toJson(),
    );
    return stream;
  }

  void close() {
    client.close();
  }
}
