import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/data/app_database.dart';

void main() {
  test(
    'opens all three databases with required pragmas and persists schema',
    () {
      final directory = Directory.systemTemp.createTempSync('solara-db-test-');
      addTearDown(() {
        if (directory.existsSync()) {
          directory.deleteSync(recursive: true);
        }
      });

      var databases = SolaraDatabases.open(directory.path);
      expect(databases.userData.schemaVersion, 3);
      expect(databases.localLibrary.schemaVersion, 3);
      expect(databases.cache.schemaVersion, 2);

      for (final database in [
        databases.userData.database,
        databases.localLibrary.database,
        databases.cache.database,
      ]) {
        expect(
          database.select('PRAGMA journal_mode').single.values.first.toString(),
          'wal',
        );
        expect(database.select('PRAGMA synchronous').single.values.first, 1);
        expect(database.select('PRAGMA foreign_keys').single.values.first, 1);
        expect(
          database.select('PRAGMA busy_timeout').single.values.first,
          5000,
        );
      }

      final timestamp = DateTime(2026, 12, 21).millisecondsSinceEpoch;
      databases.userData.database.execute(
        '''
INSERT INTO folders (path, name, added_at, updated_at)
VALUES (?, ?, ?, ?)
''',
        [directory.path, '测试片库', timestamp, timestamp],
      );
      databases.cache.database.execute(
        '''
INSERT INTO stream_cache (
  source_key, video_id, episode_id, payload_json, expires_at
) VALUES ('local', 'v1', 'e1', '{}', ?)
''',
        [timestamp + 60000],
      );
      databases.dispose();

      databases = SolaraDatabases.open(directory.path);
      expect(
        databases.userData.database
            .select('SELECT name FROM folders')
            .single['name'],
        '测试片库',
      );
      expect(
        databases.cache.database
            .select('SELECT COUNT(*) AS count FROM stream_cache')
            .single['count'],
        1,
      );
      expect(
        databases.cache.database
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'feed_cache'",
            )
            .single['name'],
        'feed_cache',
      );
      expect(
        databases.userData.database
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'pinned_categories'",
            )
            .single['name'],
        'pinned_categories',
      );
      expect(
        databases.userData.database
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'plugin_sources'",
            )
            .single['name'],
        'plugin_sources',
      );
      final downloadColumns = databases.localLibrary.database
          .select('PRAGMA table_info(download_tasks)')
          .map((row) => row['name'])
          .toSet();
      expect(downloadColumns, contains('source_url'));
      expect(downloadColumns, contains('metadata_json'));
      expect(downloadColumns, contains('secondary_url'));
      databases.dispose();
    },
  );
}
