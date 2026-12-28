import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/proxy/hls_rewriter.dart';
import 'package:solara/src/proxy/stream_proxy.dart';

void main() {
  late HttpServer upstream;
  late StreamProxyService proxy;
  late HttpClient client;
  final seenHeaders = <String, Map<String, String>>{};
  var adRequested = false;

  setUp(() async {
    seenHeaders.clear();
    adRequested = false;
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      final headers = <String, String>{};
      request.headers.forEach((name, values) {
        headers[name] = values.join(',');
      });
      seenHeaders[request.uri.path] = headers;
      final response = request.response;
      switch (request.uri.path) {
        case '/video.mp4':
          response.headers.set('accept-ranges', 'bytes');
          response.headers.contentType = ContentType('video', 'mp4');
          final range = request.headers.value('range');
          if (range == 'bytes=2-5') {
            response.statusCode = HttpStatus.partialContent;
            response.headers.set('content-range', 'bytes 2-5/10');
            response.contentLength = 4;
            if (request.method != 'HEAD') {
              response.add([2, 3, 4, 5]);
            }
          } else {
            response.contentLength = 10;
            if (request.method != 'HEAD') {
              response.add([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
            }
          }
        case '/redirect.mp4':
          response.statusCode = HttpStatus.found;
          response.headers.set('location', '/video.mp4');
        case '/hls/playlist.m3u8':
          response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          );
          response.write(
            '#EXTM3U\n'
            '#EXT-X-VERSION:3\n'
            '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
            '#EXTINF:4,\n'
            'seg-1.ts\n'
            '#EXTINF:4,\n'
            'ads/ad-1.ts\n'
            '#EXTINF:4,\n'
            '/hls/seg-3.ts\n'
            '#EXT-X-ENDLIST',
          );
        case '/hls/key.bin':
          response.add([9, 8, 7]);
        case '/hls/seg-1.ts':
          response.add(utf8.encode('segment-one'));
        case '/hls/seg-3.ts':
          response.add(utf8.encode('segment-three'));
        case '/hls/ads/ad-1.ts':
          adRequested = true;
          response.statusCode = 418;
        default:
          response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });

    proxy = StreamProxyService();
    await proxy.start();
    client = HttpClient()..autoUncompress = false;
  });

  tearDown(() async {
    client.close(force: true);
    await proxy.dispose();
    await upstream.close(force: true);
  });

  Uri upstreamUri(String path) => Uri(
    scheme: 'http',
    host: InternetAddress.loopbackIPv4.address,
    port: upstream.port,
    path: path,
  );

  test(
    'injects headers and passes Range responses through unchanged',
    () async {
      final registered = await proxy.register(
        upstreamUri: upstreamUri('/video.mp4'),
        headers: const {
          'Referer': 'https://example.test/watch',
          'User-Agent': 'Solara-Test-Agent',
          'X-Playback-Token': 'secret',
        },
      );
      final request = await client.getUrl(registered.proxyUri);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=2-5');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (buffer, chunk) => buffer..addAll(chunk),
      );

      expect(response.statusCode, HttpStatus.partialContent);
      expect(response.headers.value('content-range'), 'bytes 2-5/10');
      expect(response.headers.value('accept-ranges'), 'bytes');
      expect(response.headers.value('access-control-allow-origin'), isNull);
      expect(bytes, [2, 3, 4, 5]);
      expect(
        seenHeaders['/video.mp4']?['referer'],
        'https://example.test/watch',
      );
      expect(seenHeaders['/video.mp4']?['user-agent'], 'Solara-Test-Agent');
      expect(seenHeaders['/video.mp4']?['x-playback-token'], 'secret');
      expect(seenHeaders['/video.mp4']?['range'], 'bytes=2-5');
      expect(seenHeaders['/video.mp4']?['accept-encoding'], 'identity');
    },
  );

  test(
    'handles HEAD and follows redirects while retaining injected headers',
    () async {
      final registered = await proxy.register(
        upstreamUri: upstreamUri('/redirect.mp4'),
        headers: const {'Referer': 'https://redirect.test/'},
      );
      final request = await client.openUrl('HEAD', registered.proxyUri);
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (buffer, chunk) => buffer..addAll(chunk),
      );
      expect(response.statusCode, HttpStatus.ok);
      expect(response.headers.contentLength, 10);
      expect(bytes, isEmpty);
      expect(seenHeaders['/video.mp4']?['referer'], 'https://redirect.test/');
    },
  );

  test(
    'rewrites HLS URIs, propagates headers and filters configured ad segments',
    () async {
      final registered = await proxy.register(
        upstreamUri: upstreamUri('/hls/playlist.m3u8'),
        headers: const {
          'Referer': 'https://hls.test/',
          'X-Hls-Auth': 'media-token',
        },
        rewriteHls: true,
        adSegmentPatterns: const [r'(^|/)ads?/'],
      );
      expect(RegExp(r'(^|/)ads?/').hasMatch('ads/ad-1.ts'), isTrue);
      expect(registered.token.adSegmentPatterns, [r'(^|/)ads?/']);
      final request = await client.getUrl(registered.proxyUri);
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();

      expect(
        response.headers.contentType?.mimeType,
        'application/vnd.apple.mpegurl',
      );
      expect(text, isNot(contains('ads/ad-1.ts')));
      expect(text, contains('http://127.0.0.1:${proxy.port}/proxy/'));

      final keyUri = RegExp(r'#EXT-X-KEY:.*URI="([^"]+)"')
          .firstMatch(text)!
          .group(1)!;
      final mediaLines = text
          .split('\n')
          .where((line) => line.startsWith('http://'))
          .toList();
      expect(mediaLines, hasLength(2));

      final keyResponse = await (await client.getUrl(Uri.parse(keyUri)))
          .close();
      final keyBytes = await keyResponse.fold<List<int>>(
        [],
        (buffer, chunk) => buffer..addAll(chunk),
      );
      expect(keyBytes, [9, 8, 7]);
      expect(seenHeaders['/hls/key.bin']?['x-hls-auth'], 'media-token');

      final segmentResponse = await (await client.getUrl(
        Uri.parse(mediaLines.first),
      )).close();
      expect(await utf8.decoder.bind(segmentResponse).join(), 'segment-one');
      expect(seenHeaders['/hls/seg-1.ts']?['referer'], 'https://hls.test/');
      expect(adRequested, isFalse);
    },
  );

  test('rejects unknown tokens and only exposes loopback health', () async {
    final unknown = await client.getUrl(
      proxy.baseUri!.replace(path: '/proxy/not-a-token'),
    );
    final response = await unknown.close();
    await response.drain<void>();
    expect(response.statusCode, HttpStatus.notFound);

    final health = await (await client.getUrl(
      proxy.baseUri!.replace(path: '/health'),
    )).close();
    expect(jsonDecode(await utf8.decoder.bind(health).join()), {
      'status': 'ok',
      'tokens': 0,
    });
  });

  test('HLS rewriter filters matching media lines directly', () {
    var count = 0;
    final result = rewriteHlsPlaylist(
      playlist: '#EXTM3U\nseg-1.ts\nads/ad-1.ts\n/hls/seg-3.ts\n',
      upstreamUri: Uri.parse('https://example.test/hls/playlist.m3u8'),
      registerToken: (uri, {required playlist}) {
        count++;
        return Uri.parse('http://127.0.0.1/$count');
      },
      adSegmentPatterns: const [r'(^|/)ads?/'],
    );
    expect(result, contains('http://127.0.0.1/1'));
    expect(result, contains('http://127.0.0.1/2'));
    expect(count, 2);
  });
}
