import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/library_repository.dart';
import '../data/scan_models.dart';
import '../media/media_inspector.dart';
import '../media/media_naming.dart';

const videoExtensions = {
  '.mp4',
  '.mkv',
  '.webm',
  '.mov',
  '.m4v',
  '.avi',
  '.ts',
  '.flv',
  '.wmv',
  '.m3u8',
};

const subtitleExtensions = {'.srt', '.ass', '.ssa', '.vtt'};

class ScanProgress {
  const ScanProgress({
    required this.label,
    required this.fraction,
    this.current,
    this.total,
  });

  final String label;
  final double fraction;
  final int? current;
  final int? total;
}

class ScanSummary {
  const ScanSummary({
    required this.totalFiles,
    required this.probedFiles,
    required this.failedProbes,
  });

  final int totalFiles;
  final int probedFiles;
  final int failedProbes;
}

typedef ScanProgressCallback = void Function(ScanProgress progress);

class LibraryScanner {
  LibraryScanner({
    required this.repository,
    required this.inspector,
    required this.thumbnailDirectory,
  });

  final LibraryRepository repository;
  final MediaInspector inspector;
  final String thumbnailDirectory;

  Future<ScanSummary> scanFolder(
    int folderId, {
    ScanProgressCallback? onProgress,
  }) async {
    final folder = await repository.getFolder(folderId);
    if (folder == null) {
      throw StateError('找不到这个媒体文件夹。');
    }
    final directory = Directory(folder.path);
    if (!await directory.exists()) {
      throw StateError('文件夹不存在：${folder.path}');
    }

    onProgress?.call(const ScanProgress(label: '读取文件夹', fraction: 0.02));
    final videoFiles = <File>[];
    final subtitleFiles = <File>[];
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) {
        continue;
      }
      final extension = p.extension(entity.path).toLowerCase();
      if (videoExtensions.contains(extension)) {
        videoFiles.add(entity);
      } else if (subtitleExtensions.contains(extension)) {
        subtitleFiles.add(entity);
      }
    }
    final hlsDirectories = {
      for (final file in videoFiles)
        if (p.extension(file.path).toLowerCase() == '.m3u8')
          p.dirname(file.path),
    };
    videoFiles.removeWhere((file) {
      final directory = p.dirname(file.path);
      return hlsDirectories.contains(directory) &&
          p.extension(file.path).toLowerCase() != '.m3u8';
    });
    videoFiles.sort((a, b) => a.path.compareTo(b.path));

    final scanned = <ScannedVideoFile>[];
    for (final file in videoFiles) {
      final stat = await file.stat();
      final fileName = p.basename(file.path);
      final relativePath = p
          .relative(file.path, from: folder.path)
          .replaceAll(r'\', '/');
      final parsed = parseVideoFileName(fileName);
      final subtitles = matchSubtitles(
        videoFile: file,
        subtitleFiles: subtitleFiles,
      );
      scanned.add(
        ScannedVideoFile(
          filePath: file.path,
          fileName: fileName,
          fileSize: stat.size,
          fileMtime: stat.modified.millisecondsSinceEpoch,
          extension: p.extension(fileName).toLowerCase(),
          groupKey: videoGroupKey(relativePath: relativePath, parsed: parsed),
          groupTitle: parsed.groupTitle,
          relativePath: relativePath,
          title: parsed.episodeTitle,
          kind: parsed.kind,
          seasonNumber: parsed.seasonNumber,
          episodeNumber: parsed.episodeNumber,
          year: parsed.year,
          subtitles: [
            for (final subtitle in subtitles)
              ScannedSubtitle(
                filePath: subtitle.file.path,
                language: subtitle.language,
                label: subtitle.label,
                format: subtitle.format,
              ),
          ],
        ),
      );
    }

    onProgress?.call(
      ScanProgress(
        label: scanned.isEmpty ? '没有找到视频' : '整理片目',
        fraction: 0.08,
        current: 0,
        total: scanned.length,
      ),
    );
    final applied = await repository.applyScanSnapshot(
      folderId: folderId,
      files: scanned,
    );

    var probed = 0;
    var failed = 0;
    final jobs = applied.changedJobs;
    for (var index = 0; index < jobs.length; index++) {
      final job = jobs[index];
      onProgress?.call(
        ScanProgress(
          label: '提取画面 · ${job.fileName}',
          fraction: jobs.isEmpty ? 0.95 : 0.12 + (0.84 * index / jobs.length),
          current: index + 1,
          total: jobs.length,
        ),
      );
      try {
        final inspection = await inspector.inspect(job.filePath);
        String? thumbnailPath;
        final bytes = inspection.thumbnailWebp;
        if (bytes != null && bytes.isNotEmpty) {
          final directory = Directory(thumbnailDirectory);
          await directory.create(recursive: true);
          final thumbnail = File(
            p.join(thumbnailDirectory, 'episode_${job.episodeId}.webp'),
          );
          await thumbnail.writeAsBytes(bytes, flush: true);
          thumbnailPath = thumbnail.path;
        }
        await repository.saveProbeResult(
          job: job,
          durationMs: inspection.durationMs,
          width: inspection.width,
          height: inspection.height,
          videoCodec: inspection.videoCodec,
          audioCodec: inspection.audioCodec,
          container: inspection.container,
          thumbnailPath: thumbnailPath,
        );
        probed++;
      } catch (error) {
        failed++;
        await repository.markProbeFailed(job, error);
      }
    }

    final now = DateTime.now();
    await repository.touchFolderScanned(folderId, now);
    onProgress?.call(
      ScanProgress(
        label: failed == 0 ? '片库已更新' : '片库已更新，$failed 个文件待重试',
        fraction: 1,
        current: jobs.length,
        total: jobs.length,
      ),
    );
    return ScanSummary(
      totalFiles: applied.totalFiles,
      probedFiles: probed,
      failedProbes: failed,
    );
  }
}
