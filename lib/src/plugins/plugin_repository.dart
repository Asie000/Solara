import 'dart:convert';

import '../data/app_database.dart';
import '../security/secret_protector.dart';
import 'plugin_models.dart';

class PluginCookie {
  const PluginCookie({
    required this.name,
    required this.value,
    required this.domain,
    required this.path,
    required this.hostOnly,
    required this.secure,
    required this.httpOnly,
    this.expiresAt,
  });

  final String name;
  final String value;
  final String domain;
  final String path;
  final bool hostOnly;
  final bool secure;
  final bool httpOnly;
  final DateTime? expiresAt;

  bool isExpired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);

  bool matches(Uri uri, DateTime now) {
    if (isExpired(now)) {
      return false;
    }
    if (secure && uri.scheme != 'https') {
      return false;
    }
    final host = uri.host.toLowerCase();
    final normalizedDomain = domain.toLowerCase().replaceFirst(
      RegExp(r'^\.'),
      '',
    );
    final hostMatches = hostOnly
        ? host == normalizedDomain
        : host == normalizedDomain || host.endsWith('.$normalizedDomain');
    if (!hostMatches) {
      return false;
    }
    final requestPath = uri.path.isEmpty ? '/' : uri.path;
    final cookiePath = path.isEmpty ? '/' : path;
    if (requestPath == cookiePath) {
      return true;
    }
    return requestPath.startsWith(
      cookiePath.endsWith('/') ? cookiePath : '$cookiePath/',
    );
  }

  Map<String, dynamic> toJs() => {
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
    'expires': expiresAt?.millisecondsSinceEpoch,
    'secure': secure,
    'httpOnly': httpOnly,
    'session': expiresAt == null,
  };
}

class PluginRepository {
  PluginRepository(this.databases, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SolaraDatabases databases;
  final DateTime Function() _clock;

  List<PluginSourceRecord> listSources() {
    final rows = databases.userData.database.select('''
SELECT *
FROM plugin_sources
WHERE deleted_at IS NULL AND enabled = 1
ORDER BY updated_at DESC
''');
    return [
      for (final row in rows)
        PluginSourceRecord(
          sourceKey: row['source_key'] as String,
          name: row['name'] as String,
          version: row['version'] as String? ?? '',
          script: row['script'] as String,
          originUrl: row['origin_url'] as String?,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at'] as int,
          ),
        ),
    ];
  }

