import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef YtDlpProcessStarter =
    Future<Process> Function(String executable, List<String> arguments);

class YtDlpBridge {
  YtDlpBridge({
    String? executable,
    String? cookiesFile,
    String? cookiesFromBrowser,
    YtDlpProcessStarter? processStarter,
  }) : _processStarter = processStarter ?? Process.start,
       _configuredExecutable = executable,
       _cookiesFile = _normalizeOptional(cookiesFile),
       _cookiesFromBrowser = _normalizeOptional(cookiesFromBrowser);

  String? _configuredExecutable;
  String? _cookiesFile;
  String? _cookiesFromBrowser;
  String? _executable;
  String? _version;
  final YtDlpProcessStarter _processStarter;

  /// Test-only hook to run against a fake executable without detection.
  void setResolvedExecutableForTest(String? value) => _executable = value;

  bool get available => _executable != null;
  String? get executable => _executable;
  String? get configuredExecutable => _configuredExecutable;
  String? get cookiesFile => _cookiesFile;
  String? get cookiesFromBrowser => _cookiesFromBrowser;
  String? get version => _version;

  static String? _normalizeOptional(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  void setCookiesOptions({String? cookiesFile, String? cookiesFromBrowser}) {
    _cookiesFile = _normalizeOptional(cookiesFile);
    _cookiesFromBrowser = _normalizeOptional(cookiesFromBrowser);
  }

  Future<void> initialize() async {
    await _detect();
  }

  Future<bool> setExecutable(String? path) async {
    final value = path?.trim() ?? '';
    _configuredExecutable = value.isEmpty ? null : value;
    await _detect();
    return available;
  }

  Future<void> _detect() async {
    _executable = null;
    _version = null;
    final candidates = [
      if (_configuredExecutable?.trim().isNotEmpty ?? false)
        _configuredExecutable!.trim(),
      if (Platform.environment['SOLARA_YTDLP']?.trim().isNotEmpty ?? false)
        Platform.environment['SOLARA_YTDLP']!.trim(),
      'yt-dlp',
    ];
    for (final candidate in candidates) {
      try {
        final result = await Process.run(candidate, ['--version']);
        if (result.exitCode == 0) {
          _executable = candidate;
          final output = result.stdout?.toString().trim() ?? '';
          _version = output.isEmpty
              ? null
              : output.split(RegExp(r'\r?\n')).first.trim();
          return;
        }
      } catch (_) {
        // Try the next executable candidate.
      }
    }
  }

  static const Duration defaultTimeout = Duration(seconds: 90);
  static const int _maxStdoutChars = 128 * 1024 * 1024;
  static const int _maxStderrChars = 8192;

  Future<Map<String, dynamic>> dumpJson(
    String target, {
    bool flatPlaylist = false,
    bool includeCookies = true,
    Duration timeout = defaultTimeout,
  }) async {
    final exe = _executable;
    if (exe == null) {
      throw StateError('yt-dlp 不可用');
    }
    final value = target.trim();
    final isSearch = RegExp(r'^ytsearch\d+:').hasMatch(value);
    final uri = Uri.tryParse(value);
    if (value.startsWith('-') ||
        (!isSearch &&
            (uri == null ||
                !uri.hasScheme ||
                (uri.scheme != 'http' && uri.scheme != 'https')))) {
      throw ArgumentError('无效的 yt-dlp 目标');
    }
    final process = await _processStarter(
      exe,
      [
        '--dump-single-json',
        '--no-warnings',
        '--no-progress',
        if (flatPlaylist) '--flat-playlist',
        '--no-playlist',
        if (includeCookies && _cookiesFile != null) ...[
          '--cookies',
          _cookiesFile!,
        ],
        if (includeCookies &&
            _cookiesFile == null &&
            _cookiesFromBrowser != null) ...[
          '--cookies-from-browser',
          _cookiesFromBrowser!,
        ],
        '--',
        value,
      ],
    );

    var timedOut = false;
    var stdoutOverflow = false;
    final stdoutBuffer = StringBuffer();
    final stderrBuffer = StringBuffer();
    final timer = Timer(timeout, () {
      timedOut = true;
      process.kill(ProcessSignal.sigkill);
    });

    final stdoutDone = process.stdout
        .transform(utf8.decoder)
        .listen(
          (chunk) {
            if (stdoutBuffer.length + chunk.length > _maxStdoutChars) {
              if (!stdoutOverflow) {
                stdoutOverflow = true;
                process.kill(ProcessSignal.sigkill);
              }
              return;
            }
            stdoutBuffer.write(chunk);
          },
          onError: (_) {},
        )
        .asFuture<void>();
    final stderrDone = process.stderr
        .transform(utf8.decoder)
        .listen(
          (chunk) {
            if (stderrBuffer.length < _maxStderrChars) {
              stderrBuffer.write(chunk);
            }
          },
          onError: (_) {},
        )
        .asFuture<void>();

    final exitCode = await process.exitCode;
    await Future.wait([stdoutDone, stderrDone]);
    timer.cancel();

    if (timedOut) {
      throw StateError('yt-dlp 执行超时（${timeout.inSeconds} 秒），已终止进程');
    }
    if (stdoutOverflow) {
      throw StateError('yt-dlp 输出过大，已终止进程');
    }
    if (exitCode != 0) {
      var error = stderrBuffer.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
      if (error.length > 2000) {
        error = '${error.substring(0, 1997)}...';
      }
      throw StateError(
        error.isEmpty ? 'yt-dlp 退出码 $exitCode' : error,
      );
    }
    final output = stdoutBuffer.toString();
    final start = output.indexOf('{');
    if (start < 0) {
      throw const FormatException('yt-dlp 没有返回 JSON');
    }
    return Map<String, dynamic>.from(
      jsonDecode(output.substring(start)) as Map,
    );
  }

  Future<List<Map<String, dynamic>>> search(
    String keyword, {
    int limit = 20,
  }) async {
    final page = await dumpJson('ytsearch$limit:$keyword', flatPlaylist: true);
    final entries = page['entries'];
    if (entries is! List) {
      return const [];
    }
    return [
      for (final entry in entries)
        if (entry is Map) Map<String, dynamic>.from(entry),
    ];
  }
}

class YtDlpStream {
  const YtDlpStream({
    required this.url,
    required this.headers,
    required this.bandwidth,
    required this.codecs,
    required this.width,
    required this.height,
  });

