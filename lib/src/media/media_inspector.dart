import 'dart:typed_data';

class MediaInspection {
  const MediaInspection({
    required this.durationMs,
    required this.width,
    required this.height,
    required this.videoCodec,
    required this.audioCodec,
    required this.container,
    this.thumbnailWebp,
  });

  final int durationMs;
  final int width;
  final int height;
  final String videoCodec;
  final String audioCodec;
  final String container;
  final Uint8List? thumbnailWebp;
}

abstract interface class MediaInspector {
  Future<MediaInspection> inspect(String filePath);
}