  PluginSourceRecord? getSource(String sourceKey) {
    final rows = databases.userData.database.select(
      '''
SELECT *
FROM plugin_sources
WHERE source_key = ? AND deleted_at IS NULL
''',
      [sourceKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.single;
    return PluginSourceRecord(
      sourceKey: row['source_key'] as String,
      name: row['name'] as String,
      version: row['version'] as String? ?? '',
      script: row['script'] as String,
      originUrl: row['origin_url'] as String?,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    );
  }

  PluginSourceRecord upsertSource({
    required String sourceKey,
    required String name,
    required String version,
    required String script,
    String? originUrl,
  }) {
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.userData.database.execute(
      '''
INSERT INTO plugin_sources (
  source_key, name, version, script, origin_url, enabled, updated_at,
  deleted_at
) VALUES (?, ?, ?, ?, ?, 1, ?, NULL)
ON CONFLICT(source_key) DO UPDATE SET
  name = excluded.name,
  version = excluded.version,
  script = excluded.script,
  origin_url = excluded.origin_url,
  enabled = excluded.enabled,
  updated_at = excluded.updated_at,
  deleted_at = NULL
''',
      [sourceKey, name, version, script, originUrl, timestamp],
    );
    return PluginSourceRecord(
      sourceKey: sourceKey,
      name: name,
      version: version,
      script: script,
      originUrl: originUrl,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(timestamp),
    );
  }

  void removeSource(String sourceKey) {
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.userData.database.execute(
      '''
UPDATE plugin_sources
SET deleted_at = ?, updated_at = ?
WHERE source_key = ?
''',
      [timestamp, timestamp, sourceKey],
    );
  }

  Object? getKv(String sourceKey, String key, {Object? fallback}) {
    final rows = databases.userData.database.select(
      '''
SELECT value_json
FROM plugin_kv
WHERE source_key = ? AND key = ?
''',
      [sourceKey, key],
    );
    if (rows.isEmpty) {
      return fallback;
    }
    try {
      return jsonDecode(rows.single['value_json'] as String);
    } catch (_) {
      return fallback;
    }
  }

  void setKv(String sourceKey, String key, Object? value) {
    if (sourceKey.isEmpty || key.isEmpty || key.length > 256) {
      throw ArgumentError('Plugin KV key is invalid.');
    }
    final encoded = jsonEncode(value);
    if (encoded.length > 256 * 1024) {
      throw ArgumentError('Plugin KV value exceeds 256 KB.');
    }
    final timestamp = _clock().millisecondsSinceEpoch;
    databases.userData.database.execute(
      '''
INSERT INTO plugin_kv (source_key, key, value_json, updated_at)
VALUES (?, ?, ?, ?)
ON CONFLICT(source_key, key) DO UPDATE SET
  value_json = excluded.value_json,
  updated_at = excluded.updated_at
''',
      [sourceKey, key, encoded, timestamp],
    );
  }

  void deleteKv(String sourceKey, String key) {
    databases.userData.database.execute(
      'DELETE FROM plugin_kv WHERE source_key = ? AND key = ?',
      [sourceKey, key],
    );
  }

  List<String> listKvKeys(String sourceKey) {
    final rows = databases.userData.database.select(
      '''
SELECT key
FROM plugin_kv
WHERE source_key = ?
ORDER BY key ASC
''',
      [sourceKey],
    );
    return [for (final row in rows) row['key'] as String];
  }

  void storeCookies(String sourceKey, Uri uri, List<PluginCookie> cookies) {
    final timestamp = _clock().millisecondsSinceEpoch;
    final db = databases.userData.database;
    db.execute('BEGIN IMMEDIATE;');
    try {
      for (final cookie in cookies) {
        if (cookie.name.isEmpty) {
          continue;
        }
        if (cookie.isExpired(_clock())) {
          db.execute(
            '''
DELETE FROM plugin_cookies
WHERE source_key = ? AND name = ? AND domain = ? AND path = ?
''',
            [sourceKey, cookie.name, cookie.domain, cookie.path],
          );
          continue;
        }
        db.execute(
          '''
INSERT INTO plugin_cookies (
  source_key, name, value, domain, path, expires_at, secure, http_only,
  host_only, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(source_key, name, domain, path) DO UPDATE SET
  value = excluded.value,
  expires_at = excluded.expires_at,
  secure = excluded.secure,
  http_only = excluded.http_only,
  host_only = excluded.host_only,
  updated_at = excluded.updated_at
''',
          [
            sourceKey,
            cookie.name,
            protectSecret(cookie.value),
            cookie.domain,
            cookie.path,
            cookie.expiresAt?.millisecondsSinceEpoch,
            cookie.secure ? 1 : 0,
            cookie.httpOnly ? 1 : 0,
            cookie.hostOnly ? 1 : 0,
            timestamp,
          ],
        );
      }
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  List<PluginCookie> cookiesForUrl(String sourceKey, Uri uri) {
    final rows = databases.userData.database.select(
      'SELECT * FROM plugin_cookies WHERE source_key = ?',
      [sourceKey],
    );
    final now = _clock();
    final result = <PluginCookie>[];
    for (final row in rows) {
      final expires = row['expires_at'] as int?;
      final cookie = PluginCookie(
        name: row['name'] as String,
        value: unprotectSecret(row['value'] as String),
        domain: row['domain'] as String,
        path: row['path'] as String,
        expiresAt: expires == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(expires),
        secure: (row['secure'] as int? ?? 0) == 1,
        httpOnly: (row['http_only'] as int? ?? 0) == 1,
        hostOnly: (row['host_only'] as int? ?? 1) == 1,
      );
      if (cookie.matches(uri, now)) {
        result.add(cookie);
      }
    }
    result.sort((a, b) => b.path.length.compareTo(a.path.length));
    return result;
  }

  String? cookieHeaderFor(String sourceKey, Uri uri) {
    final cookies = cookiesForUrl(sourceKey, uri);
    if (cookies.isEmpty) {
      return null;
    }
    return cookies.map((cookie) => '${cookie.name}=${cookie.value}').join('; ');
  }

  void replaceRawCookies(
    String sourceKey, {
    required Uri scopeUri,
    required String domain,
    required String rawHeader,
  }) {
    clearCookies(sourceKey);
    final value = rawHeader.trim();
    if (value.isEmpty) {
      return;
    }
    final rawDomain = domain.trim().toLowerCase();
    final hostOnly = rawDomain.isEmpty || !rawDomain.startsWith('.');
    final normalizedDomain = rawDomain.isEmpty
        ? scopeUri.host.toLowerCase()
        : rawDomain.replaceFirst(RegExp(r'^\.'), '');
    final cookies = <PluginCookie>[];
    for (final part in value.split(';')) {
      final item = part.trim();
      final separator = item.indexOf('=');
      if (separator <= 0) {
        continue;
      }
      final name = item.substring(0, separator).trim();
      final cookieValue = item.substring(separator + 1).trim();
      if (name.isEmpty) {
        continue;
      }
      cookies.add(
        PluginCookie(
          name: name,
          value: cookieValue,
          domain: normalizedDomain,
          path: '/',
          hostOnly: hostOnly,
          secure: false,
          httpOnly: false,
        ),
      );
    }
    if (cookies.isNotEmpty) {
      storeCookies(sourceKey, scopeUri, cookies);
    }
  }

  void deleteCookiesForUrl(String sourceKey, Uri uri) {
    final cookies = cookiesForUrl(sourceKey, uri);
    if (cookies.isEmpty) {
      return;
    }
    final db = databases.userData.database;
    db.execute('BEGIN IMMEDIATE;');
    try {
      for (final cookie in cookies) {
        db.execute(
          '''
DELETE FROM plugin_cookies
WHERE source_key = ? AND name = ? AND domain = ? AND path = ?
''',
          [sourceKey, cookie.name, cookie.domain, cookie.path],
        );
      }
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  void clearCookies(String sourceKey) {
    databases.userData.database.execute(
      'DELETE FROM plugin_cookies WHERE source_key = ?',
      [sourceKey],
    );
  }
}
