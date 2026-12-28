import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../data/app_database.dart';
import '../discovery/remote_file_models.dart';
import '../discovery/webdav_client.dart';
import '../security/secret_protector.dart';

class WebDavSyncConfig {
  const WebDavSyncConfig({
    required this.baseUrl,
    this.username = '',
    this.password = '',
    this.bearerToken = '',
    this.remotePath = '/Solara',
  });

  final String baseUrl;
  final String username;
  final String password;
  final String bearerToken;
  final String remotePath;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      Uri.tryParse(baseUrl.trim())?.hasScheme == true;

  WebDavSyncConfig copyWith({
    String? baseUrl,
    String? username,
    String? password,
    String? bearerToken,
    String? remotePath,
  }) {
    return WebDavSyncConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      bearerToken: bearerToken ?? this.bearerToken,
      remotePath: remotePath ?? this.remotePath,
    );
  }

  Map<String, dynamic> toJson() => {
    'baseUrl': baseUrl,
    'username': username,
    'password': protectSecret(password),
    'bearerToken': protectSecret(bearerToken),
    'remotePath': normalizeRemotePath(remotePath),
  };

  factory WebDavSyncConfig.fromJson(Map<String, dynamic> json) {
    return WebDavSyncConfig(
      baseUrl: json['baseUrl'] as String? ?? '',
      username: json['username'] as String? ?? '',
      password: unprotectSecret(json['password'] as String? ?? ''),
      bearerToken: unprotectSecret(json['bearerToken'] as String? ?? ''),
      remotePath: normalizeRemotePath(
        json['remotePath'] as String? ?? '/Solara',
      ),
    );
  }
}

class SyncResult {
  const SyncResult({
    required this.remoteExisted,
    required this.downloadedBytes,
    required this.uploadedBytes,
    required this.changesByTable,
  });

  final bool remoteExisted;
  final int downloadedBytes;
  final int uploadedBytes;
  final Map<String, int> changesByTable;

  int get totalChanges =>
      changesByTable.values.fold(0, (total, value) => total + value);
}

class SyncStatus {
  const SyncStatus({required this.stage, required this.message});

  final String stage;
  final String message;
}

class WebDavSyncService {
  WebDavSyncService({
    required this.databases,
    required this.rootDirectory,
    this.httpClient,
  });

  final SolaraDatabases databases;
  final String rootDirectory;
  final HttpClient? httpClient;
  bool _running = false;

  bool get isRunning => _running;

