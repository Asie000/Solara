import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../discovery/discovery_controller.dart';
import '../downloads/download_manager.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/ytdlp_bridge.dart';
import '../proxy/stream_proxy.dart';
import '../services/library_controller.dart';
import '../sync/webdav_sync.dart';
import 'categories_page.dart';
import 'explore_page.dart';
import 'favorites_page.dart';
import 'home_page.dart';
import 'library_page.dart';
import 'search_page.dart';
import 'settings_page.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.controller,
    required this.discoveryController,
    required this.proxy,
    this.plugins,
    this.downloads,
    this.sync,
    this.ytDlp,
  });

  final LibraryController controller;
  final DiscoveryController discoveryController;
  final StreamProxyService proxy;
  final PluginManager? plugins;
  final DownloadManager? downloads;
  final WebDavSyncService? sync;
  final YtDlpBridge? ytDlp;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;
  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    _pages = [
      HomePage(
        controller: widget.controller,
        discovery: widget.discoveryController,
        onOpenLibrary: () => _select(1),
        onOpenExplore: (sourceKey) {
          if (sourceKey != null) {
            unawaited(
              widget.discoveryController.selectExploreProvider(sourceKey),
            );
          }
          _select(2);
        },
        onOpenSearch: _openSearch,
        onOpenFavorites: _openFavorites,
        onOpenSettings: _openSettings,
        proxy: widget.proxy,
        downloads: widget.downloads,
      ),
      LibraryPage(controller: widget.controller),
      ExplorePage(
        controller: widget.controller,
        discovery: widget.discoveryController,
        proxy: widget.proxy,
        downloads: widget.downloads,
      ),
      CategoriesPage(
        controller: widget.controller,
        discovery: widget.discoveryController,
        proxy: widget.proxy,
        downloads: widget.downloads,
      ),
    ];
  }

  void _select(int index) {
    if (_selectedIndex != index) {
      setState(() => _selectedIndex = index);
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => SettingsPage(
          controller: widget.controller,
          discovery: widget.discoveryController,
          proxy: widget.proxy,
          plugins: widget.plugins,
          downloads: widget.downloads,
          sync: widget.sync,
          ytDlp: widget.ytDlp,
        ),
      ),
    );
  }

  Future<void> _openSearch() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => SearchPage(
          controller: widget.controller,
          discovery: widget.discoveryController,
          proxy: widget.proxy,
          downloads: widget.downloads,
        ),
      ),
    );
  }

  Future<void> _openFavorites() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => FavoritesPage(
          controller: widget.controller,
          discovery: widget.discoveryController,
          proxy: widget.proxy,
          downloads: widget.downloads,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = const [
      _PaneItem(label: '首页', icon: Icons.home_outlined, activeIcon: Icons.home),
      _PaneItem(
        label: '片库',
        icon: Icons.collections_bookmark_outlined,
        activeIcon: Icons.collections_bookmark_rounded,
      ),
      _PaneItem(
        label: '探索',
        icon: Icons.explore_outlined,
        activeIcon: Icons.explore,
      ),
      _PaneItem(
        label: '分类',
        icon: Icons.category_outlined,
        activeIcon: Icons.category,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width <= 600) {
          return Material(
            color: Theme.of(context).colorScheme.surface,
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  _MobileTopBar(
                    title: items[_selectedIndex].label,
                    showSearch: _selectedIndex != 0,
                    onSearch: _openSearch,
                    onSettings: _openSettings,
                  ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      child: IndexedStack(
                        index: _selectedIndex,
                        children: _pages,
                      ),
                    ),
                  ),
                  _BottomNavigationBar(
                    items: items,
                    selectedIndex: _selectedIndex,
                    onSelected: _select,
                  ),
                ],
              ),
            ),
          );
        }

        final expanded = width > 1300;
        return Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SideNavigationBar(
                items: items,
                selectedIndex: _selectedIndex,
                expanded: expanded,
                showSearch: _selectedIndex != 0,
                onSelected: _select,
                onSearch: _openSearch,
                onSettings: _openSettings,
              ),
              Expanded(
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: IndexedStack(index: _selectedIndex, children: _pages),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PaneItem {
  const _PaneItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

class _MobileTopBar extends StatelessWidget {
  const _MobileTopBar({
    required this.title,
    required this.showSearch,
    required this.onSearch,
    required this.onSettings,
  });

  final String title;
  final bool showSearch;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            if (showSearch)
              Tooltip(
                message: '搜索',
                child: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: onSearch,
                ),
              ),
            Tooltip(
              message: '设置',
              child: IconButton(
                icon: const Icon(Icons.settings),
                onPressed: onSettings,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SideNavigationBar extends StatelessWidget {
  const _SideNavigationBar({
    required this.items,
    required this.selectedIndex,
    required this.expanded,
    required this.showSearch,
    required this.onSelected,
    required this.onSearch,
    required this.onSettings,
  });

  final List<_PaneItem> items;
  final int selectedIndex;
  final bool expanded;
  final bool showSearch;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: expanded ? 224 : 72,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          right: BorderSide(color: scheme.outlineVariant, width: 1),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 16),
            for (var index = 0; index < items.length; index++)
              _SideNavigationItem(
                item: items[index],
                selected: selectedIndex == index,
                expanded: expanded,
                onTap: () => onSelected(index),
              ),
            const Spacer(),
            if (showSearch)
              _SideNavigationItem(
                item: const _PaneItem(
                  label: '搜索',
                  icon: Icons.search,
                  activeIcon: Icons.search,
                ),
                selected: false,
                expanded: expanded,
                onTap: onSearch,
              ),
            _SideNavigationItem(
              item: const _PaneItem(
                label: '设置',
                icon: Icons.settings_outlined,
                activeIcon: Icons.settings,
              ),
              selected: false,
              expanded: expanded,
              onTap: onSettings,
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

class _SideNavigationItem extends StatelessWidget {
  const _SideNavigationItem({
    required this.item,
    required this.selected,
    required this.expanded,
    required this.onTap,
  });

  final _PaneItem item;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tile = InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? scheme.primaryContainer : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: expanded
            ? Row(
                children: [
                  Icon(
                    selected ? item.activeIcon : item.icon,
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface,
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface,
                        fontWeight: selected
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              )
            : Align(
                alignment: Alignment.centerLeft,
                child: Icon(
                  selected ? item.activeIcon : item.icon,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurface,
                ),
              ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: expanded ? tile : Tooltip(message: item.label, child: tile),
    );
  }
}

class _BottomNavigationBar extends StatelessWidget {
  const _BottomNavigationBar({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<_PaneItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Container(
          height: 58,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: scheme.outlineVariant, width: 1),
            ),
          ),
          child: Row(
            children: [
              for (var index = 0; index < items.length; index++)
                Expanded(
                  child: _BottomNavigationItem(
                    item: items[index],
                    selected: selectedIndex == index,
                    onTap: () => onSelected(index),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomNavigationItem extends StatefulWidget {
  const _BottomNavigationItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _PaneItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_BottomNavigationItem> createState() => _BottomNavigationItemState();
}

class _BottomNavigationItemState extends State<_BottomNavigationItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _hovering = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      value: widget.selected ? 1 : 0,
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
  }

  @override
  void didUpdateWidget(covariant _BottomNavigationItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      if (widget.selected) {
        _controller.forward(from: 0);
      } else {
        _controller.reverse(from: 1);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final curved = CurvedAnimation(parent: _controller, curve: Curves.ease);
    return AnimatedBuilder(
      animation: curved,
      builder: (context, _) {
        final value = curved.value;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onTap,
            child: Center(
              child: Container(
                width: 64,
                height: 28,
                decoration: BoxDecoration(
                  color: _hovering
                      ? scheme.surfaceContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(32),
                ),
                alignment: Alignment.center,
                child: Container(
                  width: 32 + value * 32,
                  height: 28,
                  decoration: BoxDecoration(
                    color: value > 0
                        ? scheme.secondaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(32),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    widget.selected
                        ? widget.item.activeIcon
                        : widget.item.icon,
                    color: widget.selected
                        ? scheme.onSecondaryContainer
                        : scheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
