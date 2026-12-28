import 'dart:typed_data';

import 'package:solara/src/media/media_inspector.dart';

class FakeMediaInspector implements MediaInspector {
  int calls = 0;

  @override
  Future<MediaInspection> inspect(String filePath) async {
    calls++;
    return MediaInspection(
      durationMs: 10000,
      width: 1280,
      height: 720,
      videoCodec: 'yuv420p',
      audioCodec: 'aac',
      container: filePath.endsWith('.mkv') ? 'MKV' : 'MP4',
      thumbnailWebp: Uint8List.fromList([82, 73, 70, 70, 1, 2, 3, 4]),
    );
  }
}
