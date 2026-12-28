import 'dart:convert';

import '../data/app_database.dart';
import 'discovery_models.dart';

class PinnedCategoryRepository {
  PinnedCategoryRepository(this.databases);

  final SolaraDatabases databases;

  List<PinnedCategory> list({String? sourceKey, String? entryType}) {
    final where = <String>['deleted_at IS NULL'];
    final params = <Object?>[];
    if (sourceKey != null) {
      where.add('source_key = ?');
      params.add(sourceKey);
    }
    if (entryType != null) {
      where.add('entry_type = ?');
      params.add(entryType);
    }
    final rows = databases.userData.database.select('''
SELECT *
FROM pinned_categories
WHERE ${where.join(' AND ')}
ORDER BY sort_order ASC, updated_at DESC
''', params);
    return [
      for (final row in rows)
        PinnedCategory(
          id: row['id'] as String,
          sourceKey: row['source_key'] as String,
          label: row['label'] as String,
          entryType: row['entry_type'] as String,
          params: Map<String, dynamic>.from(
            jsonDecode(row['params_json'] as String) as Map,
          ),
          sortOrder: row['sort_order'] as int,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at'] as int,
          ),
        ),
    ];
  }

  PinnedCategory pin({
    required String sourceKey,
    required String label,
    required String entryType,
    required Map<String, dynamic> params,
    DateTime? now,
  }) {
    final db = databases.userData.database;
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final maxOrder =
        db
                .select(
                  'SELECT COALESCE(MAX(sort_order), -1) AS value FROM pinned_categories',
                )
                .single['value']
            as int;
    final id =
        'pin-${timestamp.toRadixString(36)}-${label.hashCode.abs().toRadixString(36)}';
    db.execute(
      '''
INSERT INTO pinned_categories (
  id, source_key, label, entry_type, params_json, sort_order, updated_at,
  deleted_at
) VALUES (?, ?, ?, ?, ?, ?, ?, NULL)
''',
      [
        id,
        sourceKey,
        label,
        entryType,
        jsonEncode(params),
        maxOrder + 1,
        timestamp,
      ],
    );
    return PinnedCategory(
      id: id,
      sourceKey: sourceKey,
      label: label,
      entryType: entryType,
      params: params,
      sortOrder: maxOrder + 1,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(timestamp),
    );
  }

  void remove(String id, {DateTime? now}) {
    final timestamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    databases.userData.database.execute(
      'UPDATE pinned_categories SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [timestamp, timestamp, id],
    );
  }
}
