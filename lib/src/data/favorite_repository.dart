import 'dart:convert';

import 'app_database.dart';

class FavoriteRecord {
  const FavoriteRecord({
    required this.id,
    required this.itemType,
    required this.itemId,
    required this.sourceKey,
    required this.title,
    required this.subtitle,
    required this.payload,
    required this.createdAt,
    required this.updatedAt,
    this.coverPath,
  });

  final int id;
  final String itemType;
  final String itemId;
  final String sourceKey;
  final String title;
  final String subtitle;
  final String? coverPath;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class FavoriteRepository {
  FavoriteRepository(this.databases, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SolaraDatabases databases;
  final DateTime Function() _clock;

  bool isFavorite({
    required String itemType,
    required String itemId,
    required String sourceKey,
  }) {
    final rows = databases.userData.database.select(
      '''
SELECT 1
FROM favorite_items
WHERE item_type = ? AND item_id = ? AND source_key = ?
  AND deleted_at IS NULL
LIMIT 1
''',
      [itemType, itemId, sourceKey],
    );
    return rows.isNotEmpty;
  }

  bool toggle({
    required String itemType,
    required String itemId,
    required String sourceKey,
    required String title,
    required String subtitle,
    String? coverPath,
    Map<String, dynamic> payload = const {},
  }) {
    if (isFavorite(itemType: itemType, itemId: itemId, sourceKey: sourceKey)) {
      remove(itemType: itemType, itemId: itemId, sourceKey: sourceKey);
      return false;
    }
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.userData.database.execute(
      '''
INSERT INTO favorite_items (
  item_type, item_id, source_key, title, subtitle, cover_path, payload_json,
  created_at, updated_at, deleted_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
ON CONFLICT(item_type, source_key, item_id) DO UPDATE SET
  title = excluded.title,
  subtitle = excluded.subtitle,
  cover_path = excluded.cover_path,
  payload_json = excluded.payload_json,
  created_at = excluded.created_at,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
      [
        itemType,
        itemId,
        sourceKey,
        title,
        subtitle,
        coverPath,
        jsonEncode(payload),
        timestamp,
        timestamp,
      ],
    );
    return true;
  }

  void remove({
    required String itemType,
    required String itemId,
    required String sourceKey,
  }) {
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.userData.database.execute(
      '''
UPDATE favorite_items
SET deleted_at = ?, updated_at = ?
WHERE item_type = ? AND item_id = ? AND source_key = ?
''',
      [timestamp, timestamp, itemType, itemId, sourceKey],
    );
  }

  List<FavoriteRecord> list({String query = '', int limit = 200}) {
    final trimmed = query.trim();
    final where = <String>['deleted_at IS NULL'];
    final params = <Object?>[];
    if (trimmed.isNotEmpty) {
      if (trimmed.runes.length >= 3) {
        where.add(
          'id IN (SELECT rowid FROM favorite_items_fts WHERE favorite_items_fts MATCH ?)',
        );
        params.add('"${trimmed.replaceAll('"', '""')}"');
      } else {
        where.add("(title LIKE ? ESCAPE '\\' OR subtitle LIKE ? ESCAPE '\\')");
        final like = '%${_escapeLike(trimmed)}%';
        params
          ..add(like)
          ..add(like);
      }
    }
    params.add(limit);
    final rows = databases.userData.database.select('''
SELECT *
FROM favorite_items
WHERE ${where.join(' AND ')}
ORDER BY updated_at DESC
LIMIT ?
''', params);
    return [
      for (final row in rows)
        FavoriteRecord(
          id: row['id'] as int,
          itemType: row['item_type'] as String,
          itemId: row['item_id'] as String,
          sourceKey: row['source_key'] as String,
          title: row['title'] as String,
          subtitle: row['subtitle'] as String,
          coverPath: row['cover_path'] as String?,
          payload: _decodePayload(row['payload_json'] as String),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
          ),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at'] as int,
          ),
        ),
    ];
  }

  static Map<String, dynamic> _decodePayload(String value) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      // Keep an empty payload for malformed legacy rows.
    }
    return const {};
  }

  static String _escapeLike(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');
}
