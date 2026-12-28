import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/discovery/alist_source.dart';
import 'package:solara/src/discovery/remote_file_models.dart';
import 'package:solara/src/discovery/webdav_source.dart';

void main() {
  test(
    'WebDAV source lists directories, filters files and resolves playback',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seenAuthorization = <String?>[];
      final seenMethods = <String>[];

      server.listen((request) async {
        seenMethods.add(request.method);
        seenAuthorization.add(
          request.headers.value(HttpHeaders.authorizationHeader),
        );
        await request.drain<void>();
        final response = request.response;
        if (request.method != 'PROPFIND') {
          response.statusCode = HttpStatus.methodNotAllowed;
          await response.close();
          return;
        }
        final path = request.uri.path;
        if (path == '/dav/media' || path == '/dav/media/') {
          response.statusCode = 207;
          response.headers.contentType = ContentType(
            'application',
            'xml',
            charset: 'utf-8',
          );
          response.write('''
<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/media/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/media/%E5%8A%A8%E7%94%BB/</d:href>
    <d:propstat><d:prop><d:displayname>动画</d:displayname><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/media/demo.mp4</d:href>
    <d:propstat><d:prop>
      <d:displayname>demo.mp4</d:displayname>
      <d:getcontentlength>1048576</d:getcontentlength>
      <d:getcontenttype>video/mp4</d:getcontenttype>
      <d:getlastmodified>Mon, 01 Jan 2024 00:00:00 GMT</d:getlastmodified>
      <d:resourcetype/>
    </d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/media/notes.txt</d:href>
    <d:propstat><d:prop><d:resourcetype/></d:prop></d:propstat>
  </d:response>
</d:multistatus>
''');
        } else if (path == '/dav/media/%E5%8A%A8%E7%94%BB' ||
            path == '/dav/media/%E5%8A%A8%E7%94%BB/') {
          response.statusCode = 207;
          response.headers.contentType = ContentType(
            'application',
            'xml',
            charset: 'utf-8',
          );
          response.write('''
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/media/%E5%8A%A8%E7%94%BB/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/media/%E5%8A%A8%E7%94%BB/ep1.mkv</d:href>
    <d:propstat><d:prop><d:displayname>ep1.mkv</d:displayname><d:getcontentlength>12</d:getcontentlength><d:resourcetype/></d:prop></d:propstat>
  </d:response>
</d:multistatus>
''');
        } else {
          response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      final config = WebDavSourceConfig(
        sourceKey: 'webdav-test',
        name: '测试 WebDAV',
        baseUrl: 'http://${server.address.address}:${server.port}/dav',
        rootPath: '/media',
        username: 'alice',
        password: 'secret',
      );
      final source = WebDavSource(config: config);
      addTearDown(source.close);

      final root = await source.getCategory(categoryId: 'files');
      expect(root.items, hasLength(2));
      expect(root.items.first.isDirectory, isTrue);
      expect(root.items.first.title, '动画');
      expect(root.items.first.payload['directoryPath'], '/动画');
      expect(root.items.last.title, 'demo.mp4');
      expect(root.items.last.author, contains('1.0 MB'));

      final nested = await source.getCategory(
        categoryId: 'files',
        path: root.items.first.payload['directoryPath'] as String,
      );
      expect(nested.items.single.title, 'ep1.mkv');

      final stream = await source.resolveStream(
        RemoteFileEntry(
          name: 'demo.mp4',
          path: '/demo.mp4',
          isDirectory: false,
        ),
      );
      expect(stream.uri.toString(), endsWith('/dav/media/demo.mp4'));
      expect(stream.headers, contains('authorization'));
      expect(seenMethods.every((method) => method == 'PROPFIND'), isTrue);
      expect(
        seenAuthorization.every((header) => header == 'Basic YWxpY2U6c2VjcmV0'),
        isTrue,
      );
    },
  );

  test('Alist source lists paged directories and resolves raw stream URL', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final listPayloads = <Map<String, dynamic>>[];
    final seenAuthorization = <String?>[];

    server.listen((request) async {
      seenAuthorization.add(
        request.headers.value(HttpHeaders.authorizationHeader),
      );
      if (request.method != 'POST') {
        request.response.statusCode = HttpStatus.methodNotAllowed;
        await request.response.close();
        return;
      }
      final rawBody = await utf8.decoder.bind(request).join();
      final json = Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
      if (request.uri.path == '/api/fs/list') {
        listPayloads.add(json);
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'code': 200,
            'data': {
              'content': [
                {
                  'name': '电影',
                  'size': 0,
                  'is_dir': true,
                  'modified': '2024-01-02T03:04:05Z',
                  'type': '',
                  'thumb': '',
                },
                {
                  'name': 'movie.mp4',
                  'size': 987654,
                  'is_dir': false,
                  'modified': '2024-01-02T03:04:05Z',
                  'type': 'video/mp4',
                  'thumb': '/api/fs/thumb?path=movie.mp4',
                },
                {
                  'name': 'readme.txt',
                  'size': 10,
                  'is_dir': false,
                  'type': 'text/plain',
                },
              ],
              'total': 101,
            },
          }),
        );
      } else if (request.uri.path == '/api/fs/get') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'code': 200,
            'data': {
              'name': 'movie.mp4',
              'size': 987654,
              'is_dir': false,
              'type': 'video/mp4',
              'raw_url': '/d/电影/movie.mp4?sign=abc',
            },
          }),
        );
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });

    final config = AlistSourceConfig(
      sourceKey: 'alist-test',
      name: '测试 Alist',
      baseUrl: 'http://${server.address.address}:${server.port}',
      rootPath: '/media',
      token: 'token-123',
    );
    final source = AlistSource(config: config);
    addTearDown(source.close);

    final page = await source.getCategory(categoryId: 'files', page: 1);
    expect(page.items, hasLength(2));
    expect(page.hasMore, isTrue);
    expect(page.nextPage, 2);
    expect(page.items.first.isDirectory, isTrue);
    expect(page.items.first.payload['directoryPath'], '/电影');
    expect(page.items.last.title, 'movie.mp4');
    expect(
      page.items.last.coverUrl,
      'http://${server.address.address}:${server.port}/api/fs/thumb?path=movie.mp4',
    );
    expect(listPayloads.single['path'], '/media');
    expect(listPayloads.single['page'], 1);

    final stream = await source.resolveStream(
      remoteEntryFromCard(page.items.last, 'alist-test'),
    );
    expect(
      stream.uri.toString(),
      'http://${server.address.address}:${server.port}/d/%E7%94%B5%E5%BD%B1/movie.mp4?sign=abc',
    );
    expect(stream.fileName, 'movie.mp4');
    expect(stream.isHls, isFalse);
    expect(seenAuthorization.every((value) => value == 'token-123'), isTrue);
  });

  test('remote card payload preserves directory and file metadata', () {
    final card = remoteEntryToCard(
      sourceKey: 'remote',
      kind: RemoteSourceKind.webdav,
      entry: RemoteFileEntry(
        name: 'film.mkv',
        path: '/电影/film.mkv',
        isDirectory: false,
        size: 2048,
        modifiedAt: DateTime.utc(2025, 1, 2),
        contentType: 'video/x-matroska',
      ),
    );
    expect(card.isDirectory, isFalse);
    expect(card.payload['remotePath'], '/电影/film.mkv');
    expect(card.payload['remoteKind'], 'webdav');
    expect(remoteEntryFromCard(card, 'remote').size, 2048);
    expect(normalizeRemotePath('/a/../b//c'), '/b/c');
  });
}
