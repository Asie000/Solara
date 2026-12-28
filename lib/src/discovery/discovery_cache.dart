import 'dart:convert';

import '../data/app_database.dart';
import 'discovery_models.dart';

class DiscoveryCacheStore {
  DiscoveryCacheStore({required this.databases, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SolaraDatabases databases;
  final DateTime Function() _clock;

  static const categoryTtl = Duration(hours: 24);
  static const feedTtl = Duration(minutes: 15);

  List<FilterGroup>? readCategoryGroups(String sourceKey, String categoryId) {
    final rows = databases.cache.database.select(
      'SELECT schema_json, expires_at FROM category_schema_cache WHERE source_key = ?',
      [sourceKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.single;
    if ((row['expires_at'] as int) <= _clock().millisecondsSinceEpoch) {
      databases.cache.database.execute(
        'DELETE FROM category_schema_cache WHERE source_key = ?',
        [sourceKey],
      );
      return null;
    }
    try {
      final root = Map<String, dynamic>.from(
        jsonDecode(row['schema_json'] as String) as Map,
      );
      final raw = root[categoryId];
      if (raw is! List) {
        return null;
      }
      return [
        for (final item in raw)
          FilterGroup.fromJson(Map<String, dynamic>.from(item as Map)),
      ];
    } catch (_) {
      return null;
    }
  }

  void writeCategoryGroups(
    String sourceKey,
    String categoryId,
    List<FilterGroup> groups,
  ) {
    final db = databases.cache.database;
    final existing = db.select(
      'SELECT schema_json FROM category_schema_cache WHERE source_key = ?',
      [sourceKey],
    );
    var root = <String, dynamic>{};
    if (existing.isNotEmpty) {
      try {
        root = Map<String, dynamic>.from(
          jsonDecode(existing.single['schema_json'] as String) as Map,
        );
      } catch (_) {
        root = {};
      }
    }
    root[categoryId] = groups.map((group) => group.toJson()).toList();
    final expiresAt = _clock().add(categoryTtl).millisecondsSinceEpoch;
    db.execute(
      '''
INSERT INTO category_schema_cache (source_key, schema_json, expires_at)
VALUES (?, ?, ?)
ON CONFLICT(source_key) DO UPDATE SET
  schema_json = excluded.schema_json,
  expires_at = excluded.expires_at
''',
      [sourceKey, jsonEncode(root), expiresAt],
    );
  }

  Map<String, dynamic>? readFeed(String cacheKey) {
    final rows = databases.cache.database.select(
      'SELECT payload_json, expires_at FROM feed_cache WHERE cache_key = ?',
      [cacheKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.single;
    if ((row['expires_at'] as int) <= _clock().millisecondsSinceEpoch) {
      databases.cache.database.execute(
        'DELETE FROM feed_cache WHERE cache_key = ?',
        [cacheKey],
      );
      return null;
    }
    try {
      return Map<String, dynamic>.from(
        jsonDecode(row['payload_json'] as String) as Map,
      );
    } catch (_) {
      return null;
    }
  }

  void writeFeed(String cacheKey, Map<String, dynamic> payload) {
    final expiresAt = _clock().add(feedTtl).millisecondsSinceEpoch;
    databases.cache.database.execute(
      '''
INSERT INTO feed_cache (cache_key, payload_json, expires_at)
VALUES (?, ?, ?)
ON CONFLICT(cache_key) DO UPDATE SET
  payload_json = excluded.payload_json,
  expires_at = excluded.expires_at
''',
      [cacheKey, jsonEncode(payload), expiresAt],
    );
  }

  void clearFeedCache() {
    databases.cache.database.execute('DELETE FROM feed_cache');
  }
}
