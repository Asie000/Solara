import 'dart:io';

import 'package:solara/src/discovery/bilibili_client.dart';
import 'package:solara/src/proxy/stream_proxy.dart';

Future<void> main() async {
  final client = BilibiliClient();
  try {
    final popular = await client.popular();
    if (popular.isEmpty) {
      throw StateError('popular feed returned no items');
    }
    stdout.writeln('popular: ${popular.length} · ${popular.first.title}');

    final region = await client.region(rid: 1);
    if (region.isEmpty) {
      throw StateError('region feed returned no items');
    }
    stdout.writeln('region(1): ${region.length} · ${region.first.title}');

    final detail = await client.detail(popular.first.bvid);
    if (detail == null || detail.pages.isEmpty) {
      throw StateError('detail returned no playable pages');
    }
    stdout.writeln(
      'detail: ${detail.title} · ${detail.pages.length} page(s) · '
      'cid=${detail.pages.first.cid}',
    );

    final playback = await client.playback(
      bvid: detail.bvid,
      cid: detail.pages.first.cid,
      quality: 80,
      dash: false,
    );
    if (playback.progressiveUrls.isEmpty) {
      throw StateError('progressive playback URL is missing');
    }
    final uri = playback.progressiveUrls.first;
    stdout.writeln(
      'progressive: quality=${playback.quality} · '
      'duration=${playback.durationSeconds}s · $uri',
    );

    final http = HttpClient()..autoUncompress = false;
    try {
      final request = await http.getUrl(uri);
      request.headers
        ..set(HttpHeaders.rangeHeader, 'bytes=0-4095')
        ..set('user-agent', defaultProxyUserAgent)
        ..set('referer', 'https://www.bilibili.com/')
        ..set('origin', 'https://www.bilibili.com');
      final response = await request.close();
      var received = 0;
      await for (final chunk in response) {
        received += chunk.length;
      }
      stdout.writeln(
        'stream: HTTP ${response.statusCode} · '
        '${response.headers.contentType} · $received bytes',
      );
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        throw StateError('stream request failed: HTTP ${response.statusCode}');
      }
    } finally {
      http.close(force: true);
    }
  } finally {
    client.close();
  }
}
