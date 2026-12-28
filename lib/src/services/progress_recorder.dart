import 'dart:async';

import '../data/library_repository.dart';
import '../data/models.dart';

class ProgressRecorder {
  ProgressRecorder({
    required this.repository,
    required this.video,
    required this.episode,
    this.interval = const Duration(seconds: 5),
  }) : _remote = null;

  ProgressRecorder.remote({
    required this.repository,
    required String sourceKey,
    required String videoKey,
    required String episodeKey,
    required String title,
    required String episodeTitle,
    required String lineName,
    String? coverPath,
    this.interval = const Duration(seconds: 5),
  }) : video = null,
       episode = null,
       _remote = _RemoteProgressTarget(
         sourceKey: sourceKey,
         videoKey: videoKey,
         episodeKey: episodeKey,
         title: title,
         episodeTitle: episodeTitle,
         lineName: lineName,
         coverPath: coverPath,
       );

  final LibraryRepository repository;
  final LibraryVideo? video;
  final LocalEpisode? episode;
  final _RemoteProgressTarget? _remote;
  final Duration interval;

  Timer? _timer;
  bool _dirty = false;
  bool _flushing = false;
  bool _hasSnapshot = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration? _lastSavedPosition;
  Duration? _lastSavedDuration;
  Object? lastError;

  void start() {
    _timer ??= Timer.periodic(interval, (_) {
      unawaited(flush());
    });
  }

  void report(Duration position, Duration duration) {
    if (position.isNegative) {
      return;
    }
    _hasSnapshot = true;
    _position = position;
    _duration = duration;
    _dirty = true;
  }

  Future<void> flush({bool force = false}) async {
    if (!_hasSnapshot || _flushing) {
      return;
    }
    if (_position == _lastSavedPosition && _duration == _lastSavedDuration) {
      _dirty = false;
      return;
    }
    if (!force && !_dirty) {
      return;
    }

    _flushing = true;
    _dirty = false;
    final position = _position;
    final duration = _duration;
    try {
      final remote = _remote;
      if (remote != null) {
        await repository.saveRemoteWatchProgress(
          sourceKey: remote.sourceKey,
          videoKey: remote.videoKey,
          episodeKey: remote.episodeKey,
          title: remote.title,
          episodeTitle: remote.episodeTitle,
          lineName: remote.lineName,
          coverPath: remote.coverPath,
          positionMs: position.inMilliseconds,
          durationMs: duration.inMilliseconds,
        );
      } else {
        await repository.saveWatchProgress(
          video: video!,
          episode: episode!,
          positionMs: position.inMilliseconds,
          durationMs: duration.inMilliseconds,
        );
      }
      _lastSavedPosition = position;
      _lastSavedDuration = duration;
      lastError = null;
    } catch (error) {
      lastError = error;
      _dirty = true;
    } finally {
      _flushing = false;
      if (!_dirty && _position != _lastSavedPosition && _hasSnapshot) {
        _dirty = true;
      }
    }
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    await flush(force: true);
  }
}

class _RemoteProgressTarget {
  const _RemoteProgressTarget({
    required this.sourceKey,
    required this.videoKey,
    required this.episodeKey,
    required this.title,
    required this.episodeTitle,
    required this.lineName,
    this.coverPath,
  });

  final String sourceKey;
  final String videoKey;
  final String episodeKey;
  final String title;
  final String episodeTitle;
  final String lineName;
  final String? coverPath;
}
