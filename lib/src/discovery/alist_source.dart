import 'alist_client.dart';
import 'remote_directory_source.dart';
import 'remote_file_models.dart';
import 'stream_cache.dart';

class AlistSource extends RemoteDirectoryDiscoverySource {
  AlistSource({
    required AlistSourceConfig config,
    AlistClient? client,
    this.cache,
  }) : config = config.copyWith(
         baseUrl: config.baseUrl.trim(),
         rootPath: normalizeRemotePath(config.rootPath),
       ),
       client = client ?? AlistClient(config: config);

  @override
  final AlistSourceConfig config;
  final AlistClient client;
  final StreamCacheStore? cache;

  @override
  Future<RemoteFilePage> listDirectory({String path = '/', int page = 1}) {
    return client.list(path: path, page: page);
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
    final stream = await client.resolveStream(entry);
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
