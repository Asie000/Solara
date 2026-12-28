class FolderRecord {
  const FolderRecord({
    required this.id,
    required this.path,
    required this.name,
    required this.isDemo,
    required this.addedAt,
    required this.updatedAt,
    this.lastScannedAt,
    this.videoCount = 0,
  });

  final int id;
  final String path;
  final String name;
  final bool isDemo;
  final DateTime addedAt;
  final DateTime updatedAt;
  final DateTime? lastScannedAt;
  final int videoCount;

  bool get neverScanned => lastScannedAt == null;
}

class LibraryVideo {
  const LibraryVideo({
    required this.id,
    required this.folderId,
    required this.groupKey,
    required this.title,
    required this.originalTitle,
    required this.kind,
    required this.relativePath,
    required this.createdAt,
    required this.updatedAt,
    this.year,
    this.coverPath,
    this.episodeCount = 0,
    this.primaryEpisodeId,
    this.primaryFilePath,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.container = '',
  });

  final int id;
  final int folderId;
  final String groupKey;
  final String title;
  final String originalTitle;
  final String kind;
  final String relativePath;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int? year;
  final String? coverPath;
  final int episodeCount;
  final int? primaryEpisodeId;
  final String? primaryFilePath;
  final int durationMs;
  final int width;
  final int height;
  final String container;

  bool get isSeries => kind == 'series' && episodeCount > 1;
}

class LocalEpisode {
  const LocalEpisode({
    required this.id,
    required this.videoId,
    required this.filePath,
    required this.fileName,
    required this.fileSize,
    required this.fileMtime,
    required this.extension,
    required this.title,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.videoCodec,
    required this.audioCodec,
    required this.container,
    required this.probeStatus,
    required this.createdAt,
    required this.updatedAt,
    this.thumbnailPath,
    this.probeError,
    this.probedAt,
  });

  final int id;
  final int videoId;
  final String filePath;
  final String fileName;
  final int fileSize;
  final int fileMtime;
  final String extension;
  final String title;
  final int seasonNumber;
  final int episodeNumber;
  final int durationMs;
  final int width;
  final int height;
  final String videoCodec;
  final String audioCodec;
  final String container;
  final String? thumbnailPath;
  final String probeStatus;
  final String? probeError;
  final DateTime? probedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class LocalSubtitle {
  const LocalSubtitle({
    required this.id,
    required this.episodeId,
    required this.filePath,
    required this.language,
    required this.label,
    required this.format,
    required this.isExternal,
  });

  final int id;
  final int episodeId;
  final String filePath;
  final String language;
  final String label;
  final String format;
  final bool isExternal;
}

class WatchRecord {
  const WatchRecord({
    required this.id,
    required this.videoKey,
    required this.sourceKey,
    required this.episodeId,
    required this.title,
    required this.episodeTitle,
    required this.lastLineName,
    required this.positionMs,
    required this.durationMs,
    required this.watchedAt,
    required this.updatedAt,
    this.videoId,
    this.coverPath,
  });

  final int id;
  final String videoKey;
  final int? videoId;
  final String sourceKey;
  final String episodeId;
  final String title;
  final String episodeTitle;
  final String? coverPath;
  final String lastLineName;
  final int positionMs;
  final int durationMs;
  final DateTime watchedAt;
  final DateTime updatedAt;

  double get progress {
    if (durationMs <= 0) {
      return 0;
    }
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  bool get isCompleted => durationMs > 0 && progress >= 0.96;
  bool get canResume => !isCompleted && positionMs > 0;

  String? get remoteVideoKey {
    if (sourceKey == 'local') {
      return null;
    }
    final prefix = '$sourceKey:';
    final suffix = ':$episodeId';
    if (!videoKey.startsWith(prefix) ||
        !videoKey.endsWith(suffix) ||
        videoKey.length <= prefix.length + suffix.length) {
      return null;
    }
    return videoKey.substring(prefix.length, videoKey.length - suffix.length);
  }
}

class HistoryEntry {
  const HistoryEntry({required this.record, this.video, this.episode});

  final WatchRecord record;
  final LibraryVideo? video;
  final LocalEpisode? episode;

  bool get isPlayable => episode != null && episode!.filePath.isNotEmpty;
}

class DatabaseDiagnostic {
  const DatabaseDiagnostic({
    required this.fileName,
    required this.schemaVersion,
    required this.rowCount,
    required this.sizeBytes,
  });

  final String fileName;
  final int schemaVersion;
  final int rowCount;
  final int sizeBytes;
}
