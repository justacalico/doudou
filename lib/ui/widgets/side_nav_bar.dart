import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '/utils/app_l10n.dart';
import 'package:doudou/ui/design/doudou_colors.dart';
import 'package:doudou/ui/player/player_controller.dart';
import 'package:doudou/ui/screens/Home/home_screen_controller.dart';
import 'package:doudou/ui/screens/tv_now_playing_screen.dart';
import 'package:doudou/ui/widgets/tv_focus_highlight.dart';
import 'package:doudou/ui/widgets/window_controls.dart';
import '/services/server_connectivity_service.dart';
import '/services/tv_service.dart';
import 'package:doudou/ui/shell_controller.dart';

class SideNavBar extends StatelessWidget {
  const SideNavBar({
    super.key,
    required this.minimized,
    required this.onMinimizeChanged,
  });

  final bool minimized;
  final ValueChanged<bool> onMinimizeChanged;

  @override
  Widget build(BuildContext context) {
    final homeController = Get.find<HomeScreenController>();
    final playerController = Get.find<PlayerController>();

    return Container(
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(color: context.doudouColors.borderSubtle),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Obx(
              () {
                final connectivity =
                    Get.isRegistered<ServerConnectivityService>()
                        ? Get.find<ServerConnectivityService>()
                        : null;
                final reachable =
                    connectivity?.serverReachable.value ?? true;
                return _SidebarContent(
                  currentIndex: homeController.tabIndex.value,
                  minimized: minimized,
                  onMinimizeChanged: onMinimizeChanged,
                  serverReachable: reachable,
                );
              },
            ),
          ),
          if (GetPlatform.isDesktop && MediaQuery.of(context).size.width > 800)
            const SizedBox.shrink()
          else
            Obx(
              () => SizedBox(
                height: playerController.currentSong.value != null
                    ? playerController.playerPanelMinHeight.value
                    : 0.0,
              ),
            ),
        ],
      ),
    );
  }
}

class _SidebarContent extends StatelessWidget {
  const _SidebarContent({
    required this.currentIndex,
    required this.minimized,
    required this.onMinimizeChanged,
    this.serverReachable = true,
  });

  final int currentIndex;
  final bool minimized;
  final ValueChanged<bool> onMinimizeChanged;
  final bool serverReachable;

  bool _tabEnabled(int index) =>
      serverReachable ||
      !ServerConnectivityService.isGreyedTab(index, useBottomNav: false);

