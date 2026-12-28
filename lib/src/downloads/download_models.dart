enum DownloadStatus {
  pending('pending'),
  running('running'),
  paused('paused'),
  done('done'),
  failed('failed');

  const DownloadStatus(this.wireValue);

  final String wireValue;

  static DownloadStatus fromWire(Object? value) {
    return DownloadStatus.values.firstWhere(
      (item) => item.wireValue == value,
      orElse: () => DownloadStatus.pending,
    );
  }
}

enum DownloadSegmentStatus {
  pending('pending'),
  running('running'),
  done('done'),
  failed('failed');

  const DownloadSegmentStatus(this.wireValue);

  final String wireValue;

  static DownloadSegmentStatus fromWire(Object? value) {
    return DownloadSegmentStatus.values.firstWhere(
      (item) => item.wireValue == value,
      orElse: () => DownloadSegmentStatus.pending,
    );
  }
}

class DownloadTaskRecord {
  const DownloadTaskRecord({
    required this.id,
    required this.sourceKey,
    required this.videoId,
    required this.episodeId,
    required this.title,
    required this.episodeTitle,
    required this.lineName,
    required this.fileName,
    required this.targetPath,
    required this.status,
    required this.mediaKind,
    required this.sourceUrl,
    required this.headers,
    required this.metadata,
    required this.totalBytes,
    required this.downloadedBytes,
    required this.totalSegments,
    required this.completedSegments,
    required this.createdAt,
    required this.updatedAt,
    this.secondaryUrl = '',
    this.secondaryHeaders = const {},
    this.coverUrl,
    this.error,
    this.completedAt,
  });

  final String id;
  final String sourceKey;
  final String videoId;
  final String episodeId;
  final String title;
  final String episodeTitle;
  final String lineName;
  final String fileName;
  final String targetPath;
  final DownloadStatus status;
  final String mediaKind;
  final String sourceUrl;
  final Map<String, String> headers;
  final String secondaryUrl;
  final Map<String, String> secondaryHeaders;
  final Map<String, dynamic> metadata;
  final int totalBytes;
  final int downloadedBytes;
  final int totalSegments;
  final int completedSegments;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? completedAt;
  final String? coverUrl;
  final String? error;

  double get progress {
    if (status == DownloadStatus.done) {
      return 1;
    }
    if (totalSegments > 0) {
      return (completedSegments / totalSegments).clamp(0.0, 1.0);
    }
    if (totalBytes > 0) {
      return (downloadedBytes / totalBytes).clamp(0.0, 1.0);
    }
    return 0;
  }

  bool get canPause =>
      status == DownloadStatus.pending || status == DownloadStatus.running;
  bool get canResume =>
      status == DownloadStatus.paused || status == DownloadStatus.failed;

  DownloadTaskRecord copyWith({
    String? targetPath,
    String? fileName,
    DownloadStatus? status,
    String? mediaKind,
    Map<String, dynamic>? metadata,
    int? totalBytes,
    int? downloadedBytes,
    int? totalSegments,
    int? completedSegments,
    String? error,
    DateTime? updatedAt,
    DateTime? completedAt,
  }) {
    return DownloadTaskRecord(
      id: id,
      sourceKey: sourceKey,
      videoId: videoId,
      episodeId: episodeId,
      title: title,
      episodeTitle: episodeTitle,
      lineName: lineName,
      fileName: fileName ?? this.fileName,
      targetPath: targetPath ?? this.targetPath,
      status: status ?? this.status,
      mediaKind: mediaKind ?? this.mediaKind,
      sourceUrl: sourceUrl,
      headers: headers,
      secondaryUrl: secondaryUrl,
      secondaryHeaders: secondaryHeaders,
      metadata: metadata ?? this.metadata,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalSegments: totalSegments ?? this.totalSegments,
      completedSegments: completedSegments ?? this.completedSegments,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      completedAt: completedAt ?? this.completedAt,
      coverUrl: coverUrl,
      error: error,
    );
  }
}

class DownloadSegmentRecord {
  const DownloadSegmentRecord({
    required this.taskId,
    required this.segmentIndex,
    required this.url,
    required this.tempPath,
    required this.kind,
    required this.fileName,
    required this.headers,
    required this.status,
    required this.bytesDownloaded,
    required this.updatedAt,
    this.rangeStart,
    this.rangeEnd,
    this.checksum,
  });

  final String taskId;
  final int segmentIndex;
  final String url;
  final int? rangeStart;
  final int? rangeEnd;
  final String tempPath;
  final DownloadSegmentStatus status;
  final int bytesDownloaded;
  final String? checksum;
  final String kind;
  final String fileName;
  final Map<String, String> headers;
  final DateTime updatedAt;

  DownloadSegmentRecord copyWith({
    DownloadSegmentStatus? status,
    int? bytesDownloaded,
    String? checksum,
    DateTime? updatedAt,
  }) {
    return DownloadSegmentRecord(
      taskId: taskId,
      segmentIndex: segmentIndex,
      url: url,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      tempPath: tempPath,
      status: status ?? this.status,
      bytesDownloaded: bytesDownloaded ?? this.bytesDownloaded,
      checksum: checksum ?? this.checksum,
      kind: kind,
      fileName: fileName,
      headers: headers,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class DownloadRequest {
  const DownloadRequest({
    required this.sourceKey,
    required this.videoId,
    required this.episodeId,
    required this.title,
    required this.episodeTitle,
    required this.url,
    required this.fileName,
    this.lineName = '',
    this.coverUrl,
    this.headers = const {},
    this.mediaKind = 'http',
    this.audioUrl = '',
    this.audioHeaders = const {},
  });

  final String sourceKey;
  final String videoId;
  final String episodeId;
  final String title;
  final String episodeTitle;
  final String lineName;
  final String url;
  final String fileName;
  final String? coverUrl;
  final Map<String, String> headers;
  final String mediaKind;
  final String audioUrl;
  final Map<String, String> audioHeaders;
}