  Future<SyncResult> sync(
    WebDavSyncConfig config, {
    void Function(SyncStatus status)? onStatus,
  }) async {
    if (_running) {
      throw StateError('同步任务正在进行中');
    }
    if (!config.isConfigured) {
      throw ArgumentError('WebDAV 同步地址未配置');
    }
    _running = true;
    final client = WebDavClient(
      config: WebDavSourceConfig(
        sourceKey: 'webdav-sync',
        name: 'WebDAV 同步',
        baseUrl: config.baseUrl.trim(),
        rootPath: normalizeRemotePath(config.remotePath),
        username: config.username,
        password: config.password,
        bearerToken: config.bearerToken,
      ),
      httpClient: httpClient,
    );
    final workDirectory = Directory(
      p.join(
        rootDirectory,
        '.sync',
        DateTime.now().microsecondsSinceEpoch.toString(),
      ),
    );
    try {
      await workDirectory.create(recursive: true);
      final localPath = p.join(rootDirectory, databases.userData.kind.fileName);
      final remoteUri = client.uriForPath('/solara_user_data.db');
      final downloadedPath = p.join(workDirectory.path, 'remote.db');
      final snapshotPath = p.join(workDirectory.path, 'upload.db');
      final userDatabase = databases.userData.database;

      _status(onStatus, 'prepare', '检查本地数据库');
      userDatabase.execute('PRAGMA wal_checkpoint(TRUNCATE);');

      _status(onStatus, 'download', '下载远端数据');
      final remoteExisted = await client.download(remoteUri, downloadedPath);
      final downloadedBytes = remoteExisted
          ? await File(downloadedPath).length()
          : 0;

      final changes = <String, int>{};
      if (remoteExisted) {
        _status(onStatus, 'merge', '合并远端变更');
        _validateRemoteDatabase(downloadedPath, userDatabase);
        final merged = _mergeRemote(userDatabase, downloadedPath);
        changes.addAll(merged);
      }

      _status(onStatus, 'snapshot', '生成上传快照');
      userDatabase.execute('PRAGMA wal_checkpoint(TRUNCATE);');
      final localFile = File(localPath);
      if (!localFile.existsSync()) {
        throw StateError('找不到用户数据库文件：$localPath');
      }
      await localFile.copy(snapshotPath);
      _verifySnapshot(snapshotPath);
      final snapshot = File(snapshotPath);
      final uploadedBytes = await snapshot.length();

      _status(onStatus, 'upload', '上传合并后的数据');
      await client.ensureRemotePath('/');
      final temporaryName =
          'solara_user_data.db.upload-'
          '${DateTime.now().millisecondsSinceEpoch}.tmp';
      final temporaryUri = client.uriForPath('/$temporaryName');
      await client.upload(temporaryUri, snapshot);
      try {
        await client.move(temporaryUri, remoteUri, overwrite: true);
      } catch (_) {
        try {
          await client.delete(temporaryUri);
        } catch (_) {
          // Keep the original error from MOVE.
        }
        rethrow;
      }
      _status(onStatus, 'done', '同步完成');
      return SyncResult(
        remoteExisted: remoteExisted,
        downloadedBytes: downloadedBytes,
        uploadedBytes: uploadedBytes,
        changesByTable: changes,
      );
    } finally {
      _running = false;
      client.close();
      if (await workDirectory.exists()) {
        await workDirectory.delete(recursive: true);
      }
    }
  }

  Map<String, int> _mergeRemote(Database database, String remotePath) {
    database.execute('ATTACH DATABASE ? AS remote', [remotePath]);
    final changes = <String, int>{};
    try {
      final remoteTables = {
        for (final row in database.select(
          "SELECT name FROM remote.sqlite_master WHERE type = 'table'",
        ))
          row['name'] as String,
      };
      for (final spec in _mergeSpecs) {
        if (!remoteTables.contains(spec.table)) {
          continue;
        }
        database.execute(spec.upsertSql);
        changes[spec.table] =
            database.select('SELECT changes() AS count').single['count'] as int;
      }
      return changes;
    } finally {
      database.execute('DETACH DATABASE remote');
    }
  }

  void _validateRemoteDatabase(String path, Database current) {
    final remote = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      final integrity = remote.select('PRAGMA quick_check');
      if (integrity.isEmpty ||
          integrity.first.values.first.toString().toLowerCase() != 'ok') {
        throw StateError('远端数据库完整性检查失败');
      }
      final remoteVersion =
          remote.select('PRAGMA user_version').single.values.first as int;
      final localVersion =
          current.select('PRAGMA user_version').single.values.first as int;
      if (remoteVersion > localVersion) {
        throw StateError('远端数据库版本 $remoteVersion 高于本机版本 $localVersion');
      }
    } finally {
      remote.close();
    }
  }

  void _verifySnapshot(String path) {
    final snapshot = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      final result = snapshot.select('PRAGMA quick_check');
      if (result.isEmpty ||
          result.first.values.first.toString().toLowerCase() != 'ok') {
        throw StateError('上传快照完整性检查失败');
      }
    } finally {
      snapshot.close();
    }
  }

  static void _status(
    void Function(SyncStatus status)? callback,
    String stage,
    String message,
  ) {
    callback?.call(SyncStatus(stage: stage, message: message));
  }
}

class _MergeSpec {
  const _MergeSpec(this.table, this.upsertSql);

  final String table;
  final String upsertSql;
}

