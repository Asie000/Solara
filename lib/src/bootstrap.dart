import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'app_paths.dart';
import 'data/app_database.dart';
import 'data/library_repository.dart';
import 'discovery/bilibili_client.dart';
import 'discovery/bilibili_source.dart';
import 'discovery/discovery_cache.dart';
import 'discovery/discovery_controller.dart';
import 'discovery/discovery_models.dart';
import 'discovery/discovery_service.dart';
import 'discovery/local_discovery_source.dart';
import 'discovery/maccms_models.dart';
import 'discovery/maccms_source.dart';
import 'discovery/pinned_category_repository.dart';
import 'discovery/stream_cache.dart';
import 'discovery/alist_source.dart';
import 'discovery/remote_file_models.dart';
import 'discovery/webdav_source.dart';
import 'discovery/ytdlp_source.dart';
import 'downloads/download_manager.dart';
import 'downloads/download_repository.dart';
import 'media/media_kit_inspector.dart';
import 'proxy/stream_proxy.dart';
import 'plugins/plugin_manager.dart';
import 'plugins/plugin_repository.dart';
import 'plugins/ytdlp_bridge.dart';
import 'services/library_controller.dart';
import 'services/library_scanner.dart';
import 'sync/webdav_sync.dart';

class AppEnvironment {
  AppEnvironment._({
    required this.paths,
    required this.databases,
    required this.repository,
    required this.controller,
    required this.discoveryController,
    required this.proxy,
    required this.plugins,
    required this.downloads,
    required this.sync,
    required this.bilibili,
    required this.ytDlp,
  });

  final AppPaths paths;
  final SolaraDatabases databases;
  final LibraryRepository repository;
  final LibraryController controller;
  final DiscoveryController discoveryController;
  final StreamProxyService proxy;
  final PluginManager plugins;
  final DownloadManager downloads;
  final WebDavSyncService sync;
  final BilibiliSource bilibili;
  final YtDlpBridge ytDlp;

  static Future<AppEnvironment> bootstrap() async {
    WidgetsFlutterBinding.ensureInitialized();
    MediaKit.ensureInitialized();

    final support = await getApplicationSupportDirectory();
    final paths = AppPaths.fromRoot(support.path);
    final databases = SolaraDatabases.open(paths.rootDirectory);
    final repository = LibraryRepository(databases);
    final scanner = LibraryScanner(
      repository: repository,
      inspector: const MediaKitInspector(),
      thumbnailDirectory: paths.thumbnailDirectory,
    );
    final controller = LibraryController(
      repository: repository,
      scanner: scanner,
    );
    final savedFfmpegPath = await repository.getSetting('ffmpeg_path');
    final downloads = DownloadManager(
      repository: DownloadRepository(databases),
      library: repository,
      scanner: scanner,
      directory: paths.downloadsDirectory,
      ffmpegPath: savedFfmpegPath,
    );
    await downloads.initialize();
    final pluginRepository = PluginRepository(databases);
    final streamCache = StreamCacheStore(databases: databases);
    final bilibili = BilibiliSource(
      client: BilibiliClient(
        cookieProvider: (uri) =>
            pluginRepository.cookieHeaderFor('bilibili', uri),
        cache: streamCache,
      ),
    );
    final ytDlp = YtDlpBridge(
      executable: await repository.getSetting('ytdlp_path'),
      cookiesFile: await repository.getSetting('ytdlp_cookies_file'),
      cookiesFromBrowser: await repository.getSetting(
        'ytdlp_cookies_browser',
      ),
    );
    await ytDlp.initialize();
    final providers = <VideoDiscoverySource>[
      LocalDiscoverySource(repository: repository),
      bilibili,
      YtDlpSource(ytDlp, cache: streamCache),
    ];
    final plugins = PluginManager(
      repository: pluginRepository,
      ytDlpBridge: ytDlp,
      streamCache: streamCache,
    );
    providers.addAll(await plugins.loadAll());
    try {
      final savedSources = await repository.getSetting('maccms_sources');
      if (savedSources != null) {
        final decoded = jsonDecode(savedSources);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              providers.add(
                MacCmsSource.fromConfig(
                  MacCmsSourceConfig.fromJson(Map<String, dynamic>.from(item)),
                  cache: streamCache,
                ),
              );
            }
          }
        }
      }
    } catch (error) {
      debugPrint('Unable to load saved MacCMS sources: $error');
    }
    try {
      final savedSources = await repository.getSetting('remote_file_sources');
      if (savedSources != null) {
        final decoded = jsonDecode(savedSources);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) {
              continue;
            }
            final config = RemoteSourceConfig.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (config is WebDavSourceConfig) {
              providers.add(WebDavSource(config: config, cache: streamCache));
            } else if (config is AlistSourceConfig) {
              providers.add(AlistSource(config: config, cache: streamCache));
            }
          }
        }
      }
    } catch (error) {
      debugPrint('Unable to load saved remote file sources: $error');
    }
    final proxy = StreamProxyService();
    try {
      await proxy.start();
    } catch (error) {
      debugPrint('Unable to start loopback stream proxy: $error');
    }
    final disabledKeys = <String>{};
    try {
      final savedDisabled = await repository.getSetting('disabled_sources');
      if (savedDisabled != null && savedDisabled.isNotEmpty) {
        final decoded = jsonDecode(savedDisabled);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is String && item.isNotEmpty && item != 'local') {
              disabledKeys.add(item);
            }
          }
        }
      }
    } catch (error) {
      debugPrint('Unable to load disabled sources: $error');
    }
    final discoveryController = DiscoveryController(
      service: DiscoveryService(
        providers: providers,
        cache: DiscoveryCacheStore(databases: databases),
      ),
      pinnedCategories: PinnedCategoryRepository(databases),
      initialDisabledKeys: disabledKeys,
    );

    await controller.initialize();
    final sync = WebDavSyncService(
      databases: databases,
      rootDirectory: paths.rootDirectory,
    );
    return AppEnvironment._(
      paths: paths,
      databases: databases,
      repository: repository,
      controller: controller,
      discoveryController: discoveryController,
      proxy: proxy,
      plugins: plugins,
      downloads: downloads,
      sync: sync,
      bilibili: bilibili,
      ytDlp: ytDlp,
    );
  }

  void dispose() {
    unawaited(proxy.dispose());
    unawaited(plugins.dispose());
    downloads.dispose();
    bilibili.close();
    discoveryController.dispose();
    controller.dispose();
    databases.dispose();
  }
}

bool get isDesktopPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
