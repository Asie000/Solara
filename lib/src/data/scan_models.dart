class ScannedSubtitle {
  const ScannedSubtitle({
    required this.filePath,
    required this.language,
    required this.label,
    required this.format,
  });

  final String filePath;
  final String language;
  final String label;
  final String format;
}

class ScannedVideoFile {
  const ScannedVideoFile({
    required this.filePath,
    required this.fileName,
    required this.fileSize,
    required this.fileMtime,
    required this.extension,
    required this.groupKey,
    required this.groupTitle,
    required this.relativePath,
    required this.title,
    required this.kind,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.subtitles,
    this.year,
  });

  final String filePath;
  final String fileName;
  final int fileSize;
  final int fileMtime;
  final String extension;
  final String groupKey;
  final String groupTitle;
  final String relativePath;
  final String title;
  final String kind;
  final int seasonNumber;
  final int episodeNumber;
  final int? year;
  final List<ScannedSubtitle> subtitles;
}

class EpisodeProbeJob {
  const EpisodeProbeJob({
    required this.episodeId,
    required this.videoId,
    required this.filePath,
    required this.fileName,
  });

  final int episodeId;
  final int videoId;
  final String filePath;
  final String fileName;
}

class ScanApplyResult {
  const ScanApplyResult({required this.totalFiles, required this.changedJobs});

  final int totalFiles;
  final List<EpisodeProbeJob> changedJobs;
}
