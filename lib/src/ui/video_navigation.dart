import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../discovery/bilibili_source.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/discovery_models.dart';
import '../discovery/maccms_source.dart';
import '../discovery/remote_file_models.dart';
import '../discovery/ytdlp_source.dart';
import '../downloads/download_manager.dart';
import '../plugins/plugin_source.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'bilibili_detail_page.dart';
import 'maccms_detail_page.dart';
import 'player_page.dart';
import 'plugin_detail_page.dart';
import 'remote_file_detail_page.dart';
import 'video_detail_page.dart';
import 'ytdlp_detail_page.dart';

Future<void> openLocalPlayer(
  BuildContext context,
  LibraryController controller,
  LibraryVideo video, {
  int? preferredEpisodeId,
}) async {
  final episodes = await controller.episodesFor(video.id);
  if (!context.mounted) {
    return;
  }
  if (episodes.isEmpty) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('没有找到可播放的视频文件')));
    return;
  }
  LocalEpisode selected = episodes.first;
  if (preferredEpisodeId != null) {
    for (final episode in episodes) {
      if (episode.id == preferredEpisodeId) {
        selected = episode;
        break;
      }
    }
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => PlayerPage(
        controller: controller,
        video: video,
        episode: selected,
        episodes: episodes,
      ),
    ),
  );
  await controller.refresh();
}

Future<void> openLocalDetails(
  BuildContext context,
  LibraryController controller,
  LibraryVideo video,
) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) =>
          VideoDetailPage(controller: controller, video: video),
    ),
  );
}

Future<void> openHistoryEntry({
  required BuildContext context,
  required HistoryEntry entry,
  required LibraryController controller,
  required DiscoveryController discovery,
  required StreamProxyService proxy,
  DownloadManager? downloads,
}) async {
  void showMessage(String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  final record = entry.record;
  if (record.sourceKey == 'local') {
    final video = entry.video;
    if (video == null) {
      showMessage('这个本地视频已经不在片库中');
      return;
    }
    await openLocalPlayer(
      context,
      controller,
      video,
      preferredEpisodeId: int.tryParse(record.episodeId),
    );
    await controller.refresh();
    return;
  }

  final videoKey = record.remoteVideoKey;
  final source = discovery.providerByKey(record.sourceKey);
  if (videoKey == null || videoKey.isEmpty) {
    showMessage('这条记录缺少远程视频标识');
    return;
  }
  if (source == null) {
    showMessage('找不到视频源「${record.sourceKey}」，请检查插件或源配置');
    return;
  }

  final resumeEpisodeId = int.tryParse(record.episodeId);
  late final Widget page;
  if (source is MacCmsSource) {
    final numericId = int.tryParse(videoKey);
    page = MacCmsDetailPage(
      source: source,
      card: VideoCard(
        sourceKey: source.sourceKey,
        videoId: videoKey,
        title: record.title,
        coverUrl: record.coverPath ?? '',
        payload: {'macCmsId': ?numericId},
      ),
      proxy: proxy,
      controller: controller,
      downloads: downloads,
      resumeLineName: record.lastLineName,
      resumeEpisodeTitle: record.episodeTitle,
      resumeEpisodeId: resumeEpisodeId,
      autoPlay: true,
    );
  } else if (source is PluginSource) {
    page = PluginDetailPage(
      source: source,
      card: VideoCard(
        sourceKey: source.sourceKey,
        videoId: videoKey,
        title: record.title,
        coverUrl: record.coverPath ?? '',
        payload: {'videoId': videoKey},
      ),
      proxy: proxy,
      controller: controller,
      downloads: downloads,
      resumeLineName: record.lastLineName,
      resumeEpisodeTitle: record.episodeTitle,
      resumeEpisodeId: resumeEpisodeId,
      autoPlay: true,
    );
  } else if (source is RemoteFileSource) {
    final entry = RemoteFileEntry(
      name: record.title,
      path: videoKey,
      isDirectory: false,
    );
    final card = remoteEntryToCard(
      sourceKey: source.sourceKey,
      kind: source.config.kind,
      entry: entry,
    );
    page = RemoteFileDetailPage(
      source: source,
      card: card,
      proxy: proxy,
      controller: controller,
      downloads: downloads,
      autoPlay: true,
    );
  } else if (source is BilibiliSource) {
    page = BilibiliDetailPage(
      source: source,
      card: VideoCard(
        sourceKey: source.sourceKey,
        videoId: videoKey,
        title: record.title,
        coverUrl: record.coverPath ?? '',
        payload: {'bvid': videoKey},
      ),
      proxy: proxy,
      controller: controller,
      downloads: downloads,
      resumeEpisodeId: resumeEpisodeId,
      resumeLineName: record.lastLineName,
      autoPlay: true,
    );
  } else if (source is YtDlpSource) {
    page = YtDlpDetailPage(
      source: source,
      card: VideoCard(
        sourceKey: source.sourceKey,
        videoId: videoKey,
        title: record.title,
        coverUrl: record.coverPath ?? '',
        payload: {'url': videoKey, 'ytdlp': true},
      ),
      proxy: proxy,
      controller: controller,
      downloads: downloads,
      autoPlay: true,
    );
  } else {
    showMessage('这个视频源暂不支持从历史记录恢复');
    return;
  }

  await Navigator.of(context)
      .push<void>(MaterialPageRoute(builder: (_) => page));
  await controller.refresh();
}
