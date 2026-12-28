import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/discovery/discovery_cache.dart';
import 'package:solara/src/discovery/maccms_models.dart';
import 'package:solara/src/discovery/maccms_source.dart';
import 'package:solara/src/discovery/stream_cache.dart';
import 'package:solara/src/downloads/download_models.dart';
import 'package:solara/src/downloads/download_repository.dart';
import 'package:solara/src/plugins/plugin_repository.dart';

void main() {
  test(
    'stream cache expires entries and MacCMS detail reuses cached payload',
    () async {
      final root = Directory.systemTemp.createTempSync('solara-stream-cache-');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      var now = DateTime.utc(2026, 1, 1, 12);
      final cache = StreamCacheStore(databases: databases, clock: () => now);
      cache.write(
        sourceKey: 'source',
        videoId: 'v1',
        episodeId: 'e1',
        payload: const {'url': 'https://example.test/video.mp4'},
      );
      expect(cache.read(sourceKey: 'source', videoId: 'v1', episodeId: 'e1'), {
        'url': 'https://example.test/video.mp4',
      });
      now = now.add(const Duration(minutes: 16));
      expect(
        cache.read(sourceKey: 'source', videoId: 'v1', episodeId: 'e1'),
        isNull,
      );

      var fetchCount = 0;
      Future<Map<String, dynamic>> fetcher(
        Uri uri,
        Map<String, String> headers,
      ) async {
        fetchCount++;
        return {
          'list': [
            {
              'vod_id': 101,
              'vod_name': '缓存详情',
              'vod_pic': 'https://img.test/101.jpg',
              'vod_remarks': '完结',
              'type_name': '电影',
              'vod_play_from': '主线',
              'vod_play_url': '正片\$https://cdn.test/101.m3u8',
            },
          ],
        };
      }

      now = DateTime.utc(2026, 1, 1, 12);
      final source = MacCmsSource.fromConfig(
        const MacCmsSourceConfig(
          sourceKey: 'maccms-cache',
          name: '缓存源',
          baseUrl: 'https://api.test/provide/vod/',
        ),
        fetcher: fetcher,
        cache: cache,
      );
      expect((await source.detail(101))?.title, '缓存详情');
      expect((await source.detail(101))?.title, '缓存详情');
      expect(fetchCount, 1);
      now = now.add(const Duration(minutes: 16));
      await source.detail(101);
      expect(fetchCount, 2);
    },
  );

  test(
    'storage diagnostics include plugin, download and cache tables',
    () async {
      final root = Directory.systemTemp.createTempSync('solara-diagnostics-');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      final library = LibraryRepository(databases);
      await library.registerFolder(path: root.path, name: '测试');
      final pluginRepository = PluginRepository(databases);
      pluginRepository.setKv('source', 'quality', 80);
      pluginRepository.replaceRawCookies(
        'source',
        scopeUri: Uri.parse('https://example.test'),
        domain: 'example.test',
        rawHeader: 'a=1; b=2',
      );
      final now = DateTime(2026);
      final downloadRepository = DownloadRepository(databases);
      downloadRepository.createTask(
        DownloadTaskRecord(
          id: 'dash-task',
          sourceKey: 'source',
          videoId: 'v1',
          episodeId: 'e1',
          title: 'DASH',
          episodeTitle: '正片',
          lineName: '线路',
          fileName: 'video.mp4',
          targetPath: p.join(root.path, 'video.mp4'),
          status: DownloadStatus.pending,
          mediaKind: 'dash',
          sourceUrl: 'https://example.test/video',
          headers: const {},
          metadata: const {},
          totalBytes: 0,
          downloadedBytes: 0,
          totalSegments: 0,
          completedSegments: 0,
          createdAt: now,
          updatedAt: now,
          secondaryUrl: 'https://example.test/audio',
          secondaryHeaders: const {},
        ),
      );
      downloadRepository.replaceSegments('dash-task', [
        DownloadSegmentRecord(
          taskId: 'dash-task',
          segmentIndex: 0,
          url: 'https://example.test/video',
          tempPath: p.join(root.path, 'video.part'),
          kind: 'segment',
          fileName: 'video.part',
          headers: const {},
          status: DownloadSegmentStatus.pending,
          bytesDownloaded: 0,
          updatedAt: now,
        ),
      ]);
      DiscoveryCacheStore(databases: databases)
          .writeFeed('test', {'items': <Object>[], 'hasMore': false});

      final diagnostics = await library.getDiagnostics();
      final user = diagnostics.firstWhere(
        (item) => item.fileName == 'user_data.db',
      );
      final local = diagnostics.firstWhere(
        (item) => item.fileName == 'local_library.db',
      );
      final cache = diagnostics.firstWhere(
        (item) => item.fileName == 'cache.db',
      );
      expect(user.rowCount, greaterThanOrEqualTo(4));
      expect(local.rowCount, greaterThanOrEqualTo(2));
      expect(cache.rowCount, 1);
    },
  );
}
