import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../data/library_repository.dart';
import '../data/models.dart';
import '../theme/solara_theme.dart';
import 'library_scanner.dart';

class LibraryController extends ChangeNotifier {
  LibraryController({required this.repository, required this.scanner});

  final LibraryRepository repository;
  final LibraryScanner scanner;

  static const _maxSearchHistory = 20;

  bool _initialized = false;
  bool _isScanning = false;
  bool _disposed = false;
  double _scanFraction = 0;
  String _scanLabel = '准备就绪';
  String _query = '';
  String _sortKey = 'updated';
  int? _folderFilterId;
  String? _lastScanMessage;
  ThemeMode _themeMode = ThemeMode.system;
  String _themeColorKey = SolaraTheme.defaultColorKey;
  String _cardDisplayMode = 'brief';
  bool _showFavoriteStatusOnTile = true;
  bool _showHistoryStatusOnTile = true;
  List<String> _searchHistory = const [];
  List<FolderRecord> _folders = const [];
  List<LibraryVideo> _videos = const [];
  List<HistoryEntry> _history = const [];
  List<HistoryEntry> _continueWatching = const [];

  bool get initialized => _initialized;
  bool get isScanning => _isScanning;
  double get scanFraction => _scanFraction;
  String get scanLabel => _scanLabel;
  String get query => _query;
  String get sortKey => _sortKey;
  int? get folderFilterId => _folderFilterId;
  String? get lastScanMessage => _lastScanMessage;
  ThemeMode get themeMode => _themeMode;
  String get themeColorKey => _themeColorKey;
  Color get themeSeedColor => SolaraTheme.seedColorFor(_themeColorKey);
  String get cardDisplayMode => _cardDisplayMode;
  bool get isDetailedCardMode => _cardDisplayMode == 'detailed';
  bool get showFavoriteStatusOnTile => _showFavoriteStatusOnTile;
  bool get showHistoryStatusOnTile => _showHistoryStatusOnTile;
  List<String> get searchHistory => _searchHistory;
  List<FolderRecord> get folders => _folders;
  List<LibraryVideo> get videos => _videos;
  List<HistoryEntry> get history => _history;
  List<HistoryEntry> get continueWatching => _continueWatching;

  LibrarySort get sort => switch (_sortKey) {
    'title' => LibrarySort.title,
    'added' => LibrarySort.recentlyAdded,
    _ => LibrarySort.recentlyUpdated,
  };