  @override
  Widget build(BuildContext context) {
    final home = Get.find<HomeScreenController>();
    final c = context.doudouColors;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surfaceBase,
      ),
      child: FocusTraversalGroup(
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (Platform.isMacOS || Platform.isLinux || Platform.isWindows)
            Padding(
              padding: EdgeInsets.only(
                left: minimized ? 0 : 12,
                top: 8,
                bottom: 4,
              ),
              child: minimized
                  ? const Center(child: WindowControls(vertical: true))
                  : const Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [WindowControls()],
                    ),
            ),
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SidebarBrand(minimized: minimized),
                    const SizedBox(height: 8),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: minimized ? 8 : 12),
                      child: Column(
                        children: [
                          _SidebarTile(
                            icon: Icons.home_outlined,
                            activeIcon: Icons.home_rounded,
                            label: context.l10n.home,
                            selected: currentIndex == 0,
                            enabled: _tabEnabled(0),
                            compact: minimized,
                            autofocus: Get.isRegistered<TvService>() &&
                                Get.find<TvService>().isTV.value,
                            onTap: () => home.onSideBarTabSelected(0),
                          ),
                          _SidebarTile(
                            icon: Icons.search_outlined,
                            activeIcon: Icons.search_rounded,
                            label: context.l10n.search,
                            selected: currentIndex == 1,
                            enabled: _tabEnabled(1),
                            compact: minimized,
                            onTap: () => home.onSideBarTabSelected(1),
                          ),
                          _SidebarTile(
                            icon: Icons.folder_outlined,
                            activeIcon: Icons.folder_rounded,
                            label: context.l10n.library,
                            selected: currentIndex == 2,
                            enabled: _tabEnabled(2),
                            compact: minimized,
                            onTap: () => home.onSideBarTabSelected(2),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: minimized ? 20 : 28),
                    if (!minimized) const SizedBox(height: 8),
                    SizedBox(height: minimized ? 8 : 12),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: minimized ? 8 : 12),
                      child: Column(
                        children: [
                          _SidebarTile(
                            icon: Icons.audiotrack,
                            activeIcon: Icons.audiotrack,
                            label: context.l10n.songs,
                            selected: currentIndex == 3,
                            enabled: _tabEnabled(3),
                            compact: minimized,
                            onTap: () => home.onSideBarTabSelected(3),
                          ),
                          _SidebarTile(
                            icon: Icons.library_music_outlined,
                            activeIcon: Icons.library_music,
                            label: context.l10n.playlists,
                            selected: currentIndex == 4,
                            enabled: _tabEnabled(4),
                            compact: minimized,
                            onTap: () => home.onSideBarTabSelected(4),
                          ),
                          _SidebarTile(
                            icon: Icons.album_outlined,
                            activeIcon: Icons.album,
                            label: context.l10n.albums,
                            selected: currentIndex == 5,
                            enabled: _tabEnabled(5),
                            compact: minimized,
                            onTap: () => home.onSideBarTabSelected(5),
                          ),
                          _SidebarTile(
                            icon: Icons.person_outline,
                            activeIcon: Icons.person,
                            label: context.l10n.artists,
                            selected: currentIndex == 6,
                            enabled: _tabEnabled(6),
                            compact: minimized,
                            onTap: () => home.onSideBarTabSelected(6),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(minimized ? 8 : 12),
            child: Column(
              children: [
                _SidebarTile(
                  icon: Icons.settings_outlined,
                  activeIcon: Icons.settings,
                  label: context.l10n.settings,
                  selected: currentIndex == 7,
                  compact: minimized,
                  onTap: () => home.onSideBarTabSelected(7),
                ),
                const SizedBox(height: 6),
                // TV-only Now Playing button
                if (Get.isRegistered<TvService>() &&
                    Get.find<TvService>().isTV.value)
                  _SidebarTile(
                    icon: Icons.music_note_outlined,
                    activeIcon: Icons.music_note,
                    label: context.l10n.nowPlaying,
                    selected: false,
                    compact: minimized,
                    onTap: () => Get.to(() => const TvNowPlayingScreen()),
                  ),
                if (!(Get.isRegistered<TvService>() && Get.find<TvService>().isTV.value))
                  _SidebarTile(
                    icon: minimized
                        ? Icons.keyboard_double_arrow_right_rounded
                        : Icons.keyboard_double_arrow_left_rounded,
                    activeIcon: minimized
                        ? Icons.keyboard_double_arrow_right_rounded
                        : Icons.keyboard_double_arrow_left_rounded,
                    label: minimized ? context.l10n.expandSidebar : context.l10n.shrinkSidebar,
                    selected: false,
                    compact: minimized,
                    onTap: () => onMinimizeChanged(!minimized),
                  ),
                // Desktop now playing panel toggle
                if (GetPlatform.isDesktop &&
                    MediaQuery.of(context).size.width > 800)
                  Obx(() {
                    final shell = Get.find<ShellController>();
                    final pc = Get.find<PlayerController>();
                    final hasSong = pc.currentSong.value != null;
                    if (!hasSong) return const SizedBox.shrink();
                    final visible = shell.isNowPlayingPanelVisible.value;
                    return _SidebarTile(
                      icon: visible
                          ? Icons.view_sidebar_outlined
                          : Icons.view_sidebar_rounded,
                      activeIcon: visible
                          ? Icons.view_sidebar_outlined
                          : Icons.view_sidebar_rounded,
                      label: visible ? context.l10n.hideNowPlaying : context.l10n.showNowPlaying,
                      selected: false,
                      compact: minimized,
                      onTap: shell.toggleNowPlayingPanel,
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _SidebarBrand extends StatelessWidget {
  const _SidebarBrand({required this.minimized});

  final bool minimized;

  @override
  Widget build(BuildContext context) {
    final c = context.doudouColors;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: minimized ? 12 : 16, vertical: 16),
      child: Row(
        mainAxisAlignment: minimized ? MainAxisAlignment.center : MainAxisAlignment.start,
        children: [
          Container(
            width: minimized ? 36 : 42,
            height: minimized ? 36 : 42,
            decoration: BoxDecoration(
              color: c.surfaceElevated,
              borderRadius: BorderRadius.circular(10),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset(
                'assets/icons/icon.png',
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => Icon(
                  Icons.music_note_rounded,
                  color: c.accentPrimary,
                  size: minimized ? 18 : 22,
                ),
              ),
            ),
          ),
          if (!minimized) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Doudou',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                      letterSpacing: -0.5,
                      height: 1.1,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SidebarTile extends StatefulWidget {
  const _SidebarTile({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.compact,
    required this.onTap,
    this.autofocus = false,
    this.enabled = true,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;
  final bool autofocus;
  final bool enabled;

  @override
  State<_SidebarTile> createState() => _SidebarTileState();
}

class _SidebarTileState extends State<_SidebarTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.doudouColors;
    final iconColor = !widget.enabled
        ? c.textSecondary.withValues(alpha: 0.35)
        : widget.selected
            ? c.textPrimary
            : (_hover ? c.textPrimary : c.textSecondary);
    final bgColor = widget.selected
        ? c.surfaceSelected
        : (_hover && widget.enabled ? c.stateHover : Colors.transparent);

    return TvFocusHighlight(
      borderRadius: 8,
      autofocus: widget.autofocus,
      onSelect: () {
        if (widget.enabled) widget.onTap();
      },
      debugLabel: widget.label,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        cursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.forbidden,
        child: GestureDetector(
          onTap: widget.enabled ? widget.onTap : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            margin: const EdgeInsets.only(bottom: 2),
            padding: widget.compact
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 10)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: bgColor,
            ),
            child: Row(
              mainAxisAlignment:
                  widget.compact ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                Icon(
                  widget.selected ? widget.activeIcon : widget.icon,
                  color: iconColor,
                  size: 20,
                ),
                if (!widget.compact) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            widget.selected ? FontWeight.w600 : FontWeight.w500,
                        color: iconColor,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
