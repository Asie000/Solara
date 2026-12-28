import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/data/scan_models.dart';
import 'package:solara/src/services/progress_recorder.dart';

void main() {
  test('writes progress periodically and on stop', () async {
    final directory = Directory.systemTemp.createTempSync(
      'solara-progress-test-',
    );
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    final databases = SolaraDatabases.open(directory.path);
    addTearDown(databases.dispose);
    final repository = LibraryRepository(databases);
    final folderId = await repository.registerFolder(
      path: directory.path,
      name: '测试',
    );
    await repository.applyScanSnapshot(
      folderId: folderId,
      files: const [
        ScannedVideoFile(
          filePath: 'C:/media/film.mp4',
          fileName: 'film.mp4',
          fileSize: 100,
          fileMtime: 1,
          extension: '.mp4',
          groupKey: 'file:film.mp4',
          groupTitle: 'Film',
          relativePath: 'film.mp4',
          title: 'Film',
          kind: 'standalone',
          seasonNumber: 1,
          episodeNumber: 1,
          subtitles: [],
        ),
      ],
    );
    final video = (await repository.getVideos()).single;
    final episode = (await repository.getEpisodes(video.id)).single;

    final recorder = ProgressRecorder(
      repository: repository,
      video: video,
      episode: episode,
      interval: const Duration(milliseconds: 25),
    )..start();
    recorder.report(
      const Duration(milliseconds: 1200),
      const Duration(milliseconds: 10000),
    );
    await Future<void>.delayed(const Duration(milliseconds: 70));

    final firstSave = await repository.getProgress(
      videoId: video.id,
      episodeId: episode.id,
    );
    expect(firstSave?.positionMs, 1200);
    expect(firstSave?.durationMs, 10000);
    expect(firstSave?.lastLineName, 'local');

    recorder.report(
      const Duration(milliseconds: 4600),
      const Duration(milliseconds: 10000),
    );
    await recorder.stop();
    final stoppedSave = await repository.getProgress(
      videoId: video.id,
      episodeId: episode.id,
    );
    expect(stoppedSave?.positionMs, 4600);

    final history = await repository.getHistory();
    expect(history, hasLength(1));
    expect(history.single.record.positionMs, 4600);
    expect(history.single.episode?.filePath, 'C:/media/film.mp4');

    final database = p.join(directory.path, 'user_data.db');
    expect(File(database).existsSync(), isTrue);
  });
}
