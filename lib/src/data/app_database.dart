import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

enum AppDatabaseKind {
  userData('user_data.db'),
  localLibrary('local_library.db'),
  cache('cache.db');

  const AppDatabaseKind(this.fileName);

  final String fileName;
}

class DatabaseMigration {
  const DatabaseMigration({required this.version, required this.statements});

  final int version;
  final List<String> statements;
}

class SolaraDatabase {
  SolaraDatabase._(this.kind, this.database);

  final AppDatabaseKind kind;
  final Database database;

  int get schemaVersion =>
      database.select('PRAGMA user_version').single.values.first! as int;

  static SolaraDatabase open({
    required AppDatabaseKind kind,
    required String rootDirectory,
    required List<DatabaseMigration> migrations,
  }) {
    final directory = Directory(rootDirectory)..createSync(recursive: true);
    final file = File(p.join(directory.path, kind.fileName));
    final database = sqlite3.open(file.path);
    try {
      _configure(database);
      _migrate(database, migrations);
      return SolaraDatabase._(kind, database);
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  static void _configure(Database database) {
    database
      ..execute('PRAGMA journal_mode = WAL;')
      ..execute('PRAGMA synchronous = NORMAL;')
      ..execute('PRAGMA foreign_keys = ON;')
      ..execute('PRAGMA busy_timeout = 5000;');
  }

  static void _migrate(Database database, List<DatabaseMigration> migrations) {
    final current =
        database.select('PRAGMA user_version').single.values.first! as int;
    final latest = migrations.isEmpty ? 0 : migrations.last.version;
    if (current > latest) {
      throw StateError(
        'Database schema $current is newer than this app supports ($latest).',
      );
    }

    for (final migration in migrations) {
      if (migration.version <= current) {
        continue;
      }
      database.execute('BEGIN IMMEDIATE;');
      try {
        for (final statement in migration.statements) {
          database.execute(statement);
        }
        database.execute('PRAGMA user_version = ${migration.version};');
        database.execute('COMMIT;');
      } catch (_) {
        database.execute('ROLLBACK;');
        rethrow;
      }
    }
  }

  void dispose() {
    database.close();
  }
}

class SolaraDatabases {
  SolaraDatabases._({
    required this.rootDirectory,
    required this.userData,
    required this.localLibrary,
    required this.cache,
  });

  final String rootDirectory;
  final SolaraDatabase userData;
  final SolaraDatabase localLibrary;
  final SolaraDatabase cache;

  factory SolaraDatabases.open(String rootDirectory) {
    return SolaraDatabases._(
      rootDirectory: rootDirectory,
      userData: SolaraDatabase.open(
        kind: AppDatabaseKind.userData,
        rootDirectory: rootDirectory,
        migrations: _userDataMigrations,
      ),
      localLibrary: SolaraDatabase.open(
        kind: AppDatabaseKind.localLibrary,
        rootDirectory: rootDirectory,
        migrations: _localLibraryMigrations,
      ),
      cache: SolaraDatabase.open(
        kind: AppDatabaseKind.cache,
        rootDirectory: rootDirectory,
        migrations: _cacheMigrations,
      ),
    );
  }

  void dispose() {
    cache.dispose();
    localLibrary.dispose();
    userData.dispose();
  }
}

const _userDataMigrations = <DatabaseMigration>[
  DatabaseMigration(
    version: 1,
    statements: [
      '''
CREATE TABLE folders (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  path TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  is_demo INTEGER NOT NULL DEFAULT 0,
  added_at INTEGER NOT NULL,
  last_scanned_at INTEGER,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''',
      '''
CREATE TABLE favorite_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  item_type TEXT NOT NULL,
  item_id TEXT NOT NULL,
  source_key TEXT NOT NULL DEFAULT 'local',
  title TEXT NOT NULL,
  subtitle TEXT NOT NULL DEFAULT '',
  cover_path TEXT,
  payload_json TEXT NOT NULL DEFAULT '{}',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  UNIQUE(item_type, source_key, item_id)
);
''',
      '''
CREATE TABLE watch_history (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  video_key TEXT NOT NULL UNIQUE,
  video_id INTEGER,
  source_key TEXT NOT NULL,
  episode_id TEXT NOT NULL DEFAULT '',
  title TEXT NOT NULL,
  episode_title TEXT NOT NULL DEFAULT '',
  cover_path TEXT,
  last_line_name TEXT NOT NULL DEFAULT '',
  position_ms INTEGER NOT NULL DEFAULT 0,
  duration_ms INTEGER NOT NULL DEFAULT 0,
  watched_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''',
      '''
CREATE INDEX idx_watch_history_watched_at
ON watch_history(watched_at DESC);
''',
      '''
CREATE TABLE episode_progress (
  video_key TEXT PRIMARY KEY,
  video_id INTEGER,
  source_key TEXT NOT NULL,
  episode_id TEXT NOT NULL DEFAULT '',
  position_ms INTEGER NOT NULL DEFAULT 0,
  duration_ms INTEGER NOT NULL DEFAULT 0,
  last_line_name TEXT NOT NULL DEFAULT '',
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''',
      '''
CREATE TABLE app_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''',
      '''
CREATE VIRTUAL TABLE favorite_items_fts USING fts5(
  title,
  subtitle,
  content='favorite_items',
  content_rowid='id',
  tokenize='trigram'
);
''',
      '''
CREATE TRIGGER favorite_items_ai AFTER INSERT ON favorite_items BEGIN
  INSERT INTO favorite_items_fts(rowid, title, subtitle)
  VALUES (new.id, new.title, new.subtitle);
END;
''',
      '''
CREATE TRIGGER favorite_items_ad AFTER DELETE ON favorite_items BEGIN
  INSERT INTO favorite_items_fts(
    favorite_items_fts, rowid, title, subtitle
  ) VALUES ('delete', old.id, old.title, old.subtitle);
END;
''',
      '''
CREATE TRIGGER favorite_items_au AFTER UPDATE ON favorite_items BEGIN
  INSERT INTO favorite_items_fts(
    favorite_items_fts, rowid, title, subtitle
  ) VALUES ('delete', old.id, old.title, old.subtitle);
  INSERT INTO favorite_items_fts(rowid, title, subtitle)
  VALUES (new.id, new.title, new.subtitle);
END;
''',
    ],
  ),
  DatabaseMigration(
    version: 2,
    statements: [
      '''
CREATE TABLE pinned_categories (
  id TEXT PRIMARY KEY,
  source_key TEXT NOT NULL,
  label TEXT NOT NULL,
  entry_type TEXT NOT NULL,
  params_json TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''',
      '''
CREATE INDEX idx_pinned_categories_source
ON pinned_categories(source_key, deleted_at, sort_order);
''',
    ],
  ),
  DatabaseMigration(
    version: 3,
    statements: [
      '''
CREATE TABLE plugin_sources (
  source_key TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  version TEXT NOT NULL DEFAULT '',
  script TEXT NOT NULL,
  origin_url TEXT,
  enabled INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''',
      '''
CREATE TABLE plugin_kv (
  source_key TEXT NOT NULL,
  key TEXT NOT NULL,
  value_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY(source_key, key)
);
''',
      '''
CREATE TABLE plugin_cookies (
  source_key TEXT NOT NULL,
  name TEXT NOT NULL,
  value TEXT NOT NULL,
  domain TEXT NOT NULL,
  path TEXT NOT NULL DEFAULT '/',
  expires_at INTEGER,
  secure INTEGER NOT NULL DEFAULT 0,
  http_only INTEGER NOT NULL DEFAULT 0,
  host_only INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY(source_key, name, domain, path)
);
''',
      '''
CREATE INDEX idx_plugin_cookies_source_domain
ON plugin_cookies(source_key, domain);
''',
    ],
  ),
];

const _localLibraryMigrations = <DatabaseMigration>[
  DatabaseMigration(
    version: 1,
    statements: [
      '''
CREATE TABLE local_videos (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  folder_id INTEGER NOT NULL,
  group_key TEXT NOT NULL,
  title TEXT NOT NULL,
  original_title TEXT NOT NULL DEFAULT '',
  kind TEXT NOT NULL DEFAULT 'standalone',
  relative_path TEXT NOT NULL,
  year INTEGER,
  cover_path TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  UNIQUE(folder_id, group_key)
);
''',
      '''
CREATE INDEX idx_local_videos_folder
ON local_videos(folder_id, deleted_at);
''',
      '''
CREATE TABLE local_episodes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  video_id INTEGER NOT NULL REFERENCES local_videos(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL UNIQUE,
  file_name TEXT NOT NULL,
  file_size INTEGER NOT NULL,
  file_mtime INTEGER NOT NULL,
  extension TEXT NOT NULL,
  title TEXT NOT NULL,
  season_number INTEGER NOT NULL DEFAULT 1,
  episode_number INTEGER NOT NULL DEFAULT 1,
  duration_ms INTEGER NOT NULL DEFAULT 0,
  width INTEGER NOT NULL DEFAULT 0,
  height INTEGER NOT NULL DEFAULT 0,
  video_codec TEXT NOT NULL DEFAULT '',
  audio_codec TEXT NOT NULL DEFAULT '',
  container TEXT NOT NULL DEFAULT '',
  thumbnail_path TEXT,
  probe_status TEXT NOT NULL DEFAULT 'pending',
  probe_error TEXT,
  probed_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''',
      '''
CREATE INDEX idx_local_episodes_video
ON local_episodes(video_id, deleted_at, season_number, episode_number);
''',
      '''
CREATE TABLE local_subtitles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  episode_id INTEGER NOT NULL
    REFERENCES local_episodes(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,
  language TEXT NOT NULL,
  label TEXT NOT NULL,
  format TEXT NOT NULL,
  is_external INTEGER NOT NULL DEFAULT 1,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  UNIQUE(episode_id, file_path)
);
''',
      '''
CREATE TABLE download_tasks (
  id TEXT PRIMARY KEY,
  source_key TEXT NOT NULL,
  video_id TEXT NOT NULL,
  episode_id TEXT NOT NULL,
  title TEXT NOT NULL,
  target_path TEXT NOT NULL,
  status TEXT NOT NULL
    CHECK(status IN ('pending', 'running', 'paused', 'done', 'failed')),
  total_bytes INTEGER NOT NULL DEFAULT 0,
  downloaded_bytes INTEGER NOT NULL DEFAULT 0,
  total_segments INTEGER NOT NULL DEFAULT 0,
  completed_segments INTEGER NOT NULL DEFAULT 0,
  error TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  completed_at INTEGER
);
''',
      '''
CREATE TABLE download_segments (
  task_id TEXT NOT NULL REFERENCES download_tasks(id) ON DELETE CASCADE,
  segment_index INTEGER NOT NULL,
  url TEXT NOT NULL,
  range_start INTEGER,
  range_end INTEGER,
  temp_path TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK(status IN ('pending', 'running', 'done', 'failed')),
  bytes_downloaded INTEGER NOT NULL DEFAULT 0,
  checksum TEXT,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY(task_id, segment_index)
);
''',
      '''
CREATE VIRTUAL TABLE local_videos_fts USING fts5(
  title,
  original_title,
  content='local_videos',
  content_rowid='id',
  tokenize='trigram'
);
''',
      '''
CREATE TRIGGER local_videos_ai AFTER INSERT ON local_videos BEGIN
  INSERT INTO local_videos_fts(rowid, title, original_title)
  VALUES (new.id, new.title, new.original_title);
END;
''',
      '''
CREATE TRIGGER local_videos_ad AFTER DELETE ON local_videos BEGIN
  INSERT INTO local_videos_fts(
    local_videos_fts, rowid, title, original_title
  ) VALUES ('delete', old.id, old.title, old.original_title);
END;
''',
      '''
CREATE TRIGGER local_videos_au AFTER UPDATE ON local_videos BEGIN
  INSERT INTO local_videos_fts(
    local_videos_fts, rowid, title, original_title
  ) VALUES ('delete', old.id, old.title, old.original_title);
  INSERT INTO local_videos_fts(rowid, title, original_title)
  VALUES (new.id, new.title, new.original_title);
END;
''',
    ],
  ),
  DatabaseMigration(
    version: 2,
    statements: [
      "ALTER TABLE download_tasks ADD COLUMN file_name TEXT NOT NULL DEFAULT '';",
      'ALTER TABLE download_tasks ADD COLUMN cover_url TEXT;',
      "ALTER TABLE download_tasks ADD COLUMN line_name TEXT NOT NULL DEFAULT '';",
      "ALTER TABLE download_tasks ADD COLUMN episode_title TEXT NOT NULL DEFAULT '';",
      "ALTER TABLE download_tasks ADD COLUMN media_kind TEXT NOT NULL DEFAULT 'http';",
      "ALTER TABLE download_tasks ADD COLUMN source_url TEXT NOT NULL DEFAULT '';",
      "ALTER TABLE download_tasks ADD COLUMN headers_json TEXT NOT NULL DEFAULT '{}';",
      "ALTER TABLE download_tasks ADD COLUMN metadata_json TEXT NOT NULL DEFAULT '{}';",
      "ALTER TABLE download_segments ADD COLUMN headers_json TEXT NOT NULL DEFAULT '{}';",
      "ALTER TABLE download_segments ADD COLUMN kind TEXT NOT NULL DEFAULT 'segment';",
      "ALTER TABLE download_segments ADD COLUMN file_name TEXT NOT NULL DEFAULT '';",
    ],
  ),
  DatabaseMigration(
    version: 3,
    statements: [
      "ALTER TABLE download_tasks ADD COLUMN secondary_url TEXT NOT NULL DEFAULT '';",
      "ALTER TABLE download_tasks ADD COLUMN secondary_headers_json TEXT NOT NULL DEFAULT '{}';",
    ],
  ),
];

const _cacheMigrations = <DatabaseMigration>[
  DatabaseMigration(
    version: 1,
    statements: [
      '''
CREATE TABLE stream_cache (
  source_key TEXT NOT NULL,
  video_id TEXT NOT NULL,
  episode_id TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY(source_key, video_id, episode_id)
);
''',
      '''
CREATE INDEX idx_stream_cache_expiry
ON stream_cache(expires_at);
''',
    ],
  ),
  DatabaseMigration(
    version: 2,
    statements: [
      '''
CREATE TABLE category_schema_cache (
  source_key TEXT PRIMARY KEY,
  schema_json TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
''',
      '''
CREATE TABLE feed_cache (
  cache_key TEXT PRIMARY KEY,
  payload_json TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
''',
      '''
CREATE INDEX idx_feed_cache_expiry
ON feed_cache(expires_at);
''',
    ],
  ),
];
