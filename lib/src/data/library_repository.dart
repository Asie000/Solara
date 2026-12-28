import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'app_database.dart';
import 'models.dart';
import 'scan_models.dart';

enum LibrarySort {
  recentlyUpdated('最近更新'),
  title('按名称'),
  recentlyAdded('最近加入');

  const LibrarySort(this.label);

  final String label;
}

class LibraryRepository {
  LibraryRepository(this.databases);

  final SolaraDatabases databases;

  static const _videoSelect = '''
SELECT
  v.*,
  (
    SELECT COUNT(*)
    FROM local_episodes ec
    WHERE ec.video_id = v.id AND ec.deleted_at IS NULL
  ) AS episode_count,
  e.id AS primary_episode_id,
  e.file_path AS primary_file_path,
  e.duration_ms AS primary_duration_ms,
  e.width AS primary_width,
  e.height AS primary_height,
  e.container AS primary_container
FROM local_videos v
LEFT JOIN local_episodes e ON e.id = (
  SELECT e2.id
  FROM local_episodes e2
  WHERE e2.video_id = v.id AND e2.deleted_at IS NULL
  ORDER BY e2.season_number ASC, e2.episode_number ASC, e2.id ASC
  LIMIT 1
)
''';

  Future<int> registerFolder({
    required String path,
    required String name,
    bool isDemo = false,
    DateTime? now,
  }) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final db = databases.userData.database;
    db.execute(
      '''
INSERT INTO folders (
  path, name, is_demo, added_at, updated_at, deleted_at
) VALUES (?, ?, ?, ?, ?, NULL)
ON CONFLICT(path) DO UPDATE SET
  name = excluded.name,
  is_demo = excluded.is_demo,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
      [path, name, isDemo ? 1 : 0, timestamp, timestamp],
    );
    return db.select('SELECT id FROM folders WHERE path = ?', [
          path,
        ]).single['id']
        as int;
  }

  Future<List<FolderRecord>> listFolders() async {
    final rows = databases.userData.database.select(
      'SELECT * FROM folders WHERE deleted_at IS NULL ORDER BY updated_at DESC',
    );
    final counts = <int, int>{};
    for (final row in databases.localLibrary.database.select('''
SELECT folder_id, COUNT(*) AS count
FROM local_videos
WHERE deleted_at IS NULL
GROUP BY folder_id
''')) {
      counts[row['folder_id'] as int] = row['count'] as int;
    }
    return [
      for (final row in rows)
        FolderRecord(
          id: row['id'] as int,
          path: row['path'] as String,
          name: row['name'] as String,
          isDemo: (row['is_demo'] as int? ?? 0) == 1,
          addedAt: _dateTime(row['added_at']),
          lastScannedAt: _nullableDateTime(row['last_scanned_at']),
          updatedAt: _dateTime(row['updated_at']),
          videoCount: counts[row['id'] as int] ?? 0,
        ),
    ];
  }

  Future<FolderRecord?> getFolder(int id) async {
    final rows = databases.userData.database.select(
      'SELECT * FROM folders WHERE id = ? AND deleted_at IS NULL',
      [id],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.single;
    final count =
        databases.localLibrary.database.select(
              'SELECT COUNT(*) AS count FROM local_videos WHERE folder_id = ? AND deleted_at IS NULL',
              [id],
            ).single['count']
            as int;
    return FolderRecord(
      id: row['id'] as int,
      path: row['path'] as String,
      name: row['name'] as String,
      isDemo: (row['is_demo'] as int? ?? 0) == 1,
      addedAt: _dateTime(row['added_at']),
      lastScannedAt: _nullableDateTime(row['last_scanned_at']),
      updatedAt: _dateTime(row['updated_at']),
      videoCount: count,
    );
  }

  Future<void> touchFolderScanned(int folderId, DateTime scannedAt) async {
    final timestamp = scannedAt.millisecondsSinceEpoch;
    databases.userData.database.execute(
      '''
UPDATE folders
SET last_scanned_at = ?, updated_at = ?
WHERE id = ? AND deleted_at IS NULL
''',
      [timestamp, timestamp, folderId],
    );
  }

  Future<void> removeFolder(int folderId, {DateTime? now}) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final local = databases.localLibrary.database;
    local.execute('BEGIN IMMEDIATE;');
    try {
      local.execute(
        '''
UPDATE local_episodes
SET deleted_at = ?, updated_at = ?
WHERE deleted_at IS NULL
  AND video_id IN (
    SELECT id FROM local_videos WHERE folder_id = ? AND deleted_at IS NULL
  )
''',
        [timestamp, timestamp, folderId],
      );
      local.execute(
        '''
UPDATE local_videos
SET deleted_at = ?, updated_at = ?
WHERE folder_id = ? AND deleted_at IS NULL
''',
        [timestamp, timestamp, folderId],
      );
      local.execute('COMMIT;');
    } catch (_) {
      local.execute('ROLLBACK;');
      rethrow;
    }
    databases.userData.database.execute(
      'UPDATE folders SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [timestamp, timestamp, folderId],
    );
  }

  Future<List<LibraryVideo>> getVideos({
    String query = '',
    int? folderId,
    LibrarySort sort = LibrarySort.recentlyUpdated,
  }) async {
    final trimmed = query.trim();
    final where = <String>['v.deleted_at IS NULL'];
    final parameters = <Object?>[];
    if (folderId != null) {
      where.add('v.folder_id = ?');
      parameters.add(folderId);
    }
    if (trimmed.isNotEmpty) {
      if (trimmed.runes.length >= 3) {
        final terms = trimmed
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .map((part) => '"${part.replaceAll('"', '""')}"')
            .join(' AND ');
        where.add(
          'v.id IN (SELECT rowid FROM local_videos_fts WHERE local_videos_fts MATCH ?)',
        );
        parameters.add(terms);
      } else {
        final like = '%${_escapeLike(trimmed)}%';
        where.add(
          "(v.title LIKE ? ESCAPE '\\' OR v.original_title LIKE ? ESCAPE '\\')",
        );
        parameters
          ..add(like)
          ..add(like);
      }
    }

    final orderBy = switch (sort) {
      LibrarySort.recentlyUpdated =>
        'v.updated_at DESC, v.title COLLATE NOCASE ASC',
      LibrarySort.title => 'v.title COLLATE NOCASE ASC',
      LibrarySort.recentlyAdded =>
        'v.created_at DESC, v.title COLLATE NOCASE ASC',
    };
    final rows = databases.localLibrary.database.select(
      '$_videoSelect WHERE ${where.join(' AND ')} ORDER BY $orderBy',
      parameters,
    );
    return [for (final row in rows) _videoFromRow(row)];
  }

  Future<LibraryVideo?> getVideo(int id) async {
    final rows = databases.localLibrary.database.select(
      '$_videoSelect WHERE v.id = ? AND v.deleted_at IS NULL',
      [id],
    );
    return rows.isEmpty ? null : _videoFromRow(rows.single);
  }

  Future<List<LocalEpisode>> getEpisodes(int videoId) async {
    final rows = databases.localLibrary.database.select(
      '''
SELECT *
FROM local_episodes
WHERE video_id = ? AND deleted_at IS NULL
ORDER BY season_number ASC, episode_number ASC, id ASC
''',
      [videoId],
    );
    return [for (final row in rows) _episodeFromRow(row)];
  }

  Future<LocalEpisode?> getEpisode(int id) async {
    final rows = databases.localLibrary.database.select(
      'SELECT * FROM local_episodes WHERE id = ? AND deleted_at IS NULL',
      [id],
    );
    return rows.isEmpty ? null : _episodeFromRow(rows.single);
  }

  Future<({LibraryVideo video, LocalEpisode episode})?> findLocalFile(
    String filePath,
  ) async {
    final rows = databases.localLibrary.database.select(
      '''
SELECT video_id, id
FROM local_episodes
WHERE file_path = ? AND deleted_at IS NULL
''',
      [filePath],
    );
    if (rows.isEmpty) {
      return null;
    }
    final video = await getVideo(rows.single['video_id'] as int);
    final episode = await getEpisode(rows.single['id'] as int);
    if (video == null || episode == null) {
      return null;
    }
    return (video: video, episode: episode);
  }

  Future<List<LocalSubtitle>> getSubtitles(int episodeId) async {
    final rows = databases.localLibrary.database.select(
      '''
SELECT *
FROM local_subtitles
WHERE episode_id = ? AND deleted_at IS NULL
ORDER BY label COLLATE NOCASE ASC
''',
      [episodeId],
    );
    return [
      for (final row in rows)
        LocalSubtitle(
          id: row['id'] as int,
          episodeId: row['episode_id'] as int,
          filePath: row['file_path'] as String,
          language: row['language'] as String,
          label: row['label'] as String,
          format: row['format'] as String,
          isExternal: (row['is_external'] as int? ?? 1) == 1,
        ),
    ];
  }

  Future<ScanApplyResult> applyScanSnapshot({
    required int folderId,
    required List<ScannedVideoFile> files,
    DateTime? now,
  }) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final db = databases.localLibrary.database;
    final jobs = <EpisodeProbeJob>[];
    final seenPaths = <String>{};

    db.execute('BEGIN IMMEDIATE;');
    try {
      for (final file in files) {
        seenPaths.add(file.filePath);
        final video = _getOrCreateVideo(
          db,
          folderId: folderId,
          file: file,
          timestamp: timestamp,
        );
        final existingRows = db.select(
          '''
SELECT id, video_id, file_size, file_mtime, deleted_at, probe_status
FROM local_episodes
WHERE file_path = ?
''',
          [file.filePath],
        );
        final existing = existingRows.isEmpty ? null : existingRows.single;
        final needsProbe =
            existing == null ||
            existing['deleted_at'] != null ||
            existing['file_size'] != file.fileSize ||
            existing['file_mtime'] != file.fileMtime;

        late final int episodeId;
        if (existing == null) {
          db.execute(
            '''
INSERT INTO local_episodes (
  video_id, file_path, file_name, file_size, file_mtime, extension, title,
  season_number, episode_number, container, probe_status, created_at,
  updated_at, deleted_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?, NULL)
''',
            [
              video,
              file.filePath,
              file.fileName,
              file.fileSize,
              file.fileMtime,
              file.extension,
              file.title,
              file.seasonNumber,
              file.episodeNumber,
              file.extension.replaceFirst('.', '').toUpperCase(),
              timestamp,
              timestamp,
            ],
          );
          episodeId = db.lastInsertRowId;
        } else {
          episodeId = existing['id'] as int;
          if (needsProbe) {
            db.execute(
              '''
UPDATE local_episodes
SET
  video_id = ?,
  file_name = ?,
  file_size = ?,
  file_mtime = ?,
  extension = ?,
  title = ?,
  season_number = ?,
  episode_number = ?,
  container = ?,
  probe_status = 'pending',
  probe_error = NULL,
  probed_at = NULL,
  updated_at = ?,
  deleted_at = NULL
WHERE id = ?
''',
              [
                video,
                file.fileName,
                file.fileSize,
                file.fileMtime,
                file.extension,
                file.title,
                file.seasonNumber,
                file.episodeNumber,
                file.extension.replaceFirst('.', '').toUpperCase(),
                timestamp,
                episodeId,
              ],
            );
          } else {
            db.execute(
              '''
UPDATE local_episodes
SET
  video_id = ?,
  extension = ?,
  title = ?,
  season_number = ?,
  episode_number = ?,
  updated_at = ?
WHERE id = ?
''',
              [
                video,
                file.extension,
                file.title,
                file.seasonNumber,
                file.episodeNumber,
                timestamp,
                episodeId,
              ],
            );
          }
        }

        _replaceSubtitles(
          db,
          episodeId: episodeId,
          subtitles: file.subtitles,
          timestamp: timestamp,
        );

        if (needsProbe) {
          jobs.add(
            EpisodeProbeJob(
              episodeId: episodeId,
              videoId: video,
              filePath: file.filePath,
              fileName: file.fileName,
            ),
          );
        }
      }

      final activeRows = db.select(
        '''
SELECT e.id, e.file_path
FROM local_episodes e
INNER JOIN local_videos v ON v.id = e.video_id
WHERE v.folder_id = ? AND e.deleted_at IS NULL
''',
        [folderId],
      );
      for (final row in activeRows) {
        if (!seenPaths.contains(row['file_path'] as String)) {
          db.execute(
            '''
UPDATE local_episodes
SET deleted_at = ?, updated_at = ?
WHERE id = ?
''',
            [timestamp, timestamp, row['id']],
          );
        }
      }

      db.execute(
        '''
UPDATE local_videos
SET deleted_at = ?, updated_at = ?
WHERE folder_id = ?
  AND deleted_at IS NULL
  AND NOT EXISTS (
    SELECT 1
    FROM local_episodes e
    WHERE e.video_id = local_videos.id AND e.deleted_at IS NULL
  )
''',
        [timestamp, timestamp, folderId],
      );
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }

    return ScanApplyResult(totalFiles: files.length, changedJobs: jobs);
  }

  Future<void> saveProbeResult({
    required EpisodeProbeJob job,
    required int durationMs,
    required int width,
    required int height,
    required String videoCodec,
    required String audioCodec,
    required String container,
    String? thumbnailPath,
    DateTime? now,
  }) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final db = databases.localLibrary.database;
    db.execute('BEGIN IMMEDIATE;');
    try {
      db.execute(
        '''
UPDATE local_episodes
SET
  duration_ms = ?,
  width = ?,
  height = ?,
  video_codec = ?,
  audio_codec = ?,
  container = ?,
  thumbnail_path = COALESCE(?, thumbnail_path),
  probe_status = 'ready',
  probe_error = NULL,
  probed_at = ?,
  updated_at = ?
WHERE id = ?
''',
        [
          durationMs,
          width,
          height,
          videoCodec,
          audioCodec,
          container,
          thumbnailPath,
          timestamp,
          timestamp,
          job.episodeId,
        ],
      );
      if (thumbnailPath != null) {
        final current = db.select(
          'SELECT cover_path FROM local_videos WHERE id = ?',
          [job.videoId],
        );
        final coverPath = current.isEmpty
            ? null
            : current.single['cover_path'] as String?;
        if (coverPath == null || coverPath.isEmpty) {
          db.execute(
            '''
UPDATE local_videos
SET cover_path = ?, updated_at = ?
WHERE id = ?
''',
            [thumbnailPath, timestamp, job.videoId],
          );
        }
      }
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  Future<void> markProbeFailed(
    EpisodeProbeJob job,
    Object error, {
    DateTime? now,
  }) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    databases.localLibrary.database.execute(
      '''
UPDATE local_episodes
SET
  probe_status = 'failed',
  probe_error = ?,
  probed_at = ?,
  updated_at = ?
WHERE id = ?
''',
      [_shortError(error), timestamp, timestamp, job.episodeId],
    );
  }

  Future<void> saveWatchProgress({
    required LibraryVideo video,
    required LocalEpisode episode,
    required int positionMs,
    required int durationMs,
    DateTime? now,
  }) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final safeDuration = durationMs > 0 ? durationMs : episode.durationMs;
    final safePosition = safeDuration > 0
        ? positionMs.clamp(0, safeDuration)
        : positionMs.clamp(0, 1 << 62);
    final key = progressKey(video.id, episode.id);
    final episodeId = episode.id.toString();
    final db = databases.userData.database;
    db.execute('BEGIN IMMEDIATE;');
    try {
      db.execute(
        '''
INSERT INTO watch_history (
  video_key, video_id, source_key, episode_id, title, episode_title,
  cover_path, last_line_name, position_ms, duration_ms, watched_at,
  updated_at, deleted_at
) VALUES (?, ?, 'local', ?, ?, ?, ?, 'local', ?, ?, ?, ?, NULL)
ON CONFLICT(video_key) DO UPDATE SET
  video_id = excluded.video_id,
  source_key = excluded.source_key,
  episode_id = excluded.episode_id,
  title = excluded.title,
  episode_title = excluded.episode_title,
  cover_path = excluded.cover_path,
  last_line_name = excluded.last_line_name,
  position_ms = excluded.position_ms,
  duration_ms = excluded.duration_ms,
  watched_at = excluded.watched_at,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
        [
          key,
          video.id,
          episodeId,
          video.title,
          episode.title,
          video.coverPath,
          safePosition,
          safeDuration,
          timestamp,
          timestamp,
        ],
      );
      db.execute(
        '''
INSERT INTO episode_progress (
  video_key, video_id, source_key, episode_id, position_ms, duration_ms,
  last_line_name, updated_at, deleted_at
) VALUES (?, ?, 'local', ?, ?, ?, 'local', ?, NULL)
ON CONFLICT(video_key) DO UPDATE SET
  video_id = excluded.video_id,
  source_key = excluded.source_key,
  episode_id = excluded.episode_id,
  position_ms = excluded.position_ms,
  duration_ms = excluded.duration_ms,
  last_line_name = excluded.last_line_name,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
        [key, video.id, episodeId, safePosition, safeDuration, timestamp],
      );
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  Future<WatchRecord?> getProgress({
    required int videoId,
    required int episodeId,
  }) async {
    final key = progressKey(videoId, episodeId);
    final rows = databases.userData.database.select(
      'SELECT * FROM watch_history WHERE video_key = ? AND deleted_at IS NULL',
      [key],
    );
    return rows.isEmpty ? null : _watchFromRow(rows.single);
  }

  Future<void> saveRemoteWatchProgress({
    required String sourceKey,
    required String videoKey,
    required String episodeKey,
    required String title,
    required String episodeTitle,
    required String lineName,
    required int positionMs,
    required int durationMs,
    String? coverPath,
    DateTime? now,
  }) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final safeDuration = durationMs > 0 ? durationMs : 0;
    final safePosition = safeDuration > 0
        ? positionMs.clamp(0, safeDuration)
        : positionMs.clamp(0, 1 << 62);
    final key = remoteProgressKey(
      sourceKey: sourceKey,
      videoKey: videoKey,
      episodeKey: episodeKey,
    );
    final db = databases.userData.database;
    db.execute('BEGIN IMMEDIATE;');
    try {
      db.execute(
        '''
INSERT INTO watch_history (
  video_key, video_id, source_key, episode_id, title, episode_title,
  cover_path, last_line_name, position_ms, duration_ms, watched_at,
  updated_at, deleted_at
) VALUES (?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
ON CONFLICT(video_key) DO UPDATE SET
  video_id = excluded.video_id,
  source_key = excluded.source_key,
  episode_id = excluded.episode_id,
  title = excluded.title,
  episode_title = excluded.episode_title,
  cover_path = excluded.cover_path,
  last_line_name = excluded.last_line_name,
  position_ms = excluded.position_ms,
  duration_ms = excluded.duration_ms,
  watched_at = excluded.watched_at,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
        [
          key,
          sourceKey,
          episodeKey,
          title,
          episodeTitle,
          coverPath,
          lineName,
          safePosition,
          safeDuration,
          timestamp,
          timestamp,
        ],
      );
      db.execute(
        '''
INSERT INTO episode_progress (
  video_key, video_id, source_key, episode_id, position_ms, duration_ms,
  last_line_name, updated_at, deleted_at
) VALUES (?, NULL, ?, ?, ?, ?, ?, ?, NULL)
ON CONFLICT(video_key) DO UPDATE SET
  video_id = excluded.video_id,
  source_key = excluded.source_key,
  episode_id = excluded.episode_id,
  position_ms = excluded.position_ms,
  duration_ms = excluded.duration_ms,
  last_line_name = excluded.last_line_name,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
        [
          key,
          sourceKey,
          episodeKey,
          safePosition,
          safeDuration,
          lineName,
          timestamp,
        ],
      );
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  Future<WatchRecord?> getRemoteProgress({
    required String sourceKey,
    required String videoKey,
    required String episodeKey,
  }) async {
    final key = remoteProgressKey(
      sourceKey: sourceKey,
      videoKey: videoKey,
      episodeKey: episodeKey,
    );
    final rows = databases.userData.database.select(
      'SELECT * FROM watch_history WHERE video_key = ? AND deleted_at IS NULL',
      [key],
    );
    return rows.isEmpty ? null : _watchFromRow(rows.single);
  }

  Future<List<HistoryEntry>> getHistory({int limit = 80}) async {
    final rows = databases.userData.database.select(
      '''
SELECT *
FROM watch_history
WHERE deleted_at IS NULL
ORDER BY watched_at DESC
LIMIT ?
''',
      [limit],
    );
    final videoCache = <int, LibraryVideo?>{};
    final episodeCache = <int, LocalEpisode?>{};
    final entries = <HistoryEntry>[];
    for (final row in rows) {
      final record = _watchFromRow(row);
      LibraryVideo? video;
      LocalEpisode? episode;
      if (record.sourceKey == 'local' && record.videoId != null) {
        video = videoCache.putIfAbsent(
          record.videoId!,
          () => _getVideoSync(record.videoId!),
        );
        final localEpisodeId = int.tryParse(record.episodeId);
        if (localEpisodeId != null) {
          episode = episodeCache.putIfAbsent(
            localEpisodeId,
            () => _getEpisodeSync(localEpisodeId),
          );
        }
      }
      entries.add(HistoryEntry(record: record, video: video, episode: episode));
    }
    return entries;
  }

  Future<List<HistoryEntry>> getContinueWatching({int limit = 10}) async {
    final history = await getHistory(limit: 80);
    final seenKeys = <String>{};
    final result = <HistoryEntry>[];
    for (final entry in history) {
      final record = entry.record;
      if (!record.canResume) {
        continue;
      }
      if (record.sourceKey == 'local') {
        if (!entry.isPlayable || record.videoId == null) {
          continue;
        }
        if (!seenKeys.add('local:${record.videoId}')) {
          continue;
        }
      } else {
        final remoteKey = record.remoteVideoKey;
        if (remoteKey == null || remoteKey.isEmpty) {
          continue;
        }
        if (!seenKeys.add('${record.sourceKey}:$remoteKey')) {
          continue;
        }
      }
      result.add(entry);
      if (result.length >= limit) {
        break;
      }
    }
    return result;
  }

  Future<void> deleteHistory(int id, {DateTime? now}) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    databases.userData.database.execute(
      'UPDATE watch_history SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [timestamp, timestamp, id],
    );
  }

  Future<void> clearHistory({DateTime? now}) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    databases.userData.database.execute(
      'UPDATE watch_history SET deleted_at = ?, updated_at = ? WHERE deleted_at IS NULL',
      [timestamp, timestamp],
    );
  }

  Future<String?> getSetting(String key) async {
    final rows = databases.userData.database.select(
      'SELECT value FROM app_settings WHERE key = ?',
      [key],
    );
    return rows.isEmpty ? null : rows.single['value'] as String;
  }

  Future<void> setSetting(String key, String value, {DateTime? now}) async {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    databases.userData.database.execute(
      '''
INSERT INTO app_settings (key, value, updated_at)
VALUES (?, ?, ?)
ON CONFLICT(key) DO UPDATE SET
  value = excluded.value,
  updated_at = excluded.updated_at
''',
      [key, value, timestamp],
    );
  }

  Future<List<DatabaseDiagnostic>> getDiagnostics() async {
    final user = databases.userData;
    final local = databases.localLibrary;
    final cache = databases.cache;
    return [
      DatabaseDiagnostic(
        fileName: user.kind.fileName,
        schemaVersion: user.schemaVersion,
        rowCount: _sumCounts(user.database, [
          'folders',
          'favorite_items',
          'watch_history',
          'episode_progress',
          'app_settings',
          'pinned_categories',
          'plugin_sources',
          'plugin_kv',
          'plugin_cookies',
        ]),
        sizeBytes: _databaseSize(user.kind.fileName),
      ),
      DatabaseDiagnostic(
        fileName: local.kind.fileName,
        schemaVersion: local.schemaVersion,
        rowCount: _sumCounts(local.database, [
          'local_videos',
          'local_episodes',
          'local_subtitles',
          'download_tasks',
          'download_segments',
        ]),
        sizeBytes: _databaseSize(local.kind.fileName),
      ),
      DatabaseDiagnostic(
        fileName: cache.kind.fileName,
        schemaVersion: cache.schemaVersion,
        rowCount: _sumCounts(cache.database, [
          'stream_cache',
          'category_schema_cache',
          'feed_cache',
        ]),
        sizeBytes: _databaseSize(cache.kind.fileName),
      ),
    ];
  }

  int _getOrCreateVideo(
    Database db, {
    required int folderId,
    required ScannedVideoFile file,
    required int timestamp,
  }) {
    final rows = db.select(
      '''
SELECT id, title, original_title, kind, relative_path, year, deleted_at
FROM local_videos
WHERE folder_id = ? AND group_key = ?
''',
      [folderId, file.groupKey],
    );
    if (rows.isEmpty) {
      db.execute(
        '''
INSERT INTO local_videos (
  folder_id, group_key, title, original_title, kind, relative_path, year,
  created_at, updated_at, deleted_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
''',
        [
          folderId,
          file.groupKey,
          file.groupTitle,
          file.fileName.replaceFirst(RegExp(r'\.[^.]+$'), ''),
          file.kind,
          file.relativePath,
          file.year,
          timestamp,
          timestamp,
        ],
      );
      return db.lastInsertRowId;
    }

    final row = rows.single;
    final changed =
        row['deleted_at'] != null ||
        row['title'] != file.groupTitle ||
        row['kind'] != file.kind ||
        row['relative_path'] != file.relativePath ||
        row['year'] != file.year;
    if (changed) {
      db.execute(
        '''
UPDATE local_videos
SET
  title = ?,
  kind = ?,
  relative_path = ?,
  year = ?,
  updated_at = ?,
  deleted_at = NULL
WHERE id = ?
''',
        [
          file.groupTitle,
          file.kind,
          file.relativePath,
          file.year,
          timestamp,
          row['id'],
        ],
      );
    }
    return row['id'] as int;
  }

  void _replaceSubtitles(
    Database db, {
    required int episodeId,
    required List<ScannedSubtitle> subtitles,
    required int timestamp,
  }) {
    final wanted = {for (final subtitle in subtitles) subtitle.filePath};
    final existing = db.select(
      '''
SELECT id, file_path
FROM local_subtitles
WHERE episode_id = ? AND deleted_at IS NULL
''',
      [episodeId],
    );
    for (final row in existing) {
      if (!wanted.contains(row['file_path'] as String)) {
        db.execute(
          'UPDATE local_subtitles SET deleted_at = ?, updated_at = ? WHERE id = ?',
          [timestamp, timestamp, row['id']],
        );
      }
    }
    for (final subtitle in subtitles) {
      db.execute(
        '''
INSERT INTO local_subtitles (
  episode_id, file_path, language, label, format, is_external, created_at,
  updated_at, deleted_at
) VALUES (?, ?, ?, ?, ?, 1, ?, ?, NULL)
ON CONFLICT(episode_id, file_path) DO UPDATE SET
  language = excluded.language,
  label = excluded.label,
  format = excluded.format,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
        [
          episodeId,
          subtitle.filePath,
          subtitle.language,
          subtitle.label,
          subtitle.format,
          timestamp,
          timestamp,
        ],
      );
    }
  }

