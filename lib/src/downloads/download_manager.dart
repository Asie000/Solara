import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../data/library_repository.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_scanner.dart';
import 'download_models.dart';
import 'download_repository.dart';

typedef DashMergeCallback = Future<void> Function({
  required String videoPath,
  required String audioPath,
  required String outputPath,
});

class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required this.repository,
    required this.library,
    required this.scanner,
    required this.directory,
    HttpClient? httpClient,
    String? ffmpegPath,
    this.dashMerger,
    this.maxActiveTasks = 2,
    this.maxSegmentConcurrency = 4,
  }) : _httpClient =
           httpClient ??
           (HttpClient()
             ..connectionTimeout = const Duration(seconds: 15)
             ..idleTimeout = const Duration(seconds: 15)
             ..autoUncompress = false
             ..findProxy = resolveStreamProxyRoute),
       _configuredFfmpegPath = ffmpegPath?.trim().isEmpty ?? true
           ? null
           : ffmpegPath!.trim();

  final DownloadRepository repository;
  final LibraryRepository library;
  final LibraryScanner scanner;
  final String directory;
  final int maxActiveTasks;
  final int maxSegmentConcurrency;
  final DashMergeCallback? dashMerger;
  final HttpClient _httpClient;
  final List<String> _queue = [];
  final Set<String> _active = {};
  final Map<String, _TaskControl> _controls = {};
  List<DownloadTaskRecord> _tasks = const [];
  String? _ffmpegExecutable;
  String? _ffmpegVersion;
  String? _configuredFfmpegPath;
  bool _initialized = false;
  bool _disposed = false;

  List<DownloadTaskRecord> get tasks => _tasks;
  bool get ffmpegAvailable => _ffmpegExecutable != null;
  String? get ffmpegPath => _ffmpegExecutable;
  String? get configuredFfmpegPath => _configuredFfmpegPath;
  String? get ffmpegVersion => _ffmpegVersion;
  bool get initialized => _initialized;

  Future<void> initialize() async {
    await Directory(directory).create(recursive: true);
    repository.pauseInterruptedTasks();
    _ffmpegExecutable = await _findFfmpeg();
    await refresh();
    _initialized = true;
    _notify();
  }

  Future<void> refresh() async {
    _tasks = repository.listTasks();
    _notify();
  }

  Future<bool> setFfmpegPath(String? path) async {
    final value = path?.trim() ?? '';
    _configuredFfmpegPath = value.isEmpty ? null : value;
    _ffmpegExecutable = await _findFfmpeg();
    _notify();
    return ffmpegAvailable;
  }

  DownloadTaskRecord? taskById(String id) {
    for (final task in _tasks) {
      if (task.id == id) {
        return task;
      }
    }
    return null;
  }

  Future<DownloadTaskRecord> enqueue(DownloadRequest request) async {
    final uri = Uri.tryParse(request.url.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw ArgumentError('无效的下载地址');
    }
    final mediaKind = request.audioUrl.trim().isNotEmpty
        ? 'dash'
        : request.mediaKind == 'hls' || uri.path.toLowerCase().endsWith('.m3u8')
        ? 'hls'
        : 'http';
    final id = sha1
        .convert(
          utf8.encode(
            '${request.sourceKey}|${request.videoId}|'
            '${request.episodeId}|${uri.toString()}',
          ),
        )
        .toString()
        .substring(0, 20);
    final existing = repository.getTask(id);
    if (existing != null) {
      if (existing.canResume) {
        await resume(id);
      }
      return repository.getTask(id) ?? existing;
    }

    final sourceFolder = _safeName(request.sourceKey, fallback: 'source');
    final titleFolder = _safeName(request.title, fallback: 'video');
    final rawName = request.fileName.trim().isEmpty
        ? (uri.pathSegments.isEmpty ? 'video' : uri.pathSegments.last)
        : request.fileName.trim();
    final sourceEpisodeName = _safeName(
      p.basenameWithoutExtension(rawName),
      fallback: 'episode',
    );
    final titleLabel = _safeName(request.title, fallback: 'video');
    final episodeLabel = _safeName(
      request.episodeTitle.trim().isEmpty
          ? sourceEpisodeName
          : request.episodeTitle,
      fallback: sourceEpisodeName,
    );
    var combinedName = episodeLabel.toLowerCase() == titleLabel.toLowerCase()
        ? titleLabel
        : '$titleLabel - $episodeLabel';
    if (combinedName.length > 120) {
      combinedName = combinedName.substring(0, 120).trim();
    }
    var extension = p.extension(rawName).toLowerCase();
    if (extension.isEmpty || extension.length > 8) {
      extension = mediaKind == 'hls' ? '.m3u8' : '.mp4';
    }
    if (mediaKind == 'hls' && extension != '.m3u8') {
      extension = '.mp4';
    } else if (mediaKind == 'dash' && extension != '.mp4') {
      extension = '.mp4';
    }
    final targetPath = p.join(
      directory,
      sourceFolder,
      titleFolder,
      '$combinedName$extension',
    );
    final now = DateTime.now();
    final task = DownloadTaskRecord(
      id: id,
      sourceKey: request.sourceKey,
      videoId: request.videoId,
      episodeId: request.episodeId,
      title: request.title,
      episodeTitle: request.episodeTitle,
      lineName: request.lineName,
      fileName: '$combinedName$extension',
      targetPath: targetPath,
      status: DownloadStatus.pending,
      mediaKind: mediaKind,
      sourceUrl: uri.toString(),
      headers: Map.unmodifiable(request.headers),
      secondaryUrl: request.audioUrl.trim(),
      secondaryHeaders: Map.unmodifiable(request.audioHeaders),
      metadata: const {},
      totalBytes: 0,
      downloadedBytes: 0,
      totalSegments: 0,
      completedSegments: 0,
      createdAt: now,
      updatedAt: now,
      coverUrl: request.coverUrl,
    );
    final saved = repository.createTask(task);
    _replaceTask(saved);
    if (!_queue.contains(id)) {
      _queue.add(id);
    }
    _notify();
    _pump();
    return saved;
  }

  void pause(String id) {
    final task = repository.getTask(id);
    if (task == null || !task.canPause) {
      return;
    }
    _queue.remove(id);
    final control = _controls.putIfAbsent(id, _TaskControl.new);
    control
      ..cancelled = true
      ..resumeRequested = false;
    final updated = task.copyWith(status: DownloadStatus.paused, error: null);
    repository.saveTask(updated);
    _replaceTask(updated);
  }

  Future<void> resume(String id) async {
    final task = repository.getTask(id);
    if (task == null || !task.canResume) {
      return;
    }
    final control = _controls.putIfAbsent(id, _TaskControl.new);
    if (_active.contains(id)) {
      control.resumeRequested = true;
      final pending = task.copyWith(
        status: DownloadStatus.pending,
        error: null,
      );
      repository.saveTask(pending);
      _replaceTask(pending);
      if (!_queue.contains(id)) {
        _queue.add(id);
      }
      return;
    }
    control
      ..cancelled = false
      ..resumeRequested = false;
    final updated = task.copyWith(status: DownloadStatus.pending, error: null);
    repository.saveTask(updated);
    _replaceTask(updated);
    if (!_queue.contains(id)) {
      _queue.add(id);
    }
    _pump();
  }

  Future<void> remove(String id, {bool deleteFiles = false}) async {
    _queue.remove(id);
    _controls.putIfAbsent(id, _TaskControl.new).cancelled = true;
    final task = repository.getTask(id);
    repository.deleteTask(id);
    _tasks = _tasks.where((item) => item.id != id).toList();
    if (deleteFiles && task != null) {
      await _deleteTaskFiles(task);
    }
    _notify();
  }

  void _pump() {
    if (_disposed) {
      return;
    }
    while (_active.length < maxActiveTasks && _queue.isNotEmpty) {
      final id = _queue.removeAt(0);
      if (_active.contains(id)) {
        continue;
      }
      final task = repository.getTask(id);
      if (task == null ||
          task.status == DownloadStatus.done ||
          task.status == DownloadStatus.paused) {
        continue;
      }
      _active.add(id);
      unawaited(
        _runTask(id).whenComplete(() {
          _active.remove(id);
          _pump();
        }),
      );
    }
  }

  Future<void> _runTask(String id) async {
    final loadedTask = repository.getTask(id);
    if (loadedTask == null) {
      return;
    }
    var task = loadedTask;
    final control = _controls.putIfAbsent(id, _TaskControl.new);
    control
      ..cancelled = false
      ..resumeRequested = false;
    task = task.copyWith(status: DownloadStatus.running, error: null);
    repository.saveTask(task);
    _replaceTask(task);
    try {
      if (task.mediaKind == 'hls') {
        task = await _runHls(task, control);
      } else if (task.mediaKind == 'dash') {
        task = await _runDash(task, control);
      } else {
        task = await _runHttp(task, control);
      }
      final completed = task.copyWith(
        status: DownloadStatus.done,
        error: null,
        completedAt: DateTime.now(),
        downloadedBytes: task.totalBytes > 0
            ? task.totalBytes
            : task.downloadedBytes,
      );
      await _registerDownloadedMedia(completed);
      repository.saveTask(completed);
      _replaceTask(completed);
    } on _DownloadPaused {
      final latest = repository.getTask(id) ?? task;
      if (control.resumeRequested) {
        final pending = latest.copyWith(
          status: DownloadStatus.pending,
          error: null,
        );
        repository.saveTask(pending);
        _replaceTask(pending);
        if (!_queue.contains(id)) {
          _queue.add(id);
        }
      } else {
        final paused = latest.copyWith(
          status: DownloadStatus.paused,
          error: null,
        );
        repository.saveTask(paused);
        _replaceTask(paused);
      }
    } catch (error) {
      if (control.cancelled) {
        final latest = repository.getTask(id) ?? task;
        if (control.resumeRequested) {
          final pending = latest.copyWith(
            status: DownloadStatus.pending,
            error: null,
          );
          repository.saveTask(pending);
          _replaceTask(pending);
          if (!_queue.contains(id)) {
            _queue.add(id);
          }
        } else {
          final paused = latest.copyWith(
            status: DownloadStatus.paused,
            error: null,
          );
          repository.saveTask(paused);
          _replaceTask(paused);
        }
      } else {
        final failed = task.copyWith(
          status: DownloadStatus.failed,
          error: _shortError(error),
        );
        repository.saveTask(failed);
        _replaceTask(failed);
      }
    } finally {
      control.cancelled = false;
    }
  }

  Future<DownloadTaskRecord> _runHttp(
    DownloadTaskRecord task,
    _TaskControl control,
  ) async {
    final destination = File(task.targetPath);
    await destination.parent.create(recursive: true);
    var lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    final result = await _downloadToFile(
      uri: Uri.parse(task.sourceUrl),
      headers: task.headers,
      destination: destination.path,
      control: control,
      onProgress: (downloaded, total) {
        final now = DateTime.now();
        if (now.difference(lastUpdate).inMilliseconds < 260 &&
            (total <= 0 || downloaded < total)) {
          return;
        }
        lastUpdate = now;
        task = task.copyWith(
          totalBytes: total > 0 ? total : task.totalBytes,
          downloadedBytes: downloaded,
        );
        repository.saveTask(task);
        _replaceTask(task);
      },
    );
    task = task.copyWith(
      totalBytes: result.totalBytes > 0 ? result.totalBytes : result.bytes,
      downloadedBytes: result.bytes,
    );
    repository.saveTask(task);
    _replaceTask(task);
    return task;
  }

  Future<DownloadTaskRecord> _runDash(
    DownloadTaskRecord task,
    _TaskControl control,
  ) async {
    if (task.secondaryUrl.trim().isEmpty) {
      throw StateError('DASH 任务缺少音频流地址');
    }
    final workDirectory = p.setExtension(task.targetPath, '.dash');
    await Directory(workDirectory).create(recursive: true);
    final videoExtension = _extensionForUrl(task.sourceUrl, fallback: '.m4s');
    final audioExtension = _extensionForUrl(
      task.secondaryUrl,
      fallback: '.m4s',
    );
    final videoPath = p.join(workDirectory, 'video$videoExtension');
    final audioPath = p.join(workDirectory, 'audio$audioExtension');
    task = task.copyWith(
      metadata: {
        ...task.metadata,
        'workDirectory': workDirectory,
        'dashVideoPath': videoPath,
        'dashAudioPath': audioPath,
      },
      totalSegments: 2,
      completedSegments: 0,
    );
    repository.saveTask(task);
    _replaceTask(task);

    var completedBytes = 0;
    var completedParts = 0;
    var lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    Future<int> downloadPart({
      required Uri uri,
      required Map<String, String> headers,
      required String destination,
    }) async {
      final existing = File(destination);
      if (existing.existsSync() && existing.lengthSync() > 0) {
        return existing.lengthSync();
      }
      final result = await _downloadToFile(
        uri: uri,
        headers: headers,
        destination: destination,
        control: control,
        onProgress: (downloaded, total) {
          final now = DateTime.now();
          if (now.difference(lastUpdate).inMilliseconds < 260 &&
              (total <= 0 || downloaded < total)) {
            return;
          }
          lastUpdate = now;
          task = task.copyWith(
            totalBytes: completedBytes + total,
            downloadedBytes: completedBytes + downloaded,
          );
          repository.saveTask(task);
          _replaceTask(task);
        },
      );
      completedBytes += result.bytes;
      completedParts++;
      task = task.copyWith(
        completedSegments: completedParts,
        downloadedBytes: completedBytes,
        totalBytes:
            completedBytes +
            (result.totalBytes > result.bytes
                ? result.totalBytes - result.bytes
                : 0),
      );
      repository.saveTask(task);
      _replaceTask(task);
      return result.bytes;
    }

    await downloadPart(
      uri: Uri.parse(task.sourceUrl),
      headers: task.headers,
      destination: videoPath,
    );
    if (control.cancelled) {
      throw const _DownloadPaused();
    }
    await downloadPart(
      uri: Uri.parse(task.secondaryUrl),
      headers: task.secondaryHeaders,
      destination: audioPath,
    );
    if (control.cancelled) {
      throw const _DownloadPaused();
    }

    final outputPath = '${task.targetPath}.merge.mp4';
    final output = File(outputPath);
    if (output.existsSync()) {
      await output.delete();
    }
    await _mergeDashFiles(
      videoPath: videoPath,
      audioPath: audioPath,
      outputPath: outputPath,
    );
    if (!output.existsSync() || output.lengthSync() == 0) {
      throw StateError('DASH 合并没有生成有效文件');
    }
    final target = File(task.targetPath);
    if (target.existsSync()) {
      await target.delete();
    }
    await output.rename(target.path);
    if (Directory(workDirectory).existsSync()) {
      await Directory(workDirectory).delete(recursive: true);
    }
    final size = await target.length();
    task = task.copyWith(
      fileName: p.basename(target.path),
      totalBytes: size,
      downloadedBytes: size,
      totalSegments: 2,
      completedSegments: 2,
      metadata: {...task.metadata, 'workDirectory': null, 'dashMerged': true},
    );
    repository.saveTask(task);
    _replaceTask(task);
    return task;
  }

  Future<void> _mergeDashFiles({
    required String videoPath,
    required String audioPath,
    required String outputPath,
  }) async {
    final merger = dashMerger;
    if (merger != null) {
      await merger(
        videoPath: videoPath,
        audioPath: audioPath,
        outputPath: outputPath,
      );
      return;
    }
    final ffmpeg = _ffmpegExecutable;
    if (ffmpeg == null) {
      throw StateError('未检测到 ffmpeg，无法合并 DASH 音视频');
    }
    final result = await Process.run(ffmpeg, [
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      '-i',
      videoPath,
      '-i',
      audioPath,
      '-c',
      'copy',
      '-movflags',
      '+faststart',
      outputPath,
    ]);
    if (result.exitCode != 0) {
      final message = (result.stderr?.toString() ?? '').trim();
      throw StateError(
        message.isEmpty ? 'ffmpeg 合并失败：${result.exitCode}' : message,
      );
    }
  }

  Future<DownloadTaskRecord> _runHls(
    DownloadTaskRecord task,
    _TaskControl control,
  ) async {
    var segments = repository.listSegments(task.id);
    if (segments.isEmpty || task.metadata['playlistReady'] != true) {
      final prepared = await _prepareHls(task, control);
      task = prepared.task;
      segments = prepared.segments;
    }
    final workDirectory = task.metadata['workDirectory']?.toString() ?? '';
    if (workDirectory.isEmpty) {
      throw const FormatException('HLS task metadata is missing workDirectory');
    }
    await Directory(workDirectory).create(recursive: true);

    var cursor = 0;
    final errors = <Object>[];
    Future<void> worker() async {
      while (true) {
        if (control.cancelled) {
          return;
        }
        final index = cursor++;
        if (index >= segments.length) {
          return;
        }
        final segment = segments[index];
        final existing = File(segment.tempPath);
        if (segment.status == DownloadSegmentStatus.done &&
            existing.existsSync()) {
          continue;
        }
        try {
          await _downloadSegment(task, segment, control);
        } catch (error) {
          errors.add(error);
          if (error is _DownloadPaused) {
            return;
          }
        }
      }
    }

    await Future.wait([
      for (var index = 0; index < maxSegmentConcurrency; index++) worker(),
    ]);
    final refreshed = repository.listSegments(task.id);
    final completed = refreshed
        .where((item) => item.status == DownloadSegmentStatus.done)
        .length;
    final bytes = refreshed.fold<int>(
      0,
      (total, item) =>
          total +
          (item.status == DownloadSegmentStatus.done
              ? item.bytesDownloaded
              : 0),
    );
    task = task.copyWith(
      totalSegments: refreshed.length,
      completedSegments: completed,
      downloadedBytes: bytes,
      totalBytes: bytes,
    );
    repository.saveTask(task);
    _replaceTask(task);

    if (control.cancelled || errors.any((error) => error is _DownloadPaused)) {
      throw const _DownloadPaused();
    }
    if (errors.isNotEmpty) {
      throw errors.first;
    }
    if (completed != refreshed.length) {
      throw StateError('仍有未完成的 HLS 分片');
    }
    return _finalizeHls(task, refreshed);
  }

  Future<({DownloadTaskRecord task, List<DownloadSegmentRecord> segments})>
  _prepareHls(DownloadTaskRecord task, _TaskControl control) async {
    final initial = await _fetchText(Uri.parse(task.sourceUrl), task.headers);
    var mediaText = initial.body;
    var mediaUri = initial.uri;
    final variant = _pickMasterVariant(initial.body, initial.uri);
    if (variant != null) {
      if (control.cancelled) {
        throw const _DownloadPaused();
      }
      final selected = await _fetchText(variant, task.headers);
      mediaText = selected.body;
      mediaUri = selected.uri;
    }
    if (control.cancelled) {
      throw const _DownloadPaused();
    }
    final workDirectory = p.setExtension(task.targetPath, '.hls');
    await Directory(workDirectory).create(recursive: true);
    final lines = const LineSplitter().convert(mediaText);
    final segments = <DownloadSegmentRecord>[];
    var segmentCount = 0;
    var keyCount = 0;
    var mapCount = 0;
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith('#')) {
        if (!line.contains('URI="')) {
          continue;
        }
        final match = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (match == null) {
          continue;
        }
        final url = mediaUri.resolve(match.group(1)!).toString();
        final isMap = line.startsWith('#EXT-X-MAP:');
        final isKey = line.startsWith('#EXT-X-KEY:');
        if (!isMap && !isKey) {
          continue;
        }
        if (isKey && line.contains('METHOD=NONE')) {
          continue;
        }
        final kind = isMap ? 'map' : 'key';
        final index = isMap ? mapCount++ : keyCount++;
        final extension = isMap
            ? _extensionForUrl(url, fallback: '.mp4')
            : '.bin';
        final fileName =
            '${isMap ? 'map' : 'key'}_${index.toString().padLeft(3, '0')}'
            '$extension';
        segments.add(
          DownloadSegmentRecord(
            taskId: task.id,
            segmentIndex: segments.length,
            url: url,
            tempPath: p.join(workDirectory, fileName),
            kind: kind,
            fileName: fileName,
            headers: task.headers,
            status: DownloadSegmentStatus.pending,
            bytesDownloaded: 0,
            updatedAt: DateTime.now(),
          ),
        );
      } else {
        final url = mediaUri.resolve(line).toString();
        final extension = _extensionForUrl(url, fallback: '.ts');
        final fileName =
            'seg_${segmentCount.toString().padLeft(5, '0')}$extension';
        segmentCount++;
        segments.add(
          DownloadSegmentRecord(
            taskId: task.id,
            segmentIndex: segments.length,
            url: url,
            tempPath: p.join(workDirectory, fileName),
            kind: 'segment',
            fileName: fileName,
            headers: task.headers,
            status: DownloadSegmentStatus.pending,
            bytesDownloaded: 0,
            updatedAt: DateTime.now(),
          ),
        );
      }
    }
    if (segmentCount == 0) {
      throw const FormatException('HLS 清单中没有媒体分片');
    }
    repository.replaceSegments(task.id, segments);
    task = task.copyWith(
      totalSegments: segments.length,
      completedSegments: 0,
      metadata: {
        ...task.metadata,
        'playlistReady': true,
        'workDirectory': workDirectory,
        'mediaPlaylist': mediaText,
        'mediaUri': mediaUri.toString(),
      },
    );
    repository.saveTask(task);
    _replaceTask(task);
    return (task: task, segments: segments);
  }

  Uri? _pickMasterVariant(String playlist, Uri baseUri) {
    final lines = const LineSplitter().convert(playlist);
    Uri? selected;
    var bestBandwidth = -1;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF:')) {
        continue;
      }
      final bandwidthMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final bandwidth = int.tryParse(bandwidthMatch?.group(1) ?? '') ?? 0;
      String? uriLine;
      for (var next = index + 1; next < lines.length; next++) {
        final candidate = lines[next].trim();
        if (candidate.isEmpty) {
          continue;
        }
        if (!candidate.startsWith('#')) {
          uriLine = candidate;
          break;
        }
      }
      if (uriLine != null && bandwidth >= bestBandwidth) {
        bestBandwidth = bandwidth;
        selected = baseUri.resolve(uriLine);
      }
    }
    return selected;
  }

  Future<void> _downloadSegment(
    DownloadTaskRecord task,
    DownloadSegmentRecord segment,
    _TaskControl control,
  ) async {
    var running = segment.copyWith(
      status: DownloadSegmentStatus.running,
      updatedAt: DateTime.now(),
    );
    repository.saveSegment(running);
    final destination = File(segment.tempPath);
    await destination.parent.create(recursive: true);
    try {
      final result = await _downloadToFile(
        uri: Uri.parse(segment.url),
        headers: segment.headers,
        destination: segment.tempPath,
        control: control,
      );
      final digest = await sha1.bind(destination.openRead()).first;
      running = running.copyWith(
        status: DownloadSegmentStatus.done,
        bytesDownloaded: result.bytes,
        checksum: digest.toString(),
        updatedAt: DateTime.now(),
      );
      repository.saveSegment(running);
    } on _DownloadPaused {
      final part = File('${destination.path}.part');
      final existingBytes = part.existsSync() ? part.lengthSync() : 0;
      repository.saveSegment(
        running.copyWith(
          status: DownloadSegmentStatus.pending,
          bytesDownloaded: existingBytes,
          updatedAt: DateTime.now(),
        ),
      );
      rethrow;
    } catch (_) {
      repository.saveSegment(
        running.copyWith(
          status: DownloadSegmentStatus.pending,
          updatedAt: DateTime.now(),
        ),
      );
      rethrow;
    }
  }

  Future<DownloadTaskRecord> _finalizeHls(
    DownloadTaskRecord task,
    List<DownloadSegmentRecord> segments,
  ) async {
    final workDirectory = task.metadata['workDirectory'] as String;
    final mediaPlaylist = task.metadata['mediaPlaylist'] as String;
    final mediaUri = Uri.parse(task.metadata['mediaUri'] as String);
    final byUrl = <String, List<DownloadSegmentRecord>>{};
    for (final segment in segments) {
      byUrl.putIfAbsent(segment.url, () => []).add(segment);
    }
    final indexes = <String, int>{};
    String replaceUri(String raw, String kind) {
      final url = mediaUri.resolve(raw).toString();
      final candidates = byUrl[url];
      if (candidates == null || candidates.isEmpty) {
        return raw;
      }
      candidates.sort((a, b) => a.segmentIndex.compareTo(b.segmentIndex));
      final key = '$kind:$url';
      final next = indexes[key] ?? 0;
      indexes[key] = next + 1;
      final chosen = candidates[next.clamp(0, candidates.length - 1)];
      return p.basename(chosen.tempPath);
    }

    final rewritten = <String>[];
    for (final rawLine in const LineSplitter().convert(mediaPlaylist)) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        rewritten.add(rawLine);
        continue;
      }
      if (line.startsWith('#')) {
        if (!line.contains('URI="')) {
          rewritten.add(rawLine);
          continue;
        }
        final kind = line.startsWith('#EXT-X-MAP:') ? 'map' : 'key';
        rewritten.add(
          line.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (match) {
            return 'URI="${replaceUri(match.group(1)!, kind)}"';
          }),
        );
      } else {
        rewritten.add(replaceUri(line, 'segment'));
      }
    }
    final localPlaylist = File(
      p.join(
        workDirectory,
        '${p.basenameWithoutExtension(task.targetPath)}.m3u8',
      ),
    );
    await localPlaylist.writeAsString(rewritten.join('\n'), flush: true);

    var finalTarget = localPlaylist.path;
    var remuxed = false;
    final ffmpeg = _ffmpegExecutable;
    if (ffmpeg != null) {
      final mp4Target = p.setExtension(task.targetPath, '.mp4');
      await Directory(p.dirname(mp4Target)).create(recursive: true);
      final temporary = '$mp4Target.remux.mp4';
      try {
        final result = await Process.run(ffmpeg, [
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-allowed_extensions',
          'ALL',
          '-protocol_whitelist',
          'file,crypto,data',
          '-i',
          localPlaylist.path,
          '-c',
          'copy',
          '-movflags',
          '+faststart',
          temporary,
        ]);
        final output = File(temporary);
        if (result.exitCode == 0 &&
            output.existsSync() &&
            output.lengthSync() > 0) {
          final targetFile = File(mp4Target);
          if (targetFile.existsSync()) {
            await targetFile.delete();
          }
          await output.rename(targetFile.path);
          finalTarget = targetFile.path;
          remuxed = true;
        } else {
          if (output.existsSync()) {
            await output.delete();
          }
        }
      } catch (_) {
        final output = File(temporary);
        if (output.existsSync()) {
          await output.delete();
        }
      }
      if (remuxed) {
        await Directory(workDirectory).delete(recursive: true);
      }
    }

    task = task.copyWith(
      targetPath: finalTarget,
      fileName: p.basename(finalTarget),
      metadata: {...task.metadata, 'remuxed': remuxed},
    );
    repository.saveTask(task);
    _replaceTask(task);
    return task;
  }

  Future<({int bytes, int totalBytes})> _downloadToFile({
    required Uri uri,
    required Map<String, String> headers,
    required String destination,
    required _TaskControl control,
    void Function(int downloaded, int totalBytes)? onProgress,
  }) async {
    final partFile = File('$destination.part');
    final existing = partFile.existsSync() ? partFile.lengthSync() : 0;
    final request = await _httpClient.getUrl(uri);
    request
      ..followRedirects = true
      ..maxRedirects = 8;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set(HttpHeaders.acceptEncodingHeader, 'identity');
    headers.forEach(request.headers.set);
    if (existing > 0) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
    }
    final response = await request.close();
    if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
        existing > 0) {
      await response.drain<void>();
      final total = _parseTotalFromContentRange(
        response.headers.value(HttpHeaders.contentRangeHeader),
      );
      if (total > 0 && existing >= total) {
        final target = File(destination);
        if (target.existsSync()) {
          await target.delete();
        }
        await partFile.rename(target.path);
        onProgress?.call(existing, total);
        return (bytes: existing, totalBytes: total);
      }
    }
    final append =
        existing > 0 && response.statusCode == HttpStatus.partialContent;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    var downloaded = append ? existing : 0;
    final rangeTotal = _parseTotalFromContentRange(
      response.headers.value(HttpHeaders.contentRangeHeader),
    );
    final total = rangeTotal > 0
        ? rangeTotal
        : (response.contentLength >= 0
              ? response.contentLength + (append ? existing : 0)
              : 0);
    final sink = partFile.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    try {
      await for (final chunk in response) {
        if (control.cancelled) {
          throw const _DownloadPaused();
        }
        sink.add(chunk);
        downloaded += chunk.length;
        onProgress?.call(downloaded, total);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (control.cancelled) {
      throw const _DownloadPaused();
    }
    if (total > 0 && downloaded < total) {
      throw HttpException('连接提前结束：$downloaded / $total', uri: uri);
    }
    final target = File(destination);
    if (target.existsSync()) {
      await target.delete();
    }
    await partFile.rename(target.path);
    onProgress?.call(downloaded, total);
    return (bytes: downloaded, totalBytes: total);
  }

  Future<({String body, Uri uri})> _fetchText(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final request = await _httpClient.getUrl(uri);
    request
      ..followRedirects = true
      ..maxRedirects = 8;
    request.headers
      ..set('user-agent', defaultProxyUserAgent)
      ..set(HttpHeaders.acceptEncodingHeader, 'identity');
    headers.forEach(request.headers.set);
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    const maxBytes = 8 * 1024 * 1024;
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > maxBytes) {
        throw const FormatException('HLS 清单超过 8 MB');
      }
      builder.add(chunk);
    }
    final finalUri = _resolveFinalUri(uri, response.redirects);
    return (
      body: utf8.decode(builder.takeBytes(), allowMalformed: true),
      uri: finalUri,
    );
  }

  Future<void> _registerDownloadedMedia(DownloadTaskRecord task) async {
    try {
      final folderId = await library.registerFolder(
        path: directory,
        name: '离线下载',
      );
      await scanner.scanFolder(folderId);
    } catch (error) {
      debugPrint('Downloaded media scan failed: $error');
    }
  }

  Future<void> _deleteTaskFiles(DownloadTaskRecord task) async {
    final normalizedRoot = p.normalize(p.absolute(directory));
    final target = p.normalize(p.absolute(task.targetPath));
    if (target.startsWith(normalizedRoot)) {
      final entity = FileSystemEntity.typeSync(target);
      if (entity == FileSystemEntityType.directory) {
        await Directory(target).delete(recursive: true);
      } else if (entity == FileSystemEntityType.file) {
        await File(target).delete();
        final part = File('$target.part');
        if (part.existsSync()) {
          await part.delete();
        }
      }
    }
    final work = task.metadata['workDirectory']?.toString();
    if (work != null && work.isNotEmpty) {
      final normalizedWork = p.normalize(p.absolute(work));
      if (normalizedWork.startsWith(normalizedRoot) &&
          Directory(normalizedWork).existsSync()) {
        await Directory(normalizedWork).delete(recursive: true);
      }
    }
  }

  Future<String?> _findFfmpeg() async {
    _ffmpegVersion = null;
    final configured = Platform.environment['SOLARA_FFMPEG']?.trim();
    final candidates = [
      ?_configuredFfmpegPath,
      if (configured != null && configured.isNotEmpty) configured,
      'ffmpeg',
    ];
    for (final candidate in candidates) {
      try {
        final result = await Process.run(candidate, ['-version']);
        if (result.exitCode == 0) {
          final output = result.stdout?.toString().trim() ?? '';
          _ffmpegVersion = output.isEmpty
              ? null
              : output.split(RegExp(r'\r?\n')).first.trim();
          return candidate;
        }
      } catch (_) {
        // Try the next candidate.
      }
    }
    _ffmpegVersion = null;
    return null;
  }

  void _replaceTask(DownloadTaskRecord task) {
    final index = _tasks.indexWhere((item) => item.id == task.id);
    if (index < 0) {
      _tasks = [task, ..._tasks];
    } else {
      final next = [..._tasks];
      next[index] = task;
      _tasks = next;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  static String _safeName(String value, {required String fallback}) {
    var name = value
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ');
    while (name.endsWith('.') || name.endsWith(' ')) {
      name = name.substring(0, name.length - 1);
    }
    if (name.isEmpty) {
      name = fallback;
    }
    return name.length <= 80 ? name : name.substring(0, 80).trim();
  }

  static String _extensionForUrl(String raw, {required String fallback}) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.pathSegments.isEmpty) {
      return fallback;
    }
    final extension = p.extension(uri.pathSegments.last).toLowerCase();
    if (extension.isEmpty ||
        extension.length > 8 ||
        !RegExp(r'^\.[a-z0-9]+$').hasMatch(extension)) {
      return fallback;
    }
    return extension;
  }

  static int _parseTotalFromContentRange(String? value) {
    if (value == null) {
      return 0;
    }
    final match = RegExp(r'/(\d+)$').firstMatch(value);
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  static Uri _resolveFinalUri(Uri original, List<RedirectInfo> redirects) {
    if (redirects.isEmpty) {
      return original;
    }
    final location = redirects.last.location;
    return location.hasScheme ? location : original.resolveUri(location);
  }

  static String _shortError(Object error) {
    final message = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return message.length <= 400 ? message : '${message.substring(0, 397)}...';
  }

  @override
  void dispose() {
    _disposed = true;
    for (final control in _controls.values) {
      control.cancelled = true;
    }
    _queue.clear();
    _httpClient.close(force: true);
    super.dispose();
  }
}

class _TaskControl {
  bool cancelled = false;
  bool resumeRequested = false;
}

class _DownloadPaused implements Exception {
  const _DownloadPaused();
}
