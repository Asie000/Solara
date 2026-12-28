import 'dart:convert';

import '../data/app_database.dart';
import 'download_models.dart';

class DownloadRepository {
  DownloadRepository(this.databases, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SolaraDatabases databases;
  final DateTime Function() _clock;

  List<DownloadTaskRecord> listTasks() {
    final rows = databases.localLibrary.database.select(
      'SELECT * FROM download_tasks ORDER BY updated_at DESC, created_at DESC',
    );
    return [for (final row in rows) _taskFromRow(row)];
  }

  DownloadTaskRecord? getTask(String id) {
    final rows = databases.localLibrary.database.select(
      'SELECT * FROM download_tasks WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : _taskFromRow(rows.single);
  }

  DownloadTaskRecord createTask(DownloadTaskRecord task) {
    final existing = getTask(task.id);
    if (existing != null) {
      return existing;
    }
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.localLibrary.database.execute(
      '''
INSERT INTO download_tasks (
  id, source_key, video_id, episode_id, title, target_path, status,
  total_bytes, downloaded_bytes, total_segments, completed_segments, error,
  created_at, updated_at, completed_at, file_name, cover_url, line_name,
  episode_title, media_kind, source_url, headers_json, metadata_json,
  secondary_url, secondary_headers_json
) VALUES (?, ?, ?, ?, ?, ?, ?, 0, 0, 0, 0, NULL, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      [
        task.id,
        task.sourceKey,
        task.videoId,
        task.episodeId,
        task.title,
        task.targetPath,
        task.status.wireValue,
        timestamp,
        timestamp,
        task.fileName,
        task.coverUrl,
        task.lineName,
        task.episodeTitle,
        task.mediaKind,
        task.sourceUrl,
        jsonEncode(task.headers),
        jsonEncode(task.metadata),
        task.secondaryUrl,
        jsonEncode(task.secondaryHeaders),
      ],
    );
    return getTask(task.id)!;
  }

  void saveTask(DownloadTaskRecord task) {
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.localLibrary.database.execute(
      '''
UPDATE download_tasks
SET
  target_path = ?,
  status = ?,
  total_bytes = ?,
  downloaded_bytes = ?,
  total_segments = ?,
  completed_segments = ?,
  error = ?,
  updated_at = ?,
  completed_at = ?,
  media_kind = ?,
  metadata_json = ?
WHERE id = ?
''',
      [
        task.targetPath,
        task.status.wireValue,
        task.totalBytes,
        task.downloadedBytes,
        task.totalSegments,
        task.completedSegments,
        task.error,
        timestamp,
        task.completedAt?.millisecondsSinceEpoch,
        task.mediaKind,
        jsonEncode(task.metadata),
        task.id,
      ],
    );
  }

  void deleteTask(String id) {
    databases.localLibrary.database.execute(
      'DELETE FROM download_tasks WHERE id = ?',
      [id],
    );
  }

  void replaceSegments(String taskId, List<DownloadSegmentRecord> segments) {
    final db = databases.localLibrary.database;
    final timestamp = _clock().millisecondsSinceEpoch;
    db.execute('BEGIN IMMEDIATE;');
    try {
      db.execute('DELETE FROM download_segments WHERE task_id = ?', [taskId]);
      for (final segment in segments) {
        db.execute(
          '''
INSERT INTO download_segments (
  task_id, segment_index, url, range_start, range_end, temp_path, status,
  bytes_downloaded, checksum, updated_at, headers_json, kind, file_name
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
          [
            taskId,
            segment.segmentIndex,
            segment.url,
            segment.rangeStart,
            segment.rangeEnd,
            segment.tempPath,
            segment.status.wireValue,
            segment.bytesDownloaded,
            segment.checksum,
            timestamp,
            jsonEncode(segment.headers),
            segment.kind,
            segment.fileName,
          ],
        );
      }
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  List<DownloadSegmentRecord> listSegments(String taskId) {
    final rows = databases.localLibrary.database.select(
      '''
SELECT *
FROM download_segments
WHERE task_id = ?
ORDER BY segment_index ASC
''',
      [taskId],
    );
    return [for (final row in rows) _segmentFromRow(row)];
  }

  void saveSegment(DownloadSegmentRecord segment) {
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.localLibrary.database.execute(
      '''
UPDATE download_segments
SET
  status = ?,
  bytes_downloaded = ?,
  checksum = ?,
  updated_at = ?
WHERE task_id = ? AND segment_index = ?
''',
      [
        segment.status.wireValue,
        segment.bytesDownloaded,
        segment.checksum,
        timestamp,
        segment.taskId,
        segment.segmentIndex,
      ],
    );
  }

  int pauseInterruptedTasks() {
    final timestamp = _clock().millisecondsSinceEpoch;
    final db = databases.localLibrary.database;
    final count =
        db
                .select(
                  "SELECT COUNT(*) AS count FROM download_tasks WHERE status = 'running'",
                )
                .single['count']
            as int;
    if (count > 0) {
      db.execute(
        '''
UPDATE download_tasks
SET status = 'paused', error = '应用退出后已暂停', updated_at = ?
WHERE status = 'running'
''',
        [timestamp],
      );
      db.execute(
        "UPDATE download_segments SET status = 'pending', updated_at = ? WHERE status = 'running'",
        [timestamp],
      );
    }
    return count;
  }

  DownloadTaskRecord _taskFromRow(dynamic row) {
    final rawHeaders = row['headers_json'] as String? ?? '{}';
    final rawMetadata = row['metadata_json'] as String? ?? '{}';
    return DownloadTaskRecord(
      id: row['id'] as String,
      sourceKey: row['source_key'] as String,
      videoId: row['video_id'] as String,
      episodeId: row['episode_id'] as String,
      title: row['title'] as String,
      episodeTitle: row['episode_title'] as String? ?? '',
      lineName: row['line_name'] as String? ?? '',
      fileName: row['file_name'] as String? ?? '',
      targetPath: row['target_path'] as String,
      status: DownloadStatus.fromWire(row['status']),
      mediaKind: row['media_kind'] as String? ?? 'http',
      sourceUrl: row['source_url'] as String? ?? '',
      headers: _decodeStringMap(rawHeaders),
      secondaryUrl: row['secondary_url'] as String? ?? '',
      secondaryHeaders: _decodeStringMap(
        row['secondary_headers_json'] as String? ?? '{}',
      ),
      metadata: _decodeMap(rawMetadata),
      totalBytes: row['total_bytes'] as int? ?? 0,
      downloadedBytes: row['downloaded_bytes'] as int? ?? 0,
      totalSegments: row['total_segments'] as int? ?? 0,
      completedSegments: row['completed_segments'] as int? ?? 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
      completedAt: row['completed_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row['completed_at'] as int),
      coverUrl: row['cover_url'] as String?,
      error: row['error'] as String?,
    );
  }

  DownloadSegmentRecord _segmentFromRow(dynamic row) {
    return DownloadSegmentRecord(
      taskId: row['task_id'] as String,
      segmentIndex: row['segment_index'] as int,
      url: row['url'] as String,
      rangeStart: row['range_start'] as int?,
      rangeEnd: row['range_end'] as int?,
      tempPath: row['temp_path'] as String,
      status: DownloadSegmentStatus.fromWire(row['status']),
      bytesDownloaded: row['bytes_downloaded'] as int? ?? 0,
      checksum: row['checksum'] as String?,
      kind: row['kind'] as String? ?? 'segment',
      fileName: row['file_name'] as String? ?? '',
      headers: _decodeStringMap(row['headers_json'] as String? ?? '{}'),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    );
  }

  static Map<String, dynamic> _decodeMap(String value) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      // Ignore malformed metadata and use an empty object.
    }
    return <String, dynamic>{};
  }

  static Map<String, String> _decodeStringMap(String value) {
    return {
      for (final entry in _decodeMap(value).entries)
        entry.key: entry.value.toString(),
    };
  }
}
