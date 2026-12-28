import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'media_inspector.dart';

class MediaKitInspector implements MediaInspector {
  const MediaKitInspector();

  @override
  Future<MediaInspection> inspect(String filePath) async {
    final player = Player(
      configuration: const PlayerConfiguration(
        vo: 'null',
        muted: true,
        title: 'Solara Media Probe',
        logLevel: MPVLogLevel.error,
      ),
    );
    VideoController? controller;
    try {
      controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          enableHardwareAcceleration: false,
          width: 640,
          height: 360,
        ),
      );
      await controller.platform.future.timeout(const Duration(seconds: 8));

      final durationFuture = player.stream.duration
          .firstWhere((duration) => duration > Duration.zero)
          .timeout(const Duration(seconds: 8));
      final videoParamsFuture = player.stream.videoParams
          .firstWhere((params) => (params.w ?? 0) > 0 && (params.h ?? 0) > 0)
          .timeout(const Duration(seconds: 8));

      await player.open(Media(Uri.file(filePath).toString()), play: false);
      final duration = await durationFuture;
      final videoParams = await videoParamsFuture;

      final durationMs = duration.inMilliseconds;
      final safeMax = math.max(0, durationMs - 250);
      final targetMs = math
          .min(safeMax, math.max(150, (durationMs * 0.18).round()))
          .toInt();
      if (targetMs > 0) {
        await player.seek(Duration(milliseconds: targetMs));
      }

      try {
        await controller.waitUntilFirstFrameRendered.timeout(
          const Duration(seconds: 4),
        );
      } on TimeoutException {
        // A paused seek can expose a frame without emitting the render signal.
      }
      await Future<void>.delayed(const Duration(milliseconds: 180));

      Uint8List? thumbnailWebp;
      try {
        final jpeg = await player
            .screenshot(format: 'image/jpeg')
            .timeout(const Duration(seconds: 5));
        if (jpeg != null && jpeg.isNotEmpty) {
          thumbnailWebp = _compressThumbnail(jpeg);
        }
      } catch (_) {
        // Metadata is still useful when a codec cannot be snapshotted.
      }

      final extension = filePath.contains('.')
          ? filePath.split('.').last.toUpperCase()
          : '';
      return MediaInspection(
        durationMs: durationMs,
        width: videoParams.w ?? player.state.width ?? 0,
        height: videoParams.h ?? player.state.height ?? 0,
        videoCodec: player.state.videoParams.pixelformat ?? '',
        audioCodec: '',
        container: extension,
        thumbnailWebp: thumbnailWebp,
      );
    } finally {
      await player.dispose();
    }
  }

  Uint8List? _compressThumbnail(Uint8List jpeg) {
    final decoded = img.decodeImage(jpeg);
    if (decoded == null) {
      return null;
    }
    final cropped = _cropToWide(decoded);
    for (final width in const [640, 480, 360]) {
      final resized = img.copyResize(
        cropped,
        width: width,
        interpolation: img.Interpolation.average,
      );
      for (final quality in const [72, 58, 44, 32]) {
        final bytes = img.encodeWebP(
          resized,
          singleFrame: true,
          exact: false,
          lossless: false,
          quality: quality,
          method: 4,
        );
        if (bytes.length <= 30 * 1024) {
          return bytes;
        }
      }
    }
    final tiny = img.copyResize(
      cropped,
      width: 320,
      interpolation: img.Interpolation.average,
    );
    return img.encodeWebP(
      tiny,
      singleFrame: true,
      exact: false,
      lossless: false,
      quality: 28,
      method: 4,
    );
  }

  img.Image _cropToWide(img.Image source) {
    const targetRatio = 16 / 9;
    final ratio = source.width / source.height;
    if ((ratio - targetRatio).abs() < 0.01) {
      return source;
    }
    if (ratio > targetRatio) {
      final width = (source.height * targetRatio).round();
      return img.copyCrop(
        source,
        x: (source.width - width) ~/ 2,
        y: 0,
        width: width,
        height: source.height,
      );
    }
    final height = (source.width / targetRatio).round();
    return img.copyCrop(
      source,
      x: 0,
      y: (source.height - height) ~/ 2,
      width: source.width,
      height: height,
    );
  }
}
