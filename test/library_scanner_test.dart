import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/services/library_scanner.dart';

import 'support/fakes.dart';

void main() {
  test(
    'scans incrementally, groups episodes, mounts subtitles and soft deletes',
    () async {
      final root = Directory.systemTemp.createTempSync('solara-scan-test-');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final media = Directory(p.join(root.path, 'media'))..createSync();
      final databases = SolaraDatabases.open(p.join(root.path, 'data'));
      addTearDown(databases.dispose);
      final repository = LibraryRepository(databases);
      final inspector = FakeMediaInspector();
      final scanner = LibraryScanner(
        repository: repository,
        inspector: inspector,
        thumbnailDirectory: p.join(root.path, 'data', 'thumbnails'),
      );

      File(p.join(media.path, 'Series.S01E01.mp4')).writeAsBytesSync([1, 2, 3]);
      File(p.join(media.path, 'Series.S01E02.mkv')).writeAsBytesSync([4, 5, 6]);
      File(p.join(media.path, 'Series.S01E01.zh.ass'))
          .writeAsStringSync('[Script Info]');
      File(p.join(media.path, 'Standalone.2024.1080p.mp4'))
          .writeAsBytesSync([7, 8]);
      final folderId = await repository.registerFolder(
        path: media.path,
        name: '测试媒体',
      );

      final first = await scanner.scanFolder(folderId);
      expect(first.totalFiles, 3);
      expect(first.probedFiles, 3);
      expect(first.failedProbes, 0);
      expect(inspector.calls, 3);

      final videos = await repository.getVideos(sort: LibrarySort.title);
      expect(videos, hasLength(2));
      final series = videos.firstWhere((video) => video.title == 'Series');
      final standalone = videos.firstWhere(
        (video) => video.title == 'Standalone',
      );
      expect(series.episodeCount, 2);
      expect(series.coverPath, isNotNull);
      expect(File(series.coverPath!).existsSync(), isTrue);
      expect(File(series.coverPath!).lengthSync(), 8);
      expect(standalone.year, 2024);
      expect(standalone.width, 1280);
      expect(standalone.durationMs, 10000);

      final episodes = await repository.getEpisodes(series.id);
      expect(episodes, hasLength(2));
      final subtitles = await repository.getSubtitles(episodes.first.id);
      expect(subtitles, hasLength(1));
      expect(subtitles.single.label, '简体中文');
      expect(subtitles.single.format, 'ass');

      final second = await scanner.scanFolder(folderId);
      expect(second.totalFiles, 3);
      expect(second.probedFiles, 0);
      expect(inspector.calls, 3);

      File(p.join(media.path, 'Series.S01E02.mkv'))
          .writeAsBytesSync([9, 8, 7, 6]);
      final third = await scanner.scanFolder(folderId);
      expect(third.probedFiles, 1);
      expect(inspector.calls, 4);

      expect(await repository.getVideos(query: 'Series'), hasLength(1));
      expect(await repository.getVideos(query: 'Se'), hasLength(1));

      File(p.join(media.path, 'Standalone.2024.1080p.mp4')).deleteSync();
      final fourth = await scanner.scanFolder(folderId);
      expect(fourth.totalFiles, 2);
      final afterDelete = await repository.getVideos(sort: LibrarySort.title);
      expect(afterDelete, hasLength(1));
      expect(afterDelete.single.title, 'Series');
      expect(await repository.getVideos(query: 'Standalone'), isEmpty);

      final storedFolder = await repository.getFolder(folderId);
      expect(storedFolder?.lastScannedAt, isNotNull);
    },
  );
}