  LibraryVideo? _getVideoSync(int id) {
    final rows = databases.localLibrary.database.select(
      '$_videoSelect WHERE v.id = ? AND v.deleted_at IS NULL',
      [id],
    );
    return rows.isEmpty ? null : _videoFromRow(rows.single);
  }

  LocalEpisode? _getEpisodeSync(int id) {
    final rows = databases.localLibrary.database.select(
      'SELECT * FROM local_episodes WHERE id = ? AND deleted_at IS NULL',
      [id],
    );
    return rows.isEmpty ? null : _episodeFromRow(rows.single);
  }

  int _sumCounts(Database db, List<String> tables) {
    var total = 0;
    for (final table in tables) {
      total +=
          db.select('SELECT COUNT(*) AS count FROM $table').single['count']
              as int;
    }
    return total;
  }

  int _databaseSize(String fileName) {
    final file = File(p.join(databases.rootDirectory, fileName));
    if (!file.existsSync()) {
      return 0;
    }
    final wal = File('${file.path}-wal');
    return file.lengthSync() + (wal.existsSync() ? wal.lengthSync() : 0);
  }

  static String progressKey(int videoId, int episodeId) =>
      'local:$videoId:$episodeId';

  static String remoteProgressKey({
    required String sourceKey,
    required String videoKey,
    required String episodeKey,
  }) => '$sourceKey:$videoKey:$episodeKey';

