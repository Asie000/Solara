import 'dart:convert';

import '../data/app_database.dart';

class StreamCacheStore {
  StreamCacheStore({required this.databases, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SolaraDatabases databases;
  final DateTime Function() _clock;

  static const defaultTtl = Duration(minutes: 15);

  Map<String, dynamic>? read({
    required String sourceKey,
    required String videoId,
    required String episodeId,
  }) {
    final rows = databases.cache.database.select(
      '''
SELECT payload_json, expires_at
FROM stream_cache
WHERE source_key = ? AND video_id = ? AND episode_id = ?
''',
      [sourceKey, videoId, episodeId],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.single;
    if ((row['expires_at'] as int) <= _clock().millisecondsSinceEpoch) {
      evict(sourceKey: sourceKey, videoId: videoId, episodeId: episodeId);
      return null;
    }
    try {
      return Map<String, dynamic>.from(
        jsonDecode(row['payload_json'] as String) as Map,
      );
    } catch (_) {
      evict(sourceKey: sourceKey, videoId: videoId, episodeId: episodeId);
      return null;
    }
  }

  void write({
    required String sourceKey,
    required String videoId,
    required String episodeId,
    required Map<String, dynamic> payload,
    Duration ttl = defaultTtl,
  }) {
    final expiresAt = _clock().add(ttl).millisecondsSinceEpoch;
    databases.cache.database.execute(
      '''
INSERT INTO stream_cache (
  source_key, video_id, episode_id, payload_json, expires_at
) VALUES (?, ?, ?, ?, ?)
ON CONFLICT(source_key, video_id, episode_id) DO UPDATE SET
  payload_json = excluded.payload_json,
  expires_at = excluded.expires_at
''',
      [sourceKey, videoId, episodeId, jsonEncode(payload), expiresAt],
    );
  }

  void evict({
    required String sourceKey,
    required String videoId,
    required String episodeId,
  }) {
    databases.cache.database.execute(
      '''
DELETE FROM stream_cache
WHERE source_key = ? AND video_id = ? AND episode_id = ?
''',
      [sourceKey, videoId, episodeId],
    );
  }

  int pruneExpired() {
    final now = _clock().millisecondsSinceEpoch;
    databases.cache.database.execute(
      'DELETE FROM stream_cache WHERE expires_at <= ?',
      [now],
    );
    return databases.cache.database.updatedRows;
  }
}
