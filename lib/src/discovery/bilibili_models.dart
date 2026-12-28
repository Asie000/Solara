import 'discovery_models.dart';

class BilibiliVideo {
  const BilibiliVideo({
    required this.bvid,
    required this.title,
    required this.coverUrl,
    required this.author,
    required this.durationSeconds,
    required this.playCount,
    required this.typename,
    required this.pubdate,
  });

  final String bvid;
  final String title;
  final String coverUrl;
  final String author;
  final int durationSeconds;
  final int playCount;
  final String typename;
  final DateTime? pubdate;

  VideoCard toCard(String sourceKey) {
    final minutes = durationSeconds ~/ 60;
    final seconds = durationSeconds % 60;
    return VideoCard(
      sourceKey: sourceKey,
      videoId: bvid,
      title: title,
      coverUrl: coverUrl,
      aspectRatio: CardAspectRatio.wide,
      author: author,
      durationText:
          '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}',
      statusBadge: typename.isEmpty ? null : typename,
      statText: playCount > 0 ? '${_compactCount(playCount)} 播放' : null,
      updatedAtText: pubdate == null ? null : _relativeDate(pubdate!),
      payload: {'bvid': bvid},
    );
  }

  static String _compactCount(int value) {
    if (value >= 100000000) {
      return '${(value / 100000000).toStringAsFixed(1)} 亿';
    }
    if (value >= 10000) {
      return '${(value / 10000).toStringAsFixed(1)} 万';
    }
    return '$value';
  }

  static String _relativeDate(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inDays > 365) return '${diff.inDays ~/ 365} 年前';
    if (diff.inDays > 30) return '${diff.inDays ~/ 30} 个月前';
    if (diff.inDays > 0) return '${diff.inDays} 天前';
    if (diff.inHours > 0) return '${diff.inHours} 小时前';
    if (diff.inMinutes > 0) return '${diff.inMinutes} 分钟前';
    return '刚刚';
  }
}

class BilibiliPage {
  const BilibiliPage({
    required this.cid,
    required this.page,
    required this.part,
    required this.durationSeconds,
  });

  final int cid;
  final int page;
  final String part;
  final int durationSeconds;
}

class BilibiliVideoDetail {
  const BilibiliVideoDetail({
    required this.bvid,
    required this.title,
    required this.coverUrl,
    required this.description,
    required this.author,
    required this.typename,
    required this.pages,
  });

  final String bvid;
  final String title;
  final String coverUrl;
  final String description;
  final String author;
  final String typename;
  final List<BilibiliPage> pages;
}

class BilibiliMediaStream {
  const BilibiliMediaStream({
    required this.url,
    required this.bandwidth,
    required this.codecs,
    this.width = 0,
    this.height = 0,
  });

  final Uri url;
  final int bandwidth;
  final String codecs;
  final int width;
  final int height;
}

class BilibiliPlayback {
  const BilibiliPlayback({
    required this.durationSeconds,
    this.quality = 0,
    this.videoStreams = const [],
    this.audioStreams = const [],
    this.progressiveUrls = const [],
  });

  final int durationSeconds;
  final int quality;
  final List<BilibiliMediaStream> videoStreams;
  final List<BilibiliMediaStream> audioStreams;
  final List<Uri> progressiveUrls;
}
