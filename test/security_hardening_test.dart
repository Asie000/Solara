import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/data/app_database.dart';
import 'package:solara/src/plugins/plugin_repository.dart';
import 'package:solara/src/plugins/ytdlp_bridge.dart';
import 'package:solara/src/proxy/hls_rewriter.dart';
import 'package:solara/src/proxy/stream_proxy.dart';
import 'package:solara/src/security/network_guard.dart';
import 'package:solara/src/security/secret_protector.dart';
import 'package:solara/src/sync/webdav_sync.dart';

void main() {
  group('NetworkGuard SSRF checks', () {
    test('blocks loopback, private, link-local and encoded IPs', () async {
      final blocked = [
        'http://127.0.0.1:8080/',
        'http://127.1/',
        'http://2130706433:8080/', // decimal 127.0.0.1
        'http://0x7f000001/', // hex 127.0.0.1
        'http://localhost:3000/',
        'http://10.0.0.5/',
        'http://172.16.1.1/',
        'http://192.168.1.1/',
        'http://100.64.0.1/',
        'http://169.254.169.254/latest/meta-data/',
        'http://[::1]:8080/',
        'http://[fd00::1]/',
        'http://foo.local/',
        'file:///C:/Windows/win.ini',
        'http://user:pass@example.com/',
      ];
      for (final raw in blocked) {
        await expectLater(
          NetworkGuard.assertPublicHttpUri(Uri.parse(raw)),
          throwsA(isA<SocketException>()),
          reason: 'Should block $raw',
        );
      }
    });

    test('classifies private IPv4 and IPv6-mapped addresses', () {
      expect(
        NetworkGuard.isPrivateOrLocalAddress(InternetAddress('8.8.8.8')),
        isFalse,
      );
      expect(
        NetworkGuard.isPrivateOrLocalAddress(InternetAddress('172.31.0.1')),
        isTrue,
      );
      expect(
        NetworkGuard.isPrivateOrLocalAddress(InternetAddress('172.32.0.1')),
        isFalse,
      );
      expect(
        NetworkGuard.isPrivateOrLocalAddress(InternetAddress('::ffff:127.0.0.1')),
        isTrue,
      );
    });

    test('validates proxy Host headers and CORS origins', () {
      expect(NetworkGuard.isLoopbackProxyHostHeader('127.0.0.1:1234'), isTrue);
      expect(NetworkGuard.isLoopbackProxyHostHeader('localhost:80'), isTrue);
      expect(NetworkGuard.isLoopbackProxyHostHeader('evil.example:1234'), isFalse);
      expect(NetworkGuard.isLoopbackProxyHostHeader(null), isFalse);
      expect(NetworkGuard.isLoopbackWebOrigin('http://localhost:5173'), isTrue);
      expect(NetworkGuard.isLoopbackWebOrigin('https://evil.example'), isFalse);
      expect(NetworkGuard.isLoopbackWebOrigin('null'), isFalse);
    });
  });

  group('Secret protection and credential storage', () {
    test('DPAPI roundtrips and legacy plaintext still reads', () {
      const plain = 's3cret-P@ssw0rd-中文';
      final protectedValue = protectSecret(plain);
      if (Platform.isWindows) {
        expect(protectedValue.startsWith('dpapi:'), isTrue);
        expect(protectedValue.contains(plain), isFalse);
      }
      expect(unprotectSecret(protectedValue), plain);
      expect(unprotectSecret('legacy-plain'), 'legacy-plain');
      expect(unprotectSecret('dpapi:!!!not-base64!!!'), isEmpty);
    });

    test('WebDavSyncConfig JSON never persists plaintext secrets', () {
      const config = WebDavSyncConfig(
        baseUrl: 'https://dav.example.com',
        username: 'alice',
        password: 'super-secret-password',
        bearerToken: 'bearer-secret-token',
      );
      final json = config.toJson();
      final encoded = jsonEncode(json);
      expect(encoded.contains('super-secret-password'), isFalse);
      expect(encoded.contains('bearer-secret-token'), isFalse);
      final restored = WebDavSyncConfig.fromJson(json);
      expect(restored.password, config.password);
      expect(restored.bearerToken, config.bearerToken);

      // Legacy unencrypted JSON still loads.
      final legacy = WebDavSyncConfig.fromJson(const {
        'baseUrl': 'https://dav.example.com',
        'password': 'old-plain',
      });
      expect(legacy.password, 'old-plain');
    });

    test('plugin cookie values are encrypted in SQLite and read back', () {
      final dir = Directory.systemTemp.createTempSync('solara-cookie-enc-');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final databases = SolaraDatabases.open(dir.path);
      addTearDown(databases.dispose);
      final repo = PluginRepository(databases);
      final uri = Uri.parse('https://example.com/api');
      repo.storeCookies('demo-source', uri, [
        const PluginCookie(
          name: 'sid',
          value: 'plaintext-session-token',
          domain: 'example.com',
          path: '/',
          hostOnly: true,
          secure: true,
          httpOnly: true,
        ),
      ]);
      final rawRows = databases.userData.database.select(
        'SELECT value FROM plugin_cookies WHERE source_key = ?',
        ['demo-source'],
      );
      expect(rawRows, hasLength(1));
      final rawValue = rawRows.single['value'] as String;
      expect(rawValue.contains('plaintext-session-token'), isFalse);
      if (Platform.isWindows) {
        expect(rawValue.startsWith('dpapi:'), isTrue);
      }
      expect(
        repo.cookieHeaderFor('demo-source', uri),
        'sid=plaintext-session-token',
      );
    });
  });

  group('HLS and StreamProxy hardening', () {
    test('HLS segments and keys are not marked as playlists', () {
      final flags = <Uri, bool>{};
      rewriteHlsPlaylist(
        playlist: '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=1000000\n'
            'low/index.m3u8\n'
            '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
            '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",URI="audio.m3u8"\n'
            '#EXTINF:4,\n'
            'seg-1.ts?token=abc\n'
            '#EXTINF:4,\n'
            'seg-2.ts\n',
        upstreamUri: Uri.parse('https://cdn.example.com/hls/master.m3u8'),
        registerToken: (uri, {required playlist}) {
          flags[uri] = playlist;
          return Uri.parse('http://127.0.0.1/proxy/${uri.path}');
        },
      );
      expect(flags[Uri.parse('https://cdn.example.com/hls/low/index.m3u8')], isTrue);
      expect(flags[Uri.parse('https://cdn.example.com/hls/audio.m3u8')], isTrue);
      expect(flags[Uri.parse('https://cdn.example.com/hls/key.bin')], isFalse);
      expect(
        flags[Uri.parse('https://cdn.example.com/hls/seg-1.ts?token=abc')],
        isFalse,
      );
      expect(flags[Uri.parse('https://cdn.example.com/hls/seg-2.ts')], isFalse);
    });

    test('registry evicts least recently used token and validates scheme', () {
      final registry = StreamTokenRegistry(maxTokens: 3);
      final a = registry.register(upstreamUri: Uri.parse('https://a.test/1'));
      registry.register(upstreamUri: Uri.parse('https://a.test/2'));
      final c = registry.register(upstreamUri: Uri.parse('https://a.test/3'));
      expect(registry.lookup(a.id), isNotNull);
      final d = registry.register(upstreamUri: Uri.parse('https://a.test/4'));

      // A was refreshed; the second-registered token should be evicted.
      final remaining = <String>[];
      for (final id in [a.id, c.id, d.id]) {
        if (registry.lookup(id) != null) remaining.add(id);
      }
      expect(remaining, [a.id, c.id, d.id]);
      expect(registry.activeTokenCount, 3);
      expect(
        () => registry.register(upstreamUri: Uri.parse('file:///C:/secret.txt')),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => registry.register(upstreamUri: Uri.parse('ftp://host/file')),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('proxy restricts CORS, caps playlists, marks segments non-playlist', () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final proxy = StreamProxyService();
      await proxy.start();
      addTearDown(proxy.dispose);
      final client = HttpClient()..autoUncompress = false;
      addTearDown(() => client.close(force: true));

      upstream.listen((req) async {
        final res = req.response;
        if (req.uri.path == '/master.m3u8') {
          res.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          res.write('#EXTM3U\n#EXTINF:4,\nseg.ts\n#EXT-X-ENDLIST');
        } else if (req.uri.path == '/seg.ts') {
          res.add([1, 2, 3, 4]);
        } else if (req.uri.path == '/huge.m3u8') {
          res.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          res.write('#EXTM3U\n');
          final line = '#${'x' * 65536}\n';
          for (var i = 0; i < 140; i++) {
            res.write(line);
          }
        } else {
          res.statusCode = 404;
        }
        await res.close();
      });

      Uri up(String path) => Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: upstream.port,
        path: path,
      );

      // Non-http scheme rejected at service level too.
      await expectLater(
        proxy.register(upstreamUri: Uri.parse('file:///C:/secret')),
        throwsA(isA<ArgumentError>()),
      );

      // External web origin is refused outright (no wildcard CORS).
      final evilReq = await client.getUrl(proxy.baseUri!);
      evilReq.headers.set('origin', 'https://evil.example');
      final evilRes = await evilReq.close();
      await evilRes.drain<void>();
      expect(evilRes.statusCode, HttpStatus.forbidden);

      // Loopback origin gets echoed, never '*'.
      final localReq = await client.getUrl(
        proxy.baseUri!.replace(path: '/health'),
      );
      localReq.headers.set('origin', 'http://localhost:5173');
      final localRes = await localReq.close();
      await localRes.drain<void>();
      expect(localRes.statusCode, HttpStatus.ok);
      expect(
        localRes.headers.value('access-control-allow-origin'),
        'http://localhost:5173',
      );

      // Master playlist children get playlist:false for the media segment.
      final master = await proxy.register(
        upstreamUri: up('/master.m3u8'),
        rewriteHls: true,
      );
      final masterRes = await (await client.getUrl(master.proxyUri)).close();
      final masterText = await utf8.decoder.bind(masterRes).join();
      final segLine = masterText
          .split('\n')
          .firstWhere((line) => line.startsWith('http://'));
      final segTokenId = Uri.parse(segLine).pathSegments.last;
      expect(proxy.registry.lookup(segTokenId)?.rewriteHls, isFalse);
      final segRes = await (await client.getUrl(Uri.parse(segLine))).close();
      expect(await segRes.fold<List<int>>([], (b, c) => b..addAll(c)), [1, 2, 3, 4]);

      // Oversized playlist rejected with 502 instead of unbounded buffering.
      final huge = await proxy.register(
        upstreamUri: up('/huge.m3u8'),
        rewriteHls: true,
      );
      final hugeRes = await (await client.getUrl(huge.proxyUri)).close();
      await hugeRes.drain<void>();
      expect(hugeRes.statusCode, HttpStatus.badGateway);

      // Restart after stop still works and dispose is idempotent.
      await proxy.stop();
      expect(proxy.isRunning, isFalse);
      await proxy.start();
      expect(proxy.isRunning, isTrue);
      await proxy.dispose();
      await proxy.dispose();
      expect(proxy.isRunning, isFalse);
    });
  });

  group('YtDlpBridge process safety', () {
    test('appends -- separator and only includes cookies when requested', () async {
      List<String>? seenArgs;
      final bridge = YtDlpBridge(
        cookiesFile: '/tmp/cookies.txt',
        processStarter: (exe, args) async {
          seenArgs = args;
          return _FakeProcess(stdoutData: utf8.encode('{"title":"ok"}'));
        },
      )..setResolvedExecutableForTest('yt-dlp');

      await bridge.dumpJson('https://example.com/watch?v=1');
      expect(seenArgs!.last, 'https://example.com/watch?v=1');
      expect(seenArgs![seenArgs!.length - 2], '--');
      expect(seenArgs, contains('--cookies'));

      await bridge.dumpJson(
        'https://example.com/watch?v=1',
        includeCookies: false,
      );
      expect(seenArgs, isNot(contains('--cookies')));

      await expectLater(
        bridge.dumpJson('-f best https://example.com'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('timeout kills child process and stderr is truncated', () async {
      final hanging = _FakeProcess(neverCompletes: true);
      final bridge = YtDlpBridge(
        processStarter: (exe, args) async => hanging,
      )..setResolvedExecutableForTest('yt-dlp');
      try {
        await bridge.dumpJson(
          'https://example.com/v',
          timeout: const Duration(milliseconds: 50),
        );
        fail('Expected timeout');
      } on StateError catch (e) {
        expect(e.message, contains('超时'));
      }
      expect(hanging.killCalled, isTrue);

      final noisy = YtDlpBridge(
        processStarter: (exe, args) async => _FakeProcess(
          exitCode: 1,
          stderrData: utf8.encode('e' * 20000),
        ),
      )..setResolvedExecutableForTest('yt-dlp');
      try {
        await noisy.dumpJson('https://example.com/v');
        fail('Expected non-zero exit');
      } on StateError catch (e) {
        expect(e.message.length, lessThanOrEqualTo(2100));
      }
    });
  });
}

class _FakeProcess implements Process {
  _FakeProcess({
    List<int>? stdoutData,
    List<int>? stderrData,
    int exitCode = 0,
    bool neverCompletes = false,
  }) : _stdoutController = StreamController<List<int>>(),
       _stderrController = StreamController<List<int>>(),
       _exitCompleter = Completer<int>() {
    if (neverCompletes) {
      // Simulate a running process: streams stay open until killed.
      _stdout = _stdoutController.stream;
      _stderr = _stderrController.stream;
    } else {
      _stdoutController.add(stdoutData ?? const []);
      _stderrController.add(stderrData ?? const []);
      _stdoutController.close();
      _stderrController.close();
      _exitCompleter.complete(exitCode);
      _stdout = _stdoutController.stream;
      _stderr = _stderrController.stream;
    }
  }

  final StreamController<List<int>> _stdoutController;
  final StreamController<List<int>> _stderrController;
  final Completer<int> _exitCompleter;
  late final Stream<List<int>> _stdout;
  late final Stream<List<int>> _stderr;
  bool killCalled = false;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCalled = true;
    if (!_exitCompleter.isCompleted) {
      _stdoutController.close();
      _stderrController.close();
      _exitCompleter.complete(-9);
    }
    return true;
  }

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => _stdout;

  @override
  Stream<List<int>> get stderr => _stderr;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  int get pid => 12345;
}
