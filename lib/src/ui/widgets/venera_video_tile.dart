import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'media_thumbnail.dart';
import 'venera_widgets.dart';

class VeneraTileMenuEntry {
  const VeneraTileMenuEntry({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

class VeneraVideoTile extends StatelessWidget {
  const VeneraVideoTile({
    super.key,
    required this.title,
    required this.coverPath,
    required this.onTap,
    this.subtitle,
    this.description,
    this.tags = const [],
    this.badge,
    this.overlayBadges = const [],
    this.topLeftOverlay,
    this.isFavorite = false,
    this.progress,
    this.detailed = false,
    this.poster = false,
    this.coverAspectRatio,
    this.isDirectory = false,
    this.onToggleFavorite,
    this.extraMenuEntries = const [],
  });

  final String title;
  final String? coverPath;
  final VoidCallback onTap;
  final String? subtitle;
  final String? description;
  final List<String> tags;
  final String? badge;
  final List<String> overlayBadges;
  final Widget? topLeftOverlay;
  final bool isFavorite;
  final double? progress;
  final bool detailed;
  final bool poster;
  final double? coverAspectRatio;
  final bool isDirectory;
  final VoidCallback? onToggleFavorite;
  final List<VeneraTileMenuEntry> extraMenuEntries;

  Future<void> _showContextMenu(BuildContext context, Offset globalPos) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final entries = <VeneraTileMenuEntry>[
      VeneraTileMenuEntry(
        icon: Icons.open_in_new,
        label: isDirectory ? '打开目录' : '查看详情',
        onTap: onTap,
      ),
      VeneraTileMenuEntry(
        icon: Icons.copy,
        label: '复制标题',
        onTap: () {
          Clipboard.setData(ClipboardData(text: title));
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(const SnackBar(content: Text('已复制标题')));
        },
      ),
      if (onToggleFavorite != null)
        VeneraTileMenuEntry(
          icon: isFavorite ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined,
          label: isFavorite ? '取消收藏' : '加入收藏',
          onTap: onToggleFavorite!,
        ),
      ...extraMenuEntries,
    ];
    final position = RelativeRect.fromRect(
      Rect.fromLTWH(globalPos.dx, globalPos.dy, 1, 1),
      Offset.zero & (overlay?.size ?? MediaQuery.sizeOf(context)),
    );
    final selected = await showMenu<int>(
      context: context,
      position: position,
      items: [
        for (var i = 0; i < entries.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(entries[i].icon, size: 18),
                const SizedBox(width: 10),
                Text(entries[i].label),
              ],
            ),
          ),
      ],
    );
    if (selected != null && selected >= 0 && selected < entries.length) {
      entries[selected].onTap();
    }
  }

  void _onLongPress(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final pos = box.localToGlobal(Offset(box.size.width / 2, box.size.height / 2));
    _showContextMenu(context, pos);
  }

  @override
  Widget build(BuildContext context) {
    final content = detailed
        ? _buildDetailed(context)
        : _buildBrief(context);
    return content;
  }

