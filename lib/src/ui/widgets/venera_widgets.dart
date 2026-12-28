import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

class VeneraAppBar extends StatefulWidget implements PreferredSizeWidget {
  const VeneraAppBar({
    super.key,
    required this.title,
    this.actions,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.enableBlur = true,
  });

  final Widget title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;
  final bool enableBlur;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  State<VeneraAppBar> createState() => _VeneraAppBarState();
}

class _VeneraAppBarState extends State<VeneraAppBar> {
  ScrollNotificationObserverState? _scrollObserver;
  bool _scrolledUnder = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollObserver?.removeListener(_handleScrollNotification);
    _scrollObserver = ScrollNotificationObserver.maybeOf(context);
    _scrollObserver?.addListener(_handleScrollNotification);
  }

  @override
  void dispose() {
    _scrollObserver?.removeListener(_handleScrollNotification);
    _scrollObserver = null;
    super.dispose();
  }

  void _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification &&
        defaultScrollNotificationPredicate(notification)) {
      final metrics = notification.metrics;
      final next = switch (metrics.axisDirection) {
        AxisDirection.up => metrics.extentAfter > 0,
        AxisDirection.down => metrics.extentBefore > 0,
        AxisDirection.left || AxisDirection.right => _scrolledUnder,
      };
      if (next != _scrolledUnder && mounted) {
        setState(() => _scrolledUnder = next);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget leadingWidget;
    if (widget.leading != null) {
      leadingWidget = widget.leading!;
    } else if (widget.automaticallyImplyLeading &&
        Navigator.of(context).canPop()) {
      leadingWidget = IconButton(
        tooltip: '返回',
        icon: const Icon(Icons.arrow_back),
        onPressed: () => Navigator.of(context).maybePop(),
      );
    } else {
      leadingWidget = const SizedBox(width: 8);
    }

    final content = Container(
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: _scrolledUnder ? 0.86 : 1.0),
        border: _scrolledUnder
            ? Border(
                bottom: BorderSide(color: scheme.outlineVariant, width: 0.6),
              )
            : null,
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              const SizedBox(width: 8),
              leadingWidget,
              const SizedBox(width: 16),
              Expanded(
                child: DefaultTextStyle(
                  style: DefaultTextStyle.of(context).style
                      .copyWith(fontSize: 20, color: scheme.onSurface),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: widget.title,
                ),
              ),
              ...?widget.actions,
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );

    if (!widget.enableBlur || !_scrolledUnder) {
      return Material(color: Colors.transparent, child: content);
    }
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
        child: Material(color: Colors.transparent, child: content),
      ),
    );
  }
}

class VeneraTabBar extends StatelessWidget {
  const VeneraTabBar({
    super.key,
    required this.tabs,
    this.controller,
    this.action,
  });

  final List<Widget> tabs;
  final TabController? controller;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant, width: 0.6),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TabBar(
              controller: controller,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              labelPadding: const EdgeInsets.symmetric(horizontal: 16),
              indicatorSize: TabBarIndicatorSize.label,
              indicator: _RoundedTopTabIndicator(
                color: scheme.primary,
                thickness: 3,
                radius: 4,
              ),
              dividerHeight: 0,
              labelColor: scheme.primary,
              unselectedLabelColor: scheme.onSurface,
              labelStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
              unselectedLabelStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
              splashBorderRadius: BorderRadius.circular(8),
              tabs: tabs,
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class _RoundedTopTabIndicator extends Decoration {
  const _RoundedTopTabIndicator({
    required this.color,
    this.thickness = 3,
    this.radius = 4,
  });

  final Color color;
  final double thickness;
  final double radius;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _RoundedTopTabIndicatorPainter(this, onChanged);
}

class _RoundedTopTabIndicatorPainter extends BoxPainter {
  _RoundedTopTabIndicatorPainter(this.decoration, super.onChanged);

  final _RoundedTopTabIndicator decoration;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null) return;
    final rect = Rect.fromLTWH(
      offset.dx + 4,
      offset.dy + size.height - decoration.thickness - 0.6,
      (size.width - 8).clamp(0.0, double.infinity),
      decoration.thickness,
    );
    final rrect = RRect.fromRectAndCorners(
      rect,
      topLeft: Radius.circular(decoration.radius),
      topRight: Radius.circular(decoration.radius),
    );
    canvas.drawRRect(rrect, Paint()..color = decoration.color);
  }
}

class VeneraSectionBox extends StatelessWidget {
  const VeneraSectionBox({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inner = onTap == null
        ? child
        : InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: child,
          );
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant, width: 0.6),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(color: Colors.transparent, child: inner),
    );
  }
}

class VeneraSectionHeader extends StatelessWidget {
  const VeneraSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.onTap,
    this.trailing,
  });

  final String title;
  final int? count;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(title, style: const TextStyle(fontSize: 18)),
            if (count != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
            const Spacer(),
            ?trailing,
            if (onTap != null) const Icon(Icons.arrow_right),
          ],
        ),
      ),
    );
    if (onTap == null) {
      return row;
    }
    return InkWell(onTap: onTap, child: row);
  }
}

class VeneraOptionChip extends StatelessWidget {
  const VeneraOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.9)
          : scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              color: selected
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class VeneraPillBadge extends StatelessWidget {
  const VeneraPillBadge({
    super.key,
    required this.text,
    this.fontSize = 10,
    this.backgroundColor,
    this.foregroundColor = Colors.white,
  });

  final String text;
  final double fontSize;
  final Color? backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor ?? Colors.black.withValues(alpha: 0.56),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: foregroundColor,
          fontSize: fontSize,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class VeneraTileStatusOverlay extends StatelessWidget {
  const VeneraTileStatusOverlay({
    super.key,
    this.isFavorite = false,
    this.progress,
  });

  final bool isFavorite;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final showProgress = progress != null && progress! > 0;
    if (!isFavorite && !showProgress) {
      return const SizedBox.shrink();
    }
    return Container(
      height: 22,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(4)),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isFavorite)
            Container(
              height: 22,
              width: 22,
              color: Colors.green,
              child: const Icon(
                Icons.bookmark_rounded,
                size: 14,
                color: Colors.white,
              ),
            ),
          if (showProgress)
            Container(
              height: 22,
              color: Colors.blue.withValues(alpha: 0.9),
              padding: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              child: Text(
                '${(progress!.clamp(0.0, 1.0) * 100).round()}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class VeneraCoverFrame extends StatelessWidget {
  const VeneraCoverFrame({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.subtleShadow = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool subtleShadow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: subtleShadow
                ? scheme.outlineVariant
                : Colors.black.withValues(alpha: 0.18),
            blurRadius: subtleShadow ? 1.2 : 2.5,
            offset: Offset(0, subtleShadow ? 1 : 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class VeneraMessage extends StatelessWidget {
  const VeneraMessage({
    super.key,
    required this.message,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  final String message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16),
            ),
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

class VeneraLoadingIndicator extends StatelessWidget {
  const VeneraLoadingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: CircularProgressIndicator(),
      ),
    );
  }
}
