import '../plugins/plugin_source.dart';
import 'bilibili_source.dart';
import 'discovery_models.dart';
import 'maccms_source.dart';
import 'remote_file_models.dart';
import 'ytdlp_source.dart';

class SourceCheckResult {
  const SourceCheckResult({
    required this.ok,
    required this.latencyMs,
    required this.summary,
    required this.checkedAt,
    this.error,
  });

  final bool ok;
  final int latencyMs;
  final String summary;
  final String? error;
  final DateTime checkedAt;
}

class SourceHealthChecker {
  const SourceHealthChecker._();

  static Future<SourceCheckResult> check(
    VideoDiscoverySource provider, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final sw = Stopwatch()..start();
    try {
      final summary = await _probe(provider).timeout(timeout);
      sw.stop();
      return SourceCheckResult(
        ok: true,
        latencyMs: sw.elapsedMilliseconds,
        summary: summary,
        checkedAt: DateTime.now(),
      );
    } catch (error) {
      sw.stop();
      final message = error.toString().replaceFirst(
        RegExp(r'^[A-Za-z0-9_]+Exception:\s*'),
        '',
      );
      return SourceCheckResult(
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        summary: '连接失败',
        error: message,
        checkedAt: DateTime.now(),
      );
    }
  }

  static Future<String> _probe(VideoDiscoverySource provider) async {
    if (provider is MacCmsSource) {
      final page = await provider.client.list(page: 1);
      return '${page.categories.length} 分类 · ${page.items.length} 条';
    }
    if (provider is RemoteFileSource) {
      final page = await provider.getCategory(
        categoryId: provider.categoryConfigs.first.id,
        path: provider.config.rootPath,
        page: 1,
      );
      return '根目录 ${page.items.length} 项';
    }
    if (provider is YtDlpSource) {
      final available = provider.bridge.available;
      if (!available) {
        throw const FormatException('未检测到 yt-dlp 可执行文件');
      }
      return 'yt-dlp 就绪';
    }
    if (provider is PluginSource) {
      if (provider.exploreConfigs.isNotEmpty) {
        final cfg = provider.exploreConfigs.first;
        final result = await provider.getExplore(
          exploreId: cfg.id,
          subTabId: cfg.subTabs.isEmpty ? null : cfg.subTabs.first.id,
          page: 1,
        );
        return '探索 ${result.items.length} 条';
      }
      if (provider.categoryConfigs.isNotEmpty) {
        final groups = await provider.getCategories(
          provider.categoryConfigs.first.id,
        );
        return '分类组 ${groups.length} 个';
      }
      return '脚本已加载';
    }
    if (provider is BilibiliSource) {
      final cfg = provider.exploreConfigs.first;
      final result = await provider.getExplore(
        exploreId: cfg.id,
        subTabId: cfg.subTabs.isEmpty ? null : cfg.subTabs.first.id,
        page: 1,
      );
      return '探索 ${result.items.length} 条';
    }
    if (provider.exploreConfigs.isNotEmpty) {
      final cfg = provider.exploreConfigs.first;
      final result = await provider.getExplore(
        exploreId: cfg.id,
        subTabId: cfg.subTabs.isEmpty ? null : cfg.subTabs.first.id,
        page: 1,
      );
      return '本地 ${result.items.length} 条';
    }
    return '就绪';
  }
}
