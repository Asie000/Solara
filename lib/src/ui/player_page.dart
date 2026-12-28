import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../data/models.dart';
import '../media/danmaku.dart';
import '../services/library_controller.dart';
import '../services/progress_recorder.dart';
import 'format.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.controller,
    required this.video,
    required this.episode,
    required this.episodes,
    this.remote = false,
    this.progressSourceKey,
    this.progressVideoKey,
    this.progressLineName,
    this.danmakuLoader,
  });

  final LibraryController controller;
  final LibraryVideo video;
  final LocalEpisode episode;
  final List<LocalEpisode> episodes;
  final bool remote;
  final String? progressSourceKey;
  final String? progressVideoKey;
  final String? progressLineName;
  final Future<List<DanmakuEntry>> Function(LocalEpisode episode)?
  danmakuLoader;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _videoController;
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  late LocalEpisode _episode;
  late List<LocalEpisode> _episodes;
  List<LocalSubtitle> _subtitles = const [];
  List<DanmakuEntry> _danmaku = const [];
  List<DanmakuEntry> _allDanmaku = const [];
  DanmakuSettings _danmakuSettings = const DanmakuSettings();
  final _danmakuKeywordController = TextEditingController();
  ProgressRecorder? _recorder;
  Timer? _controlsTimer;
  Timer? _noticeTimer;
  Timer? _danmakuSaveTimer;
  int _subtitleIndex = -1;
  int _openGeneration = 0;
  bool _initializing = true;
  bool _playing = false;
  bool _wasPlaying = false;
  bool _buffering = true;
  bool _completed = false;
  bool _controlsVisible = true;
  bool _isFullscreen = false;
  bool _danmakuPanelVisible = false;
  bool _leaving = false;
  bool _shutdownStarted = false;
  double _volume = 100;
  double _rate = 1;
  double _volumeBeforeMute = 100;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;
  String? _resumeNotice;

  @override
  void initState() {
    super.initState();
    _episode = widget.episode;
    _episodes = widget.episodes;
    unawaited(_loadDanmakuSettings());
    _player = Player(
      configuration: PlayerConfiguration(
        title: 'Solara · ${widget.video.title}',
        libass: true,
        bufferSize: 48 * 1024 * 1024,
      ),
    );
    _videoController = VideoController(_player);
    _bindPlayerStreams();
    _openEpisode(_episode, initial: true);
  }

  void _bindPlayerStreams() {
    _subscriptions.add(
      _player.stream.position.listen((position) {
        if (!mounted) {
          return;
        }
        setState(() => _position = position);
        _recorder?.report(position, _duration);
      }),
    );
    _subscriptions.add(
      _player.stream.duration.listen((duration) {
        if (!mounted) {
          return;
        }
        setState(() => _duration = duration);
        _recorder?.report(_position, duration);
      }),
    );
    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        if (!mounted) {
          return;
        }
        if (_wasPlaying && !playing) {
          unawaited(_recorder?.flush(force: true));
        }
        _wasPlaying = playing;
        setState(() => _playing = playing);
        if (playing) {
          _scheduleControlsHide();
        } else {
          _controlsTimer?.cancel();
          if (mounted) {
            setState(() => _controlsVisible = true);
          }
        }
      }),
    );
    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        if (mounted) {
          setState(() => _buffering = buffering);
        }
      }),
    );
    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        if (mounted) {
          setState(() => _completed = completed);
        }
        if (completed) {
          unawaited(_recorder?.flush(force: true));
        }
      }),
    );
    _subscriptions.add(
      _player.stream.volume.listen((volume) {
        if (mounted) {
          setState(() => _volume = volume);
        }
      }),
    );
    _subscriptions.add(
      _player.stream.rate.listen((rate) {
        if (mounted) {
          setState(() => _rate = rate);
        }
      }),
    );
    _subscriptions.add(
      _player.stream.error.listen((message) {
        if (mounted) {
          setState(() {
            _error = message;
            _initializing = false;
          });
        }
      }),
    );
  }

  Future<void> _loadDanmakuSettings() async {
    final raw = await widget.controller.repository.getSetting(
      'danmaku_settings',
    );
    if (!mounted) {
      return;
    }
    var settings = const DanmakuSettings();
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          settings = DanmakuSettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {
        // Keep defaults when the stored configuration is invalid.
      }
    }
    _danmakuKeywordController.text = settings.blockedKeywords.join(', ');
    setState(() {
      _danmakuSettings = settings;
      _danmaku = _filterDanmaku(_allDanmaku, settings);
    });
  }

  Future<void> _openEpisode(
    LocalEpisode episode, {
    bool initial = false,
  }) async {
    final generation = ++_openGeneration;
    await _recorder?.stop();
    _recorder = null;
    if (mounted) {
      setState(() {
        _episode = episode;
        _initializing = true;
        _buffering = true;
        _completed = false;
        _error = null;
        _position = Duration.zero;
        _duration = Duration(milliseconds: episode.durationMs);
        _subtitles = const [];
        _danmaku = const [];
        _allDanmaku = const [];
        _subtitleIndex = -1;
        _resumeNotice = null;
      });
    }

    try {
      await _player.open(
        Media(
          widget.remote
              ? episode.filePath
              : Uri.file(episode.filePath).toString(),
        ),
        play: false,
      );
      if (generation != _openGeneration || !mounted) {
        return;
      }
      if (widget.danmakuLoader != null) {
        try {
          final entries = await widget.danmakuLoader!(episode);
          if (generation == _openGeneration && mounted) {
            setState(() {
              _allDanmaku = entries;
              _danmaku = _filterDanmaku(entries, _danmakuSettings);
            });
          }
        } catch (_) {
          // Playback does not depend on danmaku availability.
        }
      }
      if (!widget.remote) {
        _recorder = ProgressRecorder(
          repository: widget.controller.repository,
          video: widget.video,
          episode: episode,
        )..start();

        final saved = await widget.controller.progressFor(
          widget.video.id,
          episode.id,
        );
        if (generation != _openGeneration || !mounted) {
          return;
        }
        if (saved != null && saved.canResume) {
          final resumeAt = Duration(milliseconds: saved.positionMs);
          await _player.seek(resumeAt);
          if (generation != _openGeneration || !mounted) {
            return;
          }
          final notice = '已从 ${formatClock(resumeAt)} 继续播放';
          setState(() => _resumeNotice = notice);
          _noticeTimer?.cancel();
          _noticeTimer = Timer(const Duration(seconds: 3), () {
            if (mounted) {
              setState(() => _resumeNotice = null);
            }
          });
        }

        final subtitles = await widget.controller.subtitlesFor(episode.id);
        if (generation != _openGeneration || !mounted) {
          return;
        }
        _subtitles = subtitles;
        if (subtitles.isNotEmpty) {
          await _selectSubtitle(0);
        } else {
          await _player.setSubtitleTrack(SubtitleTrack.no());
        }
      } else {
        final sourceKey = widget.progressSourceKey;
        if (sourceKey != null) {
          final videoKey = widget.progressVideoKey ?? widget.video.groupKey;
          _recorder = ProgressRecorder.remote(
            repository: widget.controller.repository,
            sourceKey: sourceKey,
            videoKey: videoKey,
            episodeKey: episode.id.toString(),
            title: widget.video.title,
            episodeTitle: episode.title,
            lineName: widget.progressLineName ?? '',
            coverPath: widget.video.coverPath,
          )..start();
          final saved = await widget.controller.repository.getRemoteProgress(
            sourceKey: sourceKey,
            videoKey: videoKey,
            episodeKey: episode.id.toString(),
          );
          if (generation != _openGeneration || !mounted) {
            return;
          }
          if (saved != null && saved.canResume) {
            final resumeAt = Duration(milliseconds: saved.positionMs);
            await _player.seek(resumeAt);
            if (generation != _openGeneration || !mounted) {
              return;
            }
            setState(() {
              _resumeNotice = '已从 ${formatClock(resumeAt)} 继续播放';
            });
            _noticeTimer?.cancel();
            _noticeTimer = Timer(const Duration(seconds: 3), () {
              if (mounted) {
                setState(() => _resumeNotice = null);
              }
            });
          }
        }
        await _player.setSubtitleTrack(SubtitleTrack.no());
      }

      await _player.setVolume(100);
      await _player.setRate(1);
      if (generation != _openGeneration || !mounted) {
        return;
      }
      setState(() => _initializing = false);
      await _player.play();
    } catch (error) {
      if (mounted && generation == _openGeneration) {
        setState(() {
          _initializing = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _selectSubtitle(int index) async {
    if (index < 0 || index >= _subtitles.length) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      if (mounted) {
        setState(() => _subtitleIndex = -1);
      }
      return;
    }
    final subtitle = _subtitles[index];
    await _player.setSubtitleTrack(
      SubtitleTrack.uri(
        Uri.file(subtitle.filePath).toString(),
        title: subtitle.label,
        language: subtitle.language,
      ),
    );
    if (mounted) {
      setState(() => _subtitleIndex = index);
    }
  }

  Future<void> _togglePlay() async {
    if (_completed ||
        (_duration > Duration.zero &&
            _position >= _duration - const Duration(milliseconds: 350))) {
      await _player.seek(Duration.zero);
      await _player.play();
      return;
    }
    if (_playing) {
      await _player.pause();
      await _recorder?.flush(force: true);
    } else {
      await _player.play();
    }
  }

  Future<void> _seekRelative(Duration offset) async {
    final target = _position + offset;
    final clamped = Duration(
      milliseconds: target.inMilliseconds.clamp(
        0,
        _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1 << 40,
      ),
    );
    await _player.seek(clamped);
    if (mounted) {
      setState(() => _position = clamped);
      _revealControls();
    }
  }

  Future<void> _seekTo(double milliseconds) async {
    final target = Duration(milliseconds: milliseconds.round());
    await _player.seek(target);
    _recorder?.report(target, _duration);
    _revealControls();
  }

  Future<void> _toggleMute() async {
    if (_volume > 0) {
      _volumeBeforeMute = _volume;
      await _player.setVolume(0);
    } else {
      await _player.setVolume(_volumeBeforeMute.clamp(20, 100));
    }
  }

  Future<void> _toggleFullscreen() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final window = WindowManager.instance.getCurrent();
      if (window != null) {
        final next = !window.isFullScreen;
        window.isFullScreen = next;
        if (mounted) {
          setState(() => _isFullscreen = next);
        }
      }
      return;
    }
    final next = !_isFullscreen;
    await SystemChrome.setEnabledSystemUIMode(
      next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    if (mounted) {
      setState(() => _isFullscreen = next);
    }
  }

  Future<void> _leave() async {
    if (_leaving) {
      return;
    }
    _leaving = true;
    _controlsTimer?.cancel();
    await _shutdownPlayer();
    if (_isFullscreen &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      WindowManager.instance.getCurrent()?.isFullScreen = false;
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _shutdownPlayer() async {
    if (_shutdownStarted) {
      return;
    }
    _shutdownStarted = true;
    _openGeneration++;
    _controlsTimer?.cancel();
    _noticeTimer?.cancel();
    _danmakuSaveTimer?.cancel();
    for (final subscription in _subscriptions) {
      try {
        await subscription.cancel();
      } catch (_) {
        // Continue releasing the remaining player resources.
      }
    }
    _subscriptions.clear();
    try {
      await _recorder?.stop();
    } catch (_) {
      // Progress persistence must not prevent player shutdown.
    }
    _recorder = null;
    try {
      await _player.dispose();
    } catch (_) {
      // The native player may already be tearing down after a failed open.
    }
  }

  Future<void> _handleEscape() async {
    if (_isFullscreen) {
      await _toggleFullscreen();
    } else {
      await _leave();
    }
  }

  void _scheduleControlsHide() {
    _controlsTimer?.cancel();
    if (!_playing) {
      return;
    }
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _playing && !_danmakuPanelVisible) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _revealControls() {
    if (!_controlsVisible && mounted) {
      setState(() => _controlsVisible = true);
    }
    _scheduleControlsHide();
  }

  void _toggleControls() {
    _controlsTimer?.cancel();
    if (_controlsVisible && _playing) {
      setState(() {
        _controlsVisible = false;
        _danmakuPanelVisible = false;
      });
    } else {
      setState(() => _controlsVisible = true);
      _scheduleControlsHide();
    }
  }

  void _toggleDanmakuPanel() {
    _controlsTimer?.cancel();
    setState(() {
      _controlsVisible = true;
      _danmakuPanelVisible = !_danmakuPanelVisible;
    });
    if (!_danmakuPanelVisible) {
      _scheduleControlsHide();
    }
  }

  void _updateDanmakuSettings(DanmakuSettings settings) {
    setState(() {
      _danmakuSettings = settings;
      _danmaku = _filterDanmaku(_allDanmaku, settings);
    });
    _danmakuSaveTimer?.cancel();
    _danmakuSaveTimer = Timer(const Duration(milliseconds: 260), () {
      unawaited(
        widget.controller.repository.setSetting(
          'danmaku_settings',
          jsonEncode(settings.toJson()),
        ),
      );
    });
  }

  void _applyDanmakuKeywords(String raw) {
    final keywords = raw
        .split(RegExp(r'[,，\n]+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    _updateDanmakuSettings(
      _danmakuSettings.copyWith(blockedKeywords: keywords),
    );
  }

  static List<DanmakuEntry> _filterDanmaku(
    Iterable<DanmakuEntry> entries,
    DanmakuSettings settings,
  ) {
    if (!settings.enabled) {
      return const [];
    }
    return [
      for (final entry in entries)
        if (!settings.blocks(entry.text)) entry,
    ];
  }

  @override
  void dispose() {
    _controlsTimer?.cancel();
    _noticeTimer?.cancel();
    _danmakuSaveTimer?.cancel();
    _danmakuKeywordController.dispose();
    unawaited(_shutdownPlayer());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.space): () {
        unawaited(_togglePlay());
      },
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
        unawaited(_seekRelative(const Duration(seconds: -10)));
      },
      const SingleActivator(LogicalKeyboardKey.arrowRight): () {
        unawaited(_seekRelative(const Duration(seconds: 10)));
      },
      const SingleActivator(LogicalKeyboardKey.arrowUp): () {
        unawaited(_player.setVolume((_volume + 5).clamp(0, 100)));
      },
      const SingleActivator(LogicalKeyboardKey.arrowDown): () {
        unawaited(_player.setVolume((_volume - 5).clamp(0, 100)));
      },
      const SingleActivator(LogicalKeyboardKey.keyM): () {
        unawaited(_toggleMute());
      },
      const SingleActivator(LogicalKeyboardKey.keyF): () {
        unawaited(_toggleFullscreen());
      },
      const SingleActivator(LogicalKeyboardKey.escape): () {
        unawaited(_handleEscape());
      },
    };

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          unawaited(_leave());
        }
      },
      child: CallbackShortcuts(
        bindings: shortcuts,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: MouseRegion(
              onHover: (_) => _revealControls(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Video(
                    controller: _videoController,
                    controls: NoVideoControls,
                    fit: BoxFit.contain,
                    fill: Colors.black,
                    subtitleViewConfiguration: const SubtitleViewConfiguration(
                      padding: EdgeInsets.fromLTRB(32, 0, 32, 86),
                      style: TextStyle(
                        fontFamily: 'Noto Sans CJK',
                        fontFamilyFallback: [
                          'Segoe UI',
                          'Microsoft YaHei UI',
                          'PingFang SC',
                          'Noto Sans CJK SC',
                        ],
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                        letterSpacing: 0,
                        color: Colors.white,
                        backgroundColor: Color(0x88000000),
                      ),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _toggleControls,
                    onDoubleTap: () {
                      unawaited(_togglePlay());
                    },
                  ),
                  if (_danmaku.isNotEmpty)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: DanmakuPainter(
                            entries: _danmaku,
                            positionMs: _position.inMilliseconds,
                            opacity: _danmakuSettings.opacity,
                            fontSize: _danmakuSettings.fontSize,
                          ),
                        ),
                      ),
                    ),
                  if (_initializing || _buffering)
                    Center(
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: CircularProgressIndicator(
                          color: Theme.of(context).colorScheme.primary,
                          strokeWidth: 3,
                        ),
                      ),
                    )
                  else if (_error == null && !_playing)
                    Center(child: _CenterPlayButton(onPressed: _togglePlay)),
                  if (_error != null)
                    _ErrorOverlay(message: _error!, onBack: _leave),
                  _buildTopBar(context),
                  if (_danmakuPanelVisible) _buildDanmakuPanel(context),
                  _buildBottomControls(context),
                  if (_resumeNotice != null)
                    Positioned(
                      top: 76,
                      left: 24,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.replay,
                                color: Theme.of(context).colorScheme.primary,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _resumeNotice!,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    if (!_controlsVisible) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: AnimatedOpacity(
        opacity: _controlsVisible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.78),
                Colors.transparent,
              ],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 34),
              child: Row(
                children: [
                  _ControlButton(
                    icon: Icons.arrow_back,
                    tooltip: '返回片库',
                    onPressed: _leave,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.video.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(color: Colors.white),
                        ),
                        if (_episodes.length > 1 ||
                            _episode.title != widget.video.title)
                          Text(
                            _episode.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                          ),
                      ],
                    ),
                  ),
                  if (widget.danmakuLoader != null)
                    _ControlButton(
                      icon: Icons.comment,
                      tooltip: '弹幕设置',
                      onPressed: _toggleDanmakuPanel,
                    ),
                  if (_episodes.length > 1)
                    PopupMenuButton<int>(
                      tooltip: '切换剧集',
                      color: scheme.surface,
                      onSelected: (episodeId) {
                        final next = _episodes
                            .where((item) => item.id == episodeId)
                            .firstOrNull;
                        if (next != null && next.id != _episode.id) {
                          unawaited(_openEpisode(next));
                        }
                      },
                      itemBuilder: (context) => [
                        for (final episode in _episodes)
                          PopupMenuItem(
                            value: episode.id,
                            child: Row(
                              children: [
                                Icon(
                                  episode.id == _episode.id
                                      ? Icons.play_circle_filled
                                      : Icons.play_arrow,
                                  size: 16,
                                  color: episode.id == _episode.id
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    episode.title,
                                    style: TextStyle(
                                      color: episode.id == _episode.id
                                          ? scheme.primary
                                          : scheme.onSurface,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      child: const _ControlSurface(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.video_library_outlined,
                              color: Colors.white,
                              size: 19,
                            ),
                            SizedBox(width: 6),
                            Text('选集', style: TextStyle(color: Colors.white)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDanmakuPanel(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final panelWidth = width < 390 ? width - 24 : 340.0;
    return Positioned(
      top: 72,
      right: 12,
      width: panelWidth,
      child: Material(
        color: const Color(0xEB171717),
        elevation: 8,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.comment, color: Colors.white, size: 18),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '弹幕设置',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭弹幕设置',
                    visualDensity: VisualDensity.compact,
                    onPressed: _toggleDanmakuPanel,
                    icon: const Icon(
                      Icons.close,
                      color: Colors.white70,
                      size: 19,
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  '弹幕总开关',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
                value: _danmakuSettings.enabled,
                onChanged: (value) {
                  _updateDanmakuSettings(
                    _danmakuSettings.copyWith(enabled: value),
                  );
                },
              ),
              _DanmakuSliderRow(
                label: '透明度',
                valueText: '${(_danmakuSettings.opacity * 100).round()}%',
                child: Slider(
                  value: _danmakuSettings.opacity,
                  min: 0.1,
                  max: 1,
                  onChanged: _danmakuSettings.enabled
                      ? (value) => _updateDanmakuSettings(
                          _danmakuSettings.copyWith(opacity: value),
                        )
                      : null,
                ),
              ),
              _DanmakuSliderRow(
                label: '字号',
                valueText: '${_danmakuSettings.fontSize.round()}',
                child: Slider(
                  value: _danmakuSettings.fontSize,
                  min: 12,
                  max: 34,
                  divisions: 22,
                  onChanged: _danmakuSettings.enabled
                      ? (value) => _updateDanmakuSettings(
                          _danmakuSettings.copyWith(fontSize: value),
                        )
                      : null,
                ),
              ),
              TextField(
                controller: _danmakuKeywordController,
                enabled: _danmakuSettings.enabled,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                textInputAction: TextInputAction.done,
                onSubmitted: _applyDanmakuKeywords,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '关键词屏蔽（逗号分隔）',
                  labelStyle: const TextStyle(color: Colors.white60),
                  suffixIcon: IconButton(
                    tooltip: '应用屏蔽词',
                    onPressed: _danmakuSettings.enabled
                        ? () => _applyDanmakuKeywords(
                            _danmakuKeywordController.text,
                          )
                        : null,
                    icon: const Icon(
                      Icons.check,
                      color: Colors.white70,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomControls(BuildContext context) {
    if (!_controlsVisible) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final maxMilliseconds = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds
        : 1;
    final sliderValue = _position.inMilliseconds
        .clamp(0, maxMilliseconds)
        .toDouble();
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: AnimatedOpacity(
        opacity: _controlsVisible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [
                Colors.black.withValues(alpha: 0.86),
                Colors.transparent,
              ],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 46, 14, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: scheme.primary,
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                      thumbColor: scheme.primary,
                      overlayColor: scheme.primary.withValues(alpha: 0.2),
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6,
                      ),
                    ),
                    child: Slider(
                      value: sliderValue,
                      max: maxMilliseconds.toDouble(),
                      onChanged: _duration > Duration.zero
                          ? (value) {
                              setState(() {
                                _position = Duration(
                                  milliseconds: value.round(),
                                );
                              });
                            }
                          : null,
                      onChangeEnd: _duration > Duration.zero
                          ? (value) => unawaited(_seekTo(value))
                          : null,
                    ),
                  ),
                  Row(
                    children: [
                      _ControlButton(
                        icon: _playing
                            ? Icons.pause
                            : (_completed ? Icons.replay : Icons.play_arrow),
                        tooltip: _playing ? '暂停（空格）' : '播放（空格）',
                        size: 25,
                        filled: true,
                        onPressed: _togglePlay,
                      ),
                      const SizedBox(width: 4),
                      _ControlButton(
                        icon: Icons.replay_10,
                        tooltip: '后退 10 秒',
                        onPressed: () =>
                            _seekRelative(const Duration(seconds: -10)),
                      ),
                      _ControlButton(
                        icon: Icons.forward_10,
                        tooltip: '前进 10 秒',
                        onPressed: () =>
                            _seekRelative(const Duration(seconds: 10)),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${formatClock(_position)} / ${formatClock(_duration)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const Spacer(),
                      _ControlButton(
                        icon: _volume <= 0
                            ? Icons.volume_off
                            : (_volume < 50
                                  ? Icons.volume_down
                                  : Icons.volume_up),
                        tooltip: _volume <= 0 ? '取消静音（M）' : '静音（M）',
                        onPressed: _toggleMute,
                      ),
                      SizedBox(
                        width: 92,
                        child: Slider(
                          value: _volume.clamp(0, 100).toDouble(),
                          max: 100,
                          onChanged: (value) =>
                              unawaited(_player.setVolume(value)),
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (_subtitles.isNotEmpty)
                        PopupMenuButton<int>(
                          tooltip: '字幕',
                          initialValue: _subtitleIndex,
                          color: scheme.surface,
                          onSelected: (index) =>
                              unawaited(_selectSubtitle(index)),
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: -1,
                              child: Text(
                                '关闭字幕',
                                style: TextStyle(color: scheme.onSurface),
                              ),
                            ),
                            for (
                              var index = 0;
                              index < _subtitles.length;
                              index++
                            )
                              PopupMenuItem(
                                value: index,
                                child: Text(
                                  _subtitles[index].label,
                                  style: TextStyle(
                                    color: index == _subtitleIndex
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                              ),
                          ],
                          child: _ControlSurface(
                            child: Icon(
                              Icons.subtitles,
                              color: _subtitleIndex >= 0
                                  ? scheme.primary
                                  : Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      PopupMenuButton<double>(
                        tooltip: '播放速度',
                        color: scheme.surface,
                        onSelected: (rate) => unawaited(_player.setRate(rate)),
                        itemBuilder: (context) => [
                          for (final rate in const [0.75, 1.0, 1.25, 1.5, 2.0])
                            PopupMenuItem(
                              value: rate,
                              child: Text(
                                '${rate}x',
                                style: TextStyle(
                                  color: (rate - _rate).abs() < 0.01
                                      ? scheme.primary
                                      : scheme.onSurface,
                                ),
                              ),
                            ),
                        ],
                        child: _ControlSurface(
                          child: Text(
                            _rate == _rate.roundToDouble()
                                ? '${_rate.toInt()}.0x'
                                : '${_rate}x',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      _ControlButton(
                        icon: _isFullscreen
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                        tooltip: _isFullscreen ? '退出全屏（F）' : '全屏（F）',
                        onPressed: _toggleFullscreen,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DanmakuSliderRow extends StatelessWidget {
  const _DanmakuSliderRow({
    required this.label,
    required this.valueText,
    required this.child,
  });

  final String label;
  final String valueText;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const Spacer(),
            Text(
              valueText,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
        SizedBox(
          height: 34,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Theme.of(context).colorScheme.primary,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
              overlayColor: Colors.white12,
              trackHeight: 2.5,
            ),
            child: child,
          ),
        ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 20,
    this.filled = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onPressed,
        constraints: BoxConstraints.tightFor(
          width: filled ? 46 : 40,
          height: filled ? 46 : 40,
        ),
        style: IconButton.styleFrom(
          backgroundColor: filled
              ? scheme.primary
              : Colors.white.withValues(alpha: 0.08),
          foregroundColor: filled ? scheme.onPrimary : Colors.white,
          hoverColor: Colors.white.withValues(alpha: 0.16),
          highlightColor: Colors.white.withValues(alpha: 0.1),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        icon: Icon(icon, size: size),
      ),
    );
  }
}

class _ControlSurface extends StatelessWidget {
  const _ControlSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      constraints: const BoxConstraints(minWidth: 40),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: child,
    );
  }
}

class _CenterPlayButton extends StatelessWidget {
  const _CenterPlayButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primary,
      shape: const CircleBorder(),
      elevation: 0,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 68,
          height: 68,
          child: Icon(Icons.play_arrow, color: scheme.onPrimary, size: 30),
        ),
      ),
    );
  }
}

class _ErrorOverlay extends StatelessWidget {
  const _ErrorOverlay({required this.message, required this.onBack});

  final String message;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: const Color(0xE30B1210),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, color: scheme.error, size: 38),
                const SizedBox(height: 14),
                Text(
                  '无法播放这个视频',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(color: Colors.white),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: Colors.white70),
                ),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: onBack,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                  ),
                  icon: const Icon(Icons.arrow_back, size: 17),
                  label: const Text('返回片库'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
