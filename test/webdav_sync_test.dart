import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/data/library_repository.dart';
import 'package:solara/src/discovery/pinned_category_repository.dart';
import 'package:solara/src/sync/webdav_sync.dart';

void main() {
  test('WebDAV sync merges with LWW and uploads through atomic MOVE', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final files = <String, Uint8List>{};
    final collections = <String>{'/dav', '/dav/Solara'};
    var movedAtomically = false;
    server.listen((request) async {
      final expectedAuth = 'Basic ${base64Encode(utf8.encode('sync:secret'))}';
      if (request.headers.value(HttpHeaders.authorizationHeader) !=
          expectedAuth) {
        request.response.statusCode = HttpStatus.unauthorized;
        await request.drain<void>();
        await request.response.close();
        return;
      }
      final path = request.uri.path;
      final response = request.response;
      switch (request.method) {
        case 'MKCOL':
          await request.drain<void>();
          if (collections.add(path)) {
            response.statusCode = HttpStatus.created;
          } else {
            response.statusCode = HttpStatus.methodNotAllowed;
          }
        case 'GET':
          final bytes = files[path];
          if (bytes == null) {
            response.statusCode = HttpStatus.notFound;
          } else {
            response.contentLength = bytes.length;
            response.add(bytes);
          }
        case 'PUT':
          final builder = BytesBuilder(copy: false);
          await for (final chunk in request) {
            builder.add(chunk);
          }
          files[path] = builder.takeBytes();
          response.statusCode = HttpStatus.created;
        case 'MOVE':
          await request.drain<void>();
          final destination = Uri.parse(request.headers.value('destination')!)
              .path;
          final bytes = files.remove(path);
          if (bytes == null) {
            response.statusCode = HttpStatus.notFound;
          } else {
            files[destination] = bytes;
            movedAtomically = true;
            response.statusCode = HttpStatus.noContent;
          }
        case 'DELETE':
          await request.drain<void>();
          files.remove(path);
          response.statusCode = HttpStatus.noContent;
        default:
          response.statusCode = HttpStatus.methodNotAllowed;
      }
      await response.close();
    });

    final root = Directory.systemTemp.createTempSync('solara-sync-test-');
    addTearDown(() {
      if (root.existsSync()) {
        root.deleteSync(recursive: true);
      }
    });
    final deviceA = SolaraDatabases.open(p.join(root.path, 'a'));
    final deviceB = SolaraDatabases.open(p.join(root.path, 'b'));
    addTearDown(deviceA.dispose);
    addTearDown(deviceB.dispose);
    final repoA = LibraryRepository(deviceA);
    final repoB = LibraryRepository(deviceB);
    final syncA = WebDavSyncService(
      databases: deviceA,
      rootDirectory: p.join(root.path, 'a'),
    );
    final syncB = WebDavSyncService(
      databases: deviceB,
      rootDirectory: p.join(root.path, 'b'),
    );
    final config = WebDavSyncConfig(
      baseUrl: 'http://${server.address.address}:${server.port}/dav',
      remotePath: '/Solara',
      username: 'sync',
      password: 'secret',
    );

    final folderId = await repoA.registerFolder(
      path: p.join(root.path, 'media'),
      name: '电影',
      now: DateTime.fromMillisecondsSinceEpoch(100000),
    );
    await repoA.saveRemoteWatchProgress(
      sourceKey: 'source',
      videoKey: 'video',
      episodeKey: 'episode',
      title: '测试影片',
      episodeTitle: '第一集',
      lineName: '线路一',
      positionMs: 1000,
      durationMs: 10000,
      now: DateTime.fromMillisecondsSinceEpoch(100000),
    );
    PinnedCategoryRepository(deviceA).pin(
      sourceKey: 'local',
      label: '置顶',
      entryType: 'category',
      params: const {'kind': 'movie'},
      now: DateTime.fromMillisecondsSinceEpoch(100000),
    );

    final first = await syncA.sync(config);
    expect(first.remoteExisted, isFalse);
    expect(movedAtomically, isTrue);
    final remotePath = '/dav/Solara/solara_user_data.db';
    expect(files, contains(remotePath));

    final initialB = await syncB.sync(config);
    expect(initialB.remoteExisted, isTrue);
    expect(initialB.changesByTable['folders'], 1);
    expect(initialB.changesByTable['watch_history'], 1);
    expect(initialB.changesByTable['pinned_categories'], 1);
    expect((await repoB.listFolders()).single.name, '电影');
    expect(
      (await repoB.getRemoteProgress(
        sourceKey: 'source',
        videoKey: 'video',
        episodeKey: 'episode',
      ))?.positionMs,
      1000,
    );

    await repoB.saveRemoteWatchProgress(
      sourceKey: 'source',
      videoKey: 'video',
      episodeKey: 'episode',
      title: '测试影片',
      episodeTitle: '第一集',
      lineName: '线路二',
      positionMs: 2000,
      durationMs: 10000,
      now: DateTime.fromMillisecondsSinceEpoch(200000),
    );
    deviceB.userData.database.execute('''
INSERT INTO favorite_items (
  item_type, item_id, source_key, title, subtitle, payload_json,
  created_at, updated_at, deleted_at
) VALUES ('video', 'b-only', 'source', 'B 端收藏', '', '{}', 200000, 200000, NULL)
''');
    await syncB.sync(config);
    expect(files[remotePath], isNotNull);

    await repoA.saveRemoteWatchProgress(
      sourceKey: 'source',
      videoKey: 'video',
      episodeKey: 'episode',
      title: '测试影片',
      episodeTitle: '第一集',
      lineName: '线路三',
      positionMs: 5000,
      durationMs: 10000,
      now: DateTime.fromMillisecondsSinceEpoch(300000),
    );
    final mergedA = await syncA.sync(config);
    expect(mergedA.totalChanges, greaterThanOrEqualTo(1));
    expect(
      (await repoA.getRemoteProgress(
        sourceKey: 'source',
        videoKey: 'video',
        episodeKey: 'episode',
      ))?.positionMs,
      5000,
      reason: 'newer local progress must win',
    );
    final favorite = deviceA.userData.database.select(
      "SELECT title FROM favorite_items WHERE item_id = 'b-only'",
    );
    expect(favorite.single['title'], 'B 端收藏');

    await syncB.sync(config);
    final watch = deviceB.userData.database.select(
      "SELECT position_ms, last_line_name FROM watch_history WHERE video_key = 'source:video:episode'",
    );
    expect(watch.single['position_ms'], 5000);
    expect(watch.single['last_line_name'], '线路三');

    await repoA.removeFolder(
      folderId,
      now: DateTime.fromMillisecondsSinceEpoch(400000),
    );
    await syncA.sync(config);
    await syncB.sync(config);
    expect(await repoB.listFolders(), isEmpty);
    expect(
      deviceB.userData.database
          .select(
            'SELECT COUNT(*) AS count FROM folders WHERE deleted_at IS NOT NULL',
          )
          .single['count'],
      1,
    );
  });
}
