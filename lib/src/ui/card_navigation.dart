import 'package:material_ui/material_ui.dart';

import '../discovery/discovery_models.dart';
import '../discovery/bilibili_source.dart';
import '../discovery/maccms_source.dart';
import '../discovery/remote_file_models.dart';
import '../discovery/ytdlp_source.dart';
import '../downloads/download_manager.dart';
import '../plugins/plugin_source.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import 'maccms_detail_page.dart';
import 'bilibili_detail_page.dart';
import 'plugin_detail_page.dart';
import 'remote_file_detail_page.dart';
import 'ytdlp_detail_page.dart';

Future<void> openDiscoveryCard({
  required BuildContext context,
  required VideoCard card,
  required VideoDiscoverySource source,
  required StreamProxyService proxy,
  required LibraryController controller,
  DownloadManager? downloads,
}) async {
  if (card.isDirectory) {
    return;
  }
  if (source is PluginSource) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => PluginDetailPage(
          source: source,
          card: card,
          proxy: proxy,
          controller: controller,
          downloads: downloads,
        ),
      ),
    );
    return;
  }
  if (source is BilibiliSource) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => BilibiliDetailPage(
          source: source,
          card: card,
          proxy: proxy,
          controller: controller,
          downloads: downloads,
        ),
      ),
    );
    return;
  }
  if (source is YtDlpSource) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => YtDlpDetailPage(
          source: source,
          card: card,
          proxy: proxy,
          controller: controller,
          downloads: downloads,
        ),
      ),
    );
    return;
  }
  if (source is RemoteFileSource) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => RemoteFileDetailPage(
          source: source,
          card: card,
          proxy: proxy,
          controller: controller,
          downloads: downloads,
        ),
      ),
    );
    return;
  }
  if (source is MacCmsSource && card.payload['macCmsId'] is int) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => MacCmsDetailPage(
          source: source,
          card: card,
          proxy: proxy,
          controller: controller,
          downloads: downloads,
        ),
      ),
    );
  }
}