  static LibraryVideo _videoFromRow(Row row) {
    return LibraryVideo(
      id: row['id'] as int,
      folderId: row['folder_id'] as int,
      groupKey: row['group_key'] as String,
      title: row['title'] as String,
      originalTitle: row['original_title'] as String,
      kind: row['kind'] as String,
      relativePath: row['relative_path'] as String,
      year: row['year'] as int?,
      coverPath: row['cover_path'] as String?,
      episodeCount: row['episode_count'] as int,
      primaryEpisodeId: row['primary_episode_id'] as int?,
      primaryFilePath: row['primary_file_path'] as String?,
      durationMs: row['primary_duration_ms'] as int? ?? 0,
      width: row['primary_width'] as int? ?? 0,
      height: row['primary_height'] as int? ?? 0,
      container: row['primary_container'] as String? ?? '',
      createdAt: _dateTime(row['created_at']),
      updatedAt: _dateTime(row['updated_at']),
    );
  }

  static LocalEpisode _episodeFromRow(Row row) {
    return LocalEpisode(
      id: row['id'] as int,
      videoId: row['video_id'] as int,
      filePath: row['file_path'] as String,
      fileName: row['file_name'] as String,
      fileSize: row['file_size'] as int,
      fileMtime: row['file_mtime'] as int,
      extension: row['extension'] as String,
      title: row['title'] as String,
      seasonNumber: row['season_number'] as int,
      episodeNumber: row['episode_number'] as int,
      durationMs: row['duration_ms'] as int,
      width: row['width'] as int,
      height: row['height'] as int,
      videoCodec: row['video_codec'] as String,
      audioCodec: row['audio_codec'] as String,
      container: row['container'] as String,
      thumbnailPath: row['thumbnail_path'] as String?,
      probeStatus: row['probe_status'] as String,
      probeError: row['probe_error'] as String?,
      probedAt: _nullableDateTime(row['probed_at']),
      createdAt: _dateTime(row['created_at']),
      updatedAt: _dateTime(row['updated_at']),
    );
  }

  static WatchRecord _watchFromRow(Row row) {
    return WatchRecord(
      id: row['id'] as int,
      videoKey: row['video_key'] as String,
      videoId: row['video_id'] as int?,
      sourceKey: row['source_key'] as String,
      episodeId: row['episode_id'] as String,
      title: row['title'] as String,
      episodeTitle: row['episode_title'] as String,
      coverPath: row['cover_path'] as String?,
      lastLineName: row['last_line_name'] as String,
      positionMs: row['position_ms'] as int,
      durationMs: row['duration_ms'] as int,
      watchedAt: _dateTime(row['watched_at']),
      updatedAt: _dateTime(row['updated_at']),
    );
  }

  static DateTime _dateTime(Object? value) =>
      DateTime.fromMillisecondsSinceEpoch(value as int? ?? 0);

  static DateTime? _nullableDateTime(Object? value) =>
      value == null ? null : DateTime.fromMillisecondsSinceEpoch(value as int);

  static String _escapeLike(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  static String _shortError(Object error) {
    final value = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return value.length <= 280 ? value : '${value.substring(0, 277)}...';
  }
}