  Widget _buildDetailed(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = poster ? 94.0 : 164.0;
    final height = poster ? 132.0 : 96.0;
    final visibleTags = [
      for (final tag in tags)
        if (tag.trim().isNotEmpty) tag.trim(),
    ];
    final status = VeneraTileStatusOverlay(
      isFavorite: isFavorite,
      progress: progress,
    );

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      onLongPress: () => _onLongPress(context),
      onSecondaryTapDown: (details) =>
          _showContextMenu(context, details.globalPosition),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 20, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: width,
              height: height,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: VeneraCoverFrame(
                      subtleShadow: true,
                      child: MediaThumbnail(
                        imagePath: coverPath,
                        borderRadius: BorderRadius.zero,
                        fallbackIcon: isDirectory
                            ? Icons.folder_outlined
                            : Icons.movie_outlined,
                        semanticLabel: title,
                      ),
                    ),
                  ),
                  if (topLeftOverlay != null || isFavorite || (progress ?? 0) > 0)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: topLeftOverlay ?? status,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: height),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title.replaceAll('\n', ' ').trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 15,
                            height: 1.25,
                          ),
                        ),
                        if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle!.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: scheme.onSurface.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                        if (visibleTags.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final tag in visibleTags.take(5))
                                Container(
                                  height: 21,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        tag,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: scheme.onSecondaryContainer,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Text(
                            description?.trim() ?? '',
                            maxLines: visibleTags.isEmpty ? 3 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (badge != null && badge!.trim().isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.tertiaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              badge!.trim(),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: scheme.onTertiaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBrief(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ratio = coverAspectRatio ?? (poster ? 0.72 : 16 / 9);
    final pills = [
      for (final p in overlayBadges)
        if (p.trim().isNotEmpty) p.trim(),
    ].take(3).toList();
    final status = VeneraTileStatusOverlay(
      isFavorite: isFavorite,
      progress: progress,
    );

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      onLongPress: () => _onLongPress(context),
      onSecondaryTapDown: (details) =>
          _showContextMenu(context, details.globalPosition),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: ratio,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: VeneraCoverFrame(
                      child: MediaThumbnail(
                        imagePath: coverPath,
                        borderRadius: BorderRadius.zero,
                        fallbackIcon: isDirectory
                            ? Icons.folder_outlined
                            : Icons.movie_outlined,
                        semanticLabel: title,
                      ),
                    ),
                  ),
                  if (topLeftOverlay != null || isFavorite || (progress ?? 0) > 0)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: topLeftOverlay ?? status,
                    ),
                  if (pills.isNotEmpty)
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final pill in pills) ...[
                            const SizedBox(height: 2),
                            VeneraPillBadge(text: pill),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                title.replaceAll('\n', ' ').trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
              const SizedBox(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  subtitle!.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class VeneraSimpleTile extends StatelessWidget {
  const VeneraSimpleTile({
    super.key,
    required this.coverPath,
    required this.onTap,
    this.title,
    this.progress,
    this.width = 172,
    this.height = 98,
    this.fallbackIcon = Icons.movie_outlined,
  });

  final String? coverPath;
  final VoidCallback onTap;
  final String? title;
  final double? progress;
  final double width;
  final double height;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final cover = VeneraCoverFrame(
      subtleShadow: true,
      child: SizedBox(
        width: width,
        height: height,
        child: MediaThumbnail(
          imagePath: coverPath,
          borderRadius: BorderRadius.zero,
          fallbackIcon: fallbackIcon,
          semanticLabel: title,
          overlay: progress == null || progress! <= 0
              ? null
              : Align(
                  alignment: Alignment.bottomCenter,
                  child: LinearProgressIndicator(
                    value: progress!.clamp(0.0, 1.0),
                    minHeight: 3,
                  ),
                ),
        ),
      ),
    );

    final widget = InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: title == null
          ? cover
          : SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  cover,
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Text(
                      title!.replaceAll('\n', ' ').trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
    return widget;
  }
}

class VeneraAnimatedDownloadingIcon extends StatefulWidget {
  const VeneraAnimatedDownloadingIcon({super.key, this.size = 18});

  final double size;

  @override
  State<VeneraAnimatedDownloadingIcon> createState() =>
      _VeneraAnimatedDownloadingIconState();
}

class _VeneraAnimatedDownloadingIconState
    extends State<VeneraAnimatedDownloadingIcon>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      lowerBound: -1,
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: color, width: 2)),
          ),
          clipBehavior: Clip.hardEdge,
          child: Transform.translate(
            offset: Offset(0, widget.size * _controller.value),
            child: Icon(
              Icons.arrow_downward,
              size: widget.size - 2,
              color: color,
            ),
          ),
        );
      },
    );
  }
}