  Future<void> initialize({bool autoScan = true}) async {
    final savedTheme = await repository.getSetting('theme_mode');
    _themeMode = switch (savedTheme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final savedColor = await repository.getSetting('theme_color');
    _themeColorKey =
        savedColor != null &&
            SolaraTheme.colorOptions.any((item) => item.key == savedColor)
        ? savedColor
        : SolaraTheme.defaultColorKey;
    final savedDisplayMode = await repository.getSetting('card_display_mode');
    _cardDisplayMode = savedDisplayMode == 'detailed' ? 'detailed' : 'brief';
    final savedFavBadge = await repository.getSetting(
      'show_favorite_status_on_tile',
    );
    _showFavoriteStatusOnTile = savedFavBadge != 'false';
    final savedHistoryBadge = await repository.getSetting(
      'show_history_status_on_tile',
    );
    _showHistoryStatusOnTile = savedHistoryBadge != 'false';
    final savedSearchHistory = await repository.getSetting('search_history');
    if (savedSearchHistory != null && savedSearchHistory.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedSearchHistory);
        if (decoded is List) {
          _searchHistory = [
            for (final item in decoded)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ];
        }
      } catch (_) {
        _searchHistory = const [];
      }
    }
    await refresh();
    _initialized = true;
    _notify();
    if (autoScan) {
      unawaited(scanAll());
    }
  }

  Future<void> refresh() async {
    _folders = await repository.listFolders();
    _history = await repository.getHistory();
    _continueWatching = await repository.getContinueWatching();
    await _reloadVideos();
    _notify();
  }

  Future<void> _reloadVideos() async {
    _videos = await repository.getVideos(
      query: _query,
      folderId: _folderFilterId,
      sort: sort,
    );
  }

  Future<void> setQuery(String value) async {
    if (_query == value) {
      return;
    }
    _query = value;
    await _reloadVideos();
    _notify();
  }

  Future<void> clearQuery() => setQuery('');

  Future<void> setSort(String key) async {
    if (_sortKey == key) {
      return;
    }
    _sortKey = key;
    await _reloadVideos();
    _notify();
  }

  Future<void> setFolderFilter(int? folderId) async {
    if (_folderFilterId == folderId) {
      return;
    }
    _folderFilterId = folderId;
    await _reloadVideos();
    _notify();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) {
      return;
    }
    _themeMode = mode;
    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await repository.setSetting('theme_mode', value);
    _notify();
  }

  Future<void> setThemeColor(String key) async {
    final valid = SolaraTheme.colorOptions.any((item) => item.key == key);
    if (!valid || _themeColorKey == key) {
      return;
    }
    _themeColorKey = key;
    await repository.setSetting('theme_color', key);
    _notify();
  }

  Future<void> setCardDisplayMode(String mode) async {
    final normalized = mode == 'detailed' ? 'detailed' : 'brief';
    if (_cardDisplayMode == normalized) {
      return;
    }
    _cardDisplayMode = normalized;
    await repository.setSetting('card_display_mode', normalized);
    _notify();
  }

  Future<void> toggleCardDisplayMode() =>
      setCardDisplayMode(isDetailedCardMode ? 'brief' : 'detailed');

  Future<void> setShowFavoriteStatusOnTile(bool value) async {
    if (_showFavoriteStatusOnTile == value) {
      return;
    }
    _showFavoriteStatusOnTile = value;
    await repository.setSetting(
      'show_favorite_status_on_tile',
      value ? 'true' : 'false',
    );
    _notify();
  }

  Future<void> setShowHistoryStatusOnTile(bool value) async {
    if (_showHistoryStatusOnTile == value) {
      return;
    }
    _showHistoryStatusOnTile = value;
    await repository.setSetting(
      'show_history_status_on_tile',
      value ? 'true' : 'false',
    );
    _notify();
  }

  Future<void> addSearchHistory(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final next = <String>[
      trimmed,
      for (final item in _searchHistory)
        if (item != trimmed) item,
    ];
    if (next.length > _maxSearchHistory) {
      next.removeRange(_maxSearchHistory, next.length);
    }
    _searchHistory = next;
    await repository.setSetting('search_history', jsonEncode(next));
    _notify();
  }

  Future<void> removeSearchHistory(String value) async {
    final next = [
      for (final item in _searchHistory)
        if (item != value) item,
    ];
    if (next.length == _searchHistory.length) {
      return;
    }
    _searchHistory = next;
    await repository.setSetting('search_history', jsonEncode(next));
    _notify();
  }

  Future<void> clearSearchHistory() async {
    if (_searchHistory.isEmpty) {
      return;
    }
    _searchHistory = const [];
    await repository.setSetting('search_history', '[]');
    _notify();
  }

  Future<void> deleteHistory(int id) async {
    await repository.deleteHistory(id);
    await refresh();
  }

  Future<void> clearHistory() async {
    await repository.clearHistory();
    await refresh();
  }

  WatchRecord? latestWatchForLocalVideo(int videoId) {
    for (final entry in _history) {
      if (entry.record.sourceKey == 'local' &&
          entry.record.videoId == videoId) {
        return entry.record;
      }
    }
    return null;
  }

  WatchRecord? latestWatchForRemoteVideo(String sourceKey, String videoId) {
    for (final entry in _history) {
      if (entry.record.sourceKey == sourceKey &&
          entry.record.remoteVideoKey == videoId) {
        return entry.record;
      }
    }
    return null;
  }

  Future<int> addFolder(String path, {String? name}) async {
    final folderId = await repository.registerFolder(
      path: path,
      name: name ?? _folderDisplayName(path),
    );
    _lastScanMessage = null;
    await refresh();
    await scanFolder(folderId);
    return folderId;
  }

  Future<void> scanFolder(int folderId) async {
    if (_isScanning) {
      return;
    }
    _isScanning = true;
    _scanLabel = '准备扫描';
    _scanFraction = 0;
    _lastScanMessage = null;
    _notify();
    try {
      final summary = await scanner.scanFolder(
        folderId,
        onProgress: (progress) {
          _scanLabel = progress.label;
          _scanFraction = progress.fraction.clamp(0.0, 1.0);
          _notify();
        },
      );
      _lastScanMessage =
          '扫描完成：${summary.totalFiles} 个视频，更新 ${summary.probedFiles} 个'
          '${summary.failedProbes > 0 ? '，${summary.failedProbes} 个探测失败' : ''}';
      _scanLabel = '片库已更新';
      _scanFraction = 1;
      await refresh();
    } catch (error) {
      _lastScanMessage = '扫描失败：$error';
      _scanLabel = '扫描中断';
    } finally {
      _isScanning = false;
      _notify();
    }
  }

  Future<void> scanAll() async {
    if (_isScanning) {
      return;
    }
    final folderIds = _folders.map((folder) => folder.id).toList();
    if (folderIds.isEmpty) {
      return;
    }
    for (final folderId in folderIds) {
      await scanFolder(folderId);
    }
  }

  Future<void> removeFolder(int folderId) async {
    await repository.removeFolder(folderId);
    if (_folderFilterId == folderId) {
      _folderFilterId = null;
    }
    await refresh();
  }

  Future<List<LocalEpisode>> episodesFor(int videoId) =>
      repository.getEpisodes(videoId);

  Future<List<LocalSubtitle>> subtitlesFor(int episodeId) =>
      repository.getSubtitles(episodeId);

  Future<WatchRecord?> progressFor(int videoId, int episodeId) =>
      repository.getProgress(videoId: videoId, episodeId: episodeId);

  Future<List<DatabaseDiagnostic>> diagnostics() => repository.getDiagnostics();

  String _folderDisplayName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/').where((part) => part.isNotEmpty);
    return parts.isEmpty ? path : parts.last;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
