import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../proxy/stream_proxy.dart';

class MediaThumbnail extends StatelessWidget {
  const MediaThumbnail({
    super.key,
    this.imagePath,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.overlay,
    this.fit = BoxFit.cover,
    this.fallbackIcon = Icons.movie_outlined,
    this.semanticLabel,
    this.headers,
  });

  final String? imagePath;
  final BorderRadius borderRadius;
  final Widget? overlay;
  final BoxFit fit;
  final IconData fallbackIcon;
  final String? semanticLabel;
  final Map<String, String>? headers;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final path = imagePath?.trim() ?? '';
    final image = _buildImage(path, scheme);
    return ClipRRect(
      borderRadius: borderRadius,
      child: Stack(fit: StackFit.expand, children: [image, ?overlay]),
    );
  }

  Widget _buildImage(String rawPath, ColorScheme scheme) {
    if (rawPath.isEmpty) {
      return _Fallback(scheme: scheme, icon: fallbackIcon);
    }
    if (rawPath.startsWith('http://') || rawPath.startsWith('https://')) {
      final resolvedUrl =
          rawPath.startsWith('http://') && rawPath.contains('hdslb.com')
          ? rawPath.replaceFirst('http://', 'https://')
          : rawPath;
      final requestHeaders = <String, String>{
        'User-Agent': defaultProxyUserAgent,
        if (resolvedUrl.contains('hdslb.com') ||
            resolvedUrl.contains('bilivideo.com'))
          'Referer': 'https://www.bilibili.com/',
        ...?headers,
      };
      return Image.network(
        resolvedUrl,
        key: ValueKey(resolvedUrl),
        fit: fit,
        gaplessPlayback: false,
        headers: requestHeaders,
        semanticLabel: semanticLabel,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return ColoredBox(color: scheme.surfaceContainerHigh);
        },
        errorBuilder: (_, _, _) =>
            _Fallback(scheme: scheme, icon: fallbackIcon),
      );
    }
    final file = rawPath.startsWith('file:')
        ? File.fromUri(Uri.parse(rawPath))
        : File(rawPath);
    if (!file.existsSync()) {
      return _Fallback(scheme: scheme, icon: fallbackIcon);
    }
    return Image.file(
      file,
      key: ValueKey(file.path),
      fit: fit,
      gaplessPlayback: false,
      semanticLabel: semanticLabel,
      errorBuilder: (_, _, _) => _Fallback(scheme: scheme, icon: fallbackIcon),
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback({required this.scheme, required this.icon});

  final ColorScheme scheme;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: scheme.secondaryContainer,
      child: Center(
        child: Icon(
          icon,
          color: scheme.onSecondaryContainer.withValues(alpha: 0.7),
          size: 30,
        ),
      ),
    );
  }
}