  final Uri url;
  final Map<String, String> headers;
  final int bandwidth;
  final String codecs;
  final int width;
  final int height;
}

class YtDlpPlayback {
  const YtDlpPlayback({
    required this.title,
    required this.thumbnail,
    required this.uploader,
    required this.durationSeconds,
    required this.videoStreams,
    required this.audioStreams,
    required this.progressiveStreams,
  });

  final String title;
  final String thumbnail;
  final String uploader;
  final int durationSeconds;
  final List<YtDlpStream> videoStreams;
  final List<YtDlpStream> audioStreams;
  final List<YtDlpStream> progressiveStreams;

  factory YtDlpPlayback.fromJson(Map<String, dynamic> json) {
    final video = <YtDlpStream>[];
    final audio = <YtDlpStream>[];
    final progressive = <YtDlpStream>[];
    final rawFormats = json['formats'];
    if (rawFormats is List) {
      for (final raw in rawFormats) {
        if (raw is! Map) continue;
        final format = Map<String, dynamic>.from(raw);
        final url = format['url']?.toString() ?? '';
        final uri = Uri.tryParse(url);
        if (uri == null ||
            !uri.hasScheme ||
            (uri.scheme != 'http' && uri.scheme != 'https')) {
          continue;
        }
        final rawHeaders = format['http_headers'];
        final headers = rawHeaders is Map
            ? {
                for (final entry in rawHeaders.entries)
                  entry.key.toString(): entry.value.toString(),
              }
            : const <String, String>{};
        final vcodec = format['vcodec']?.toString() ?? '';
        final acodec = format['acodec']?.toString() ?? '';
        final hasVideo = vcodec != 'none' && vcodec.isNotEmpty;
        final hasAudio = acodec != 'none' && acodec.isNotEmpty;
        final stream = YtDlpStream(
          url: uri,
          headers: headers,
          bandwidth: _int(format['tbr']),
          codecs: hasVideo ? vcodec : acodec,
          width: _int(format['width']),
          height: _int(format['height']),
        );
        if (hasVideo && hasAudio) {
          progressive.add(stream);
        } else if (hasVideo) {
          video.add(stream);
        } else if (hasAudio) {
          audio.add(stream);
        }
      }
    }
    progressive.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    video.sort((a, b) => b.height.compareTo(a.height));
    audio.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    return YtDlpPlayback(
      title: json['title']?.toString() ?? '',
      thumbnail: json['thumbnail']?.toString() ?? '',
      uploader:
          json['uploader']?.toString() ?? json['channel']?.toString() ?? '',
      durationSeconds: _int(json['duration']),
      videoStreams: video,
      audioStreams: audio,
      progressiveStreams: progressive,
    );
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
