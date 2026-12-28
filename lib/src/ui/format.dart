String formatDuration(int milliseconds, {bool compact = false}) {
  final totalSeconds = (milliseconds / 1000).round().clamp(0, 1 << 31);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  if (compact && minutes == 0) {
    return '${seconds}s';
  }
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
}

String formatClock(Duration duration) =>
    formatDuration(duration.inMilliseconds.clamp(0, 1 << 40));

String formatFileSize(int bytes) {
  if (bytes < 1024) {
    return '$bytes B';
  }
  final kb = bytes / 1024;
  if (kb < 1024) {
    return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  }
  final mb = kb / 1024;
  if (mb < 1024) {
    return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  }
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(gb < 10 ? 1 : 0)} GB';
}

String formatRelativeTime(DateTime dateTime, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final difference = current.difference(dateTime);
  if (difference.inSeconds < 60) {
    return '刚刚';
  }
  if (difference.inMinutes < 60) {
    return '${difference.inMinutes} 分钟前';
  }
  if (difference.inHours < 24) {
    return '${difference.inHours} 小时前';
  }
  if (difference.inDays == 1) {
    return '昨天';
  }
  if (difference.inDays < 7) {
    return '${difference.inDays} 天前';
  }
  return '${dateTime.month} 月 ${dateTime.day} 日';
}

String resolutionLabel(int width, int height) {
  if (width <= 0 || height <= 0) {
    return '本地视频';
  }
  final shortEdge = width < height ? width : height;
  if (shortEdge >= 2000) {
    return '4K';
  }
  if (shortEdge >= 1000) {
    return '1080p';
  }
  if (shortEdge >= 650) {
    return '720p';
  }
  if (shortEdge >= 450) {
    return '480p';
  }
  return '$width×$height';
}
