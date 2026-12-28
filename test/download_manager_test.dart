import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/downloads/download_manager.dart';
import 'package:solara/src/downloads/download_models.dart';
import 'package:solara/src/downloads/download_repository.dart';
import 'package:solara/src/services/library_scanner.dart';

import 'support/fakes.dart';

void main() {
  test(
    'HTTP download pauses, resumes with Range and enters local library',
    () async {
      final root = Directory.systemTemp.createTempSync('solara-download-http-');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final bytes = Uint8List.fromList(
        List<int>.generate(512 * 1024, (index) => index & 0xff),
      );
      final ranges = <String?>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        final response = request.response;
        response.headers.set('accept-ranges', 'bytes');
        response.headers.contentType = ContentType('video', 'mp4');
        var start = 0;
        if (range != null && range.startsWith('bytes=')) {
          start = int.parse(range.substring(6).split('-').first);
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            'content-range',
            'bytes $start-${bytes.length - 1}/${bytes.length}',
          );
        }
        response.contentLength = bytes.length - start;
        const chunkSize = 16 * 1024;
        for (var offset = start; offset < bytes.length; offset += chunkSize) {
          final end = (offset + chunkSize).clamp(0, bytes.length);
          response.add(bytes.sublist(offset, end));
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 18));
        }
        await response.close();
      });

      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      final library = LibraryRepository(databases);
      final scanner = LibraryScanner(
        repository: library,
        inspector: FakeMediaInspector(),
        thumbnailDirectory: p.join(root.path, 'thumbs'),
      );
      final downloadsDirectory = p.join(root.path, 'downloads');
      final manager = DownloadManager(
        repository: DownloadRepository(databases),
        library: library,
        scanner: scanner,
        directory: downloadsDirectory,
        maxActiveTasks: 1,
        maxSegmentConcurrency: 2,
      );
      addTearDown(manager.dispose);
      await manager.initialize();

      final url = 'http://${server.address.address}:${server.port}/video.mp4';
      final task = await manager.enqueue(
        DownloadRequest(
          sourceKey: 'test-source',
          videoId: 'v1',
          episodeId: 'e1',
          title: '断点续传测试',
          episodeTitle: '第一集',
          lineName: '主线路',
          url: url,
          fileName: 'episode.mp4',
          headers: const {'Referer': 'https://example.test/'},
        ),
      );
      await _waitFor(
        () => (manager.taskById(task.id)?.downloadedBytes ?? 0) > 32 * 1024,
      );
      manager.pause(task.id);
      await _waitFor(
        () => manager.taskById(task.id)?.status == DownloadStatus.paused,
      );
      final paused = manager.taskById(task.id)!;
      expect(paused.canResume, isTrue);
      expect(File('${paused.targetPath}.part').existsSync(), isTrue);

      await manager.resume(task.id);
      await _waitFor(
        () => manager.taskById(task.id)?.status == DownloadStatus.done,
        timeout: const Duration(seconds: 12),
      );
      final completed = manager.taskById(task.id)!;
      expect(File(completed.targetPath).readAsBytesSync(), bytes);
      expect(completed.totalBytes, bytes.length);
      expect(ranges.first, isNull);
      expect(
        ranges
            .skip(1)
            .any((range) => range != null && range.startsWith('bytes=')),
        isTrue,
      );

      final videos = await library.getVideos(query: '断点续传测试');
      expect(videos, hasLength(1));
      final episodes = await library.getEpisodes(videos.single.id);
      expect(episodes.single.filePath, completed.targetPath);
      expect(episodes.single.durationMs, 10000);
    },
  );

  test(
    'HLS download stores keys, maps and segments and rewrites local playlist',
    () async {
      final root = Directory.systemTemp.createTempSync('solara-download-hls-');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seenReferers = <String?>[];
      server.listen((request) async {
        seenReferers.add(request.headers.value('referer'));
        final response = request.response;
        final base = 'http://${server.address.address}:${server.port}';
        switch (request.uri.path) {
          case '/master.m3u8':
            response.headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            );
            response.write(
              '#EXTM3U\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=300000\nlow.m3u8\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=1200000\nhigh/media.m3u8\n',
            );
          case '/high/media.m3u8':
            response.headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            );
            response.write(
              '#EXTM3U\n'
              '#EXT-X-VERSION:7\n'
              '#EXT-X-TARGETDURATION:4\n'
              '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
              '#EXT-X-MAP:URI="init.mp4"\n'
              '#EXTINF:4,\n'
              'seg-0.ts\n'
              '#EXTINF:4,\n'
              '/high/seg-1.ts\n'
              '#EXTINF:4,\n'
              '$base/high/seg-2.ts\n'
              '#EXT-X-ENDLIST',
            );
          case '/high/key.bin':
            response.add([
              1,
              2,
              3,
              4,
              5,
              6,
              7,
              8,
              9,
              10,
              11,
              12,
              13,
              14,
              15,
              16,
            ]);
          case '/high/init.mp4':
            response.add([40, 41, 42, 43]);
          case '/high/seg-0.ts':
            response.add([10, 11, 12]);
          case '/high/seg-1.ts':
            response.add([20, 21, 22]);
          case '/high/seg-2.ts':
            response.add([30, 31, 32]);
          default:
            response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      final library = LibraryRepository(databases);
      final scanner = LibraryScanner(
        repository: library,
        inspector: FakeMediaInspector(),
        thumbnailDirectory: p.join(root.path, 'thumbs'),
      );
      final downloadsDirectory = p.join(root.path, 'downloads');
      final manager = DownloadManager(
        repository: DownloadRepository(databases),
        library: library,
        scanner: scanner,
        directory: downloadsDirectory,
      );
      addTearDown(manager.dispose);
      await manager.initialize();

      final task = await manager.enqueue(
        DownloadRequest(
          sourceKey: 'hls-source',
          videoId: 'v2',
          episodeId: 'e2',
          title: 'HLS 测试',
          episodeTitle: '加密分片',
          lineName: 'HLS',
          url: 'http://${server.address.address}:${server.port}/master.m3u8',
          fileName: 'hls.m3u8',
          headers: const {'Referer': 'https://hls.example.test/'},
          mediaKind: 'hls',
        ),
      );
      await _waitFor(
        () => manager.taskById(task.id)?.status == DownloadStatus.done,
        timeout: const Duration(seconds: 15),
      );
      final completed = manager.taskById(task.id)!;
      expect(completed.totalSegments, 5);
      expect(completed.completedSegments, 5);
      expect(p.extension(completed.targetPath), '.m3u8');
      expect(p.basename(completed.targetPath), contains('HLS 测试'));
      final playlist = File(completed.targetPath).readAsStringSync();
      expect(playlist, contains('URI="key_000.bin"'));
      expect(playlist, contains('URI="map_000.mp4"'));
      expect(playlist, contains('seg_00000.ts'));
      expect(playlist, contains('seg_00001.ts'));
      expect(playlist, contains('seg_00002.ts'));
      final workDirectory = p.dirname(completed.targetPath);
      expect(
        File(p.join(workDirectory, 'key_000.bin')).readAsBytesSync(),
        hasLength(16),
      );
      expect(File(p.join(workDirectory, 'map_000.mp4')).existsSync(), isTrue);
      expect(seenReferers, everyElement('https://hls.example.test/'));

      final videos = await library.getVideos(query: 'HLS');
      expect(videos, hasLength(1));
      final episodes = await library.getEpisodes(videos.single.id);
      expect(episodes, hasLength(1));
      expect(
        p.basename(episodes.single.filePath),
        p.basename(completed.targetPath),
      );
    },
  );

  test(
    'DASH download fetches separate video/audio streams and merges them',
    () async {
      final root = Directory.systemTemp.createTempSync('solara-download-dash-');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final seenHeaders = <String, String?>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        seenHeaders[request.uri.path] = request.headers.value('referer');
        if (request.uri.path == '/video.m4s') {
          request.response.add([1, 2, 3, 4]);
        } else if (request.uri.path == '/audio.m4s') {
          request.response.add([5, 6, 7, 8]);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });

      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      final library = LibraryRepository(databases);
      final scanner = LibraryScanner(
        repository: library,
        inspector: FakeMediaInspector(),
        thumbnailDirectory: p.join(root.path, 'thumbs'),
      );
      Future<void> merge({
        required String videoPath,
        required String audioPath,
        required String outputPath,
      }) async {
        final video = File(videoPath).readAsBytesSync();
        final audio = File(audioPath).readAsBytesSync();
        File(outputPath).writeAsBytesSync([...video, ...audio]);
      }

      final manager = DownloadManager(
        repository: DownloadRepository(databases),
        library: library,
        scanner: scanner,
        directory: p.join(root.path, 'downloads'),
        dashMerger: merge,
      );
      addTearDown(manager.dispose);
      await manager.initialize();

      final base = 'http://${server.address.address}:${server.port}';
      final task = await manager.enqueue(
        DownloadRequest(
          sourceKey: 'dash-source',
          videoId: 'dash-video',
          episodeId: 'dash-episode',
          title: 'DASH 合并测试',
          episodeTitle: '正片',
          lineName: 'DASH 1080P',
          url: '$base/video.m4s',
          audioUrl: '$base/audio.m4s',
          fileName: 'dash.mp4',
          headers: const {'Referer': 'https://video.example.test/'},
          audioHeaders: const {'Referer': 'https://audio.example.test/'},
          mediaKind: 'dash',
        ),
      );
      await _waitFor(
        () => manager.taskById(task.id)?.status == DownloadStatus.done,
      );
      final completed = manager.taskById(task.id)!;
      expect(completed.mediaKind, 'dash');
      expect(completed.completedSegments, 2);
      expect(File(completed.targetPath).readAsBytesSync(), [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
      ]);
      expect(p.extension(completed.targetPath), '.mp4');
      expect(
        Directory(p.setExtension(completed.targetPath, '.dash')).existsSync(),
        isFalse,
      );
      expect(seenHeaders['/video.m4s'], 'https://video.example.test/');
      expect(seenHeaders['/audio.m4s'], 'https://audio.example.test/');

      final videos = await library.getVideos(query: 'DASH');
      expect(videos, hasLength(1));
      final episodes = await library.getEpisodes(videos.single.id);
      expect(episodes.single.filePath, completed.targetPath);
    },
  );
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition was not reached before timeout.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