const _mergeSpecs = <_MergeSpec>[
  _MergeSpec('folders', '''
INSERT INTO main.folders (
  id, path, name, is_demo, added_at, last_scanned_at, updated_at, deleted_at
)
SELECT
  id, path, name, is_demo, added_at, last_scanned_at, updated_at, deleted_at
FROM remote.folders AS src
WHERE true
ON CONFLICT(id) DO UPDATE SET
  path = excluded.path,
  name = excluded.name,
  is_demo = excluded.is_demo,
  added_at = excluded.added_at,
  last_scanned_at = excluded.last_scanned_at,
  updated_at = excluded.updated_at,
  deleted_at = excluded.deleted_at
WHERE excluded.updated_at > folders.updated_at
'''),
  _MergeSpec('favorite_items', '''
INSERT INTO main.favorite_items (
  id, item_type, item_id, source_key, title, subtitle, cover_path,
  payload_json, created_at, updated_at, deleted_at
)
SELECT
  id, item_type, item_id, source_key, title, subtitle, cover_path,
  payload_json, created_at, updated_at, deleted_at
FROM remote.favorite_items AS src
WHERE true
ON CONFLICT(id) DO UPDATE SET
  item_type = excluded.item_type,
  item_id = excluded.item_id,
  source_key = excluded.source_key,
  title = excluded.title,
  subtitle = excluded.subtitle,
  cover_path = excluded.cover_path,
  payload_json = excluded.payload_json,
  created_at = excluded.created_at,
  updated_at = excluded.updated_at,
  deleted_at = excluded.deleted_at
WHERE excluded.updated_at > favorite_items.updated_at
'''),
  _MergeSpec('watch_history', '''
INSERT INTO main.watch_history (
  id, video_key, video_id, source_key, episode_id, title, episode_title,
  cover_path, last_line_name, position_ms, duration_ms, watched_at,
  updated_at, deleted_at
)
SELECT
  id, video_key, video_id, source_key, episode_id, title, episode_title,
  cover_path, last_line_name, position_ms, duration_ms, watched_at,
  updated_at, deleted_at
FROM remote.watch_history AS src
WHERE true
ON CONFLICT(id) DO UPDATE SET
  video_key = excluded.video_key,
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
  deleted_at = excluded.deleted_at
WHERE excluded.updated_at > watch_history.updated_at
'''),
  _MergeSpec('episode_progress', '''
INSERT INTO main.episode_progress (
  video_key, video_id, source_key, episode_id, position_ms, duration_ms,
  last_line_name, updated_at, deleted_at
)
SELECT
  video_key, video_id, source_key, episode_id, position_ms, duration_ms,
  last_line_name, updated_at, deleted_at
FROM remote.episode_progress AS src
WHERE true
ON CONFLICT(video_key) DO UPDATE SET
  video_id = excluded.video_id,
  source_key = excluded.source_key,
  episode_id = excluded.episode_id,
  position_ms = excluded.position_ms,
  duration_ms = excluded.duration_ms,
  last_line_name = excluded.last_line_name,
  updated_at = excluded.updated_at,
  deleted_at = excluded.deleted_at
WHERE excluded.updated_at > episode_progress.updated_at
'''),
  _MergeSpec('pinned_categories', '''
INSERT INTO main.pinned_categories (
  id, source_key, label, entry_type, params_json, sort_order, updated_at,
  deleted_at
)
SELECT
  id, source_key, label, entry_type, params_json, sort_order, updated_at,
  deleted_at
FROM remote.pinned_categories AS src
WHERE true
ON CONFLICT(id) DO UPDATE SET
  source_key = excluded.source_key,
  label = excluded.label,
  entry_type = excluded.entry_type,
  params_json = excluded.params_json,
  sort_order = excluded.sort_order,
  updated_at = excluded.updated_at,
  deleted_at = excluded.deleted_at
WHERE excluded.updated_at > pinned_categories.updated_at
'''),
];
