import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final port = _argInt(args, '--port', 8765);
  final videoPath = _arg(args, '--video', 'assets/demo/Sintel.mp4');
  final videoFile = File(videoPath);
  if (!videoFile.existsSync()) {
    stderr.writeln('Video fixture not found: $videoPath');
    exitCode = 2;
    return;
  }
  final bytes = videoFile.readAsBytesSync();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  final base = 'http://127.0.0.1:${server.port}';
  stdout.writeln('Mock MacCMS ready: $base/api.php/provide/vod/');

  await for (final request in server) {
    final response = request.response;
    try {
      if (request.uri.path.endsWith('/provide/vod/')) {
        _handleApi(request, response, base);
      } else if (request.uri.path == '/video.mp4') {
        _handleVideo(request, response, bytes, base);
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } catch (error) {
      response.statusCode = HttpStatus.internalServerError;
      response.write('$error');
    }
    await response.close();
  }
}

void _handleApi(HttpRequest request, HttpResponse response, String base) {
  final query = request.uri.queryParameters;
  response.headers.contentType = ContentType.json;
  final item = {
    'vod_id': 101,
    'vod_name': '代理链路测试影片',
    'vod_pic': '',
    'vod_remarks': '全1集',
    'type_id': 2,
    'type_name': '测试分类',
    'vod_year': '2026',
    'vod_area': '本地',
    'vod_lang': '国语',
    'vod_score': '9.1',
    'vod_time': '2026-12-21 20:00:00',
  };
  if (query['ids'] == '101') {
    response.write(
      jsonEncode({
        'list': [
          {
            ...item,
            'vod_actor': 'Solara Proxy',
            'vod_director': 'Local Fixture',
            'vod_content': '<p>该视频只接受带正确 Referer 的请求。</p>',
            'vod_play_from': '本地代理',
            'vod_play_url':
                '正片\$http://127.0.0.1:${request.connectionInfo!.localPort}/video.mp4',
          },
        ],
      }),
    );
    return;
  }
  response.write(
    jsonEncode({
      'page': 1,
      'pagecount': 1,
      'limit': 20,
      'total': 1,
      'class': [
        {'type_id': 2, 'type_name': '测试分类'},
      ],
      'list': [item],
    }),
  );
}

void _handleVideo(
  HttpRequest request,
  HttpResponse response,
  List<int> bytes,
  String base,
) {
  final expectedReferer = '$base/';
  if (request.headers.value('referer') != expectedReferer) {
    response.statusCode = HttpStatus.forbidden;
    response.write('Missing injected Referer header.');
    return;
  }
  response.headers.contentType = ContentType('video', 'mp4');
  response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
  final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
  if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
    final parts = rangeHeader.substring(6).split('-');
    final start = int.tryParse(parts.first) ?? 0;
    final end = parts.length > 1 && parts[1].isNotEmpty
        ? int.tryParse(parts[1])?.clamp(start, bytes.length - 1)
        : bytes.length - 1;
    final safeEnd = (end ?? bytes.length - 1).clamp(start, bytes.length - 1);
    response.statusCode = HttpStatus.partialContent;
    response.headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes $start-$safeEnd/${bytes.length}',
    );
    response.contentLength = safeEnd - start + 1;
    if (request.method != 'HEAD') {
      response.add(bytes.sublist(start, safeEnd + 1));
    }
    return;
  }
  response.contentLength = bytes.length;
  if (request.method != 'HEAD') {
    response.add(bytes);
  }
}

String _arg(List<String> args, String name, String fallback) {
  final index = args.indexOf(name);
  return index >= 0 && index + 1 < args.length ? args[index + 1] : fallback;
}

int _argInt(List<String> args, String name, int fallback) {
  return int.tryParse(_arg(args, name, '$fallback')) ?? fallback;
}
