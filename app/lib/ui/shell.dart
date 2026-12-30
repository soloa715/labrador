import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../l10n/app_localizations.dart';
import '../state/providers.dart';
import 'home.dart';
import 'media.dart';
import 'network.dart';
import 'palette.dart';
import 'service_tab.dart';
import 'settings.dart';

/// Index of the Network tab.
const networkTab = 4;

/// Index of the Settings tab (sidebar only).
const settingsTab = 5;

/// Width at which the phone tab bar becomes a sidebar.
const desktopBreakpoint = 840.0;

class _Dest {
  const _Dest(this.label, this.icon, this.selectedIcon, this.key);
  final String label;
  final IconData icon, selectedIcon;
  final String key;
}

/// The tab's name in the reader's language.
String destLabel(L l, String key) => switch (key) {
  'nav-home' => l.navHome,
  'nav-media' => l.navMedia,
  'nav-downloads' => l.navDownloads,
  'nav-servers' => l.navServers,
  'nav-network' => l.navNetwork,
  _ => l.navSettings,
};

const _dests = [
  _Dest(
    'Home',
    Icons.space_dashboard_outlined,
    Icons.space_dashboard,
    'nav-home',
  ),
  _Dest(
    'Media',
    Icons.video_library_outlined,
    Icons.video_library,
    'nav-media',
  ),
  _Dest('Downloads', Icons.download_outlined, Icons.download, 'nav-downloads'),
  _Dest('Servers', Icons.dns_outlined, Icons.dns, 'nav-servers'),
  _Dest('Network', Icons.hub_outlined, Icons.hub, 'nav-network'),
  _Dest('Settings', Icons.tune_outlined, Icons.tune, 'nav-settings'),
];

/// Adaptive app shell: bottom tab bar on phones, sidebar on tablets and
/// desktops. Phones have room for five tabs, so Settings opens from a
/// button on Home there.
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => ShellState();
}

class ShellState extends ConsumerState<Shell> {
  int index = 0;

  void go(int i) => setState(() => index = i);

  /// Ctrl/Cmd K, the sidebar's search and the search button on phones.
  void openPalette(BuildContext context, {bool wide = true}) =>
      showCommandPalette(
        context,
        paletteItems(
          ref,
          go: go,
          goToLabel: L.of(context).goTo,
          tabs: [
            for (final d in _dests.take(wide ? _dests.length : settingsTab))
              (destLabel(L.of(context), d.key), d.icon),
          ],
          extra: [
            if (!wide)
              PaletteItem('Settings', Icons.tune, _openSettings, detail: 'Tab'),
          ],
        ),
      );

  void _openSettings(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(appBar: AppBar(), body: const SettingsScreen()),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final pages = [
      HomeScreen(
        onOpenNetwork: () => go(networkTab),
        onOpenSettings: wide ? null : () => _openSettings(context),
        onSearch: wide ? null : () => openPalette(context, wide: false),
      ),
      const MediaScreen(),
      const ServiceTab(
        key: ValueKey('downloadsTab'),
        title: 'Downloads',
        integrationIds: {'qbittorrent', 'sabnzbd', 'transmission', 'nzbget'},
        emptyTitle: 'No download clients yet',
        emptyBody: 'Add qBittorrent, Transmission, SABnzbd or NZBGet to see speeds, pause, resume and remove downloads and set a speed limit here.',
      ),
      const ServiceTab(
        key: ValueKey('serversTab'),
        title: 'Servers',
        integrationIds: {
          'docker',
          'portainer',
          'proxmox',
          'komodo',
          'unraid',
          'pterodactyl',
        },
        emptyTitle: 'No servers yet',
        emptyBody: 'Add Docker, Portainer, Komodo, Proxmox, Unraid or Pterodactyl to start, stop and restart containers and VMs and read their logs here.',
      ),
      const NetworkScreen(),
      const SettingsScreen(),
    ];
    final shown = !wide && index == settingsTab ? 0 : index;
    final body = IndexedStack(index: shown, children: pages);
    final palette = {
      for (final k in paletteShortcuts)
        k: () => openPalette(context, wide: wide),
    };
    if (!wide) {
      return CallbackShortcuts(
        bindings: palette,
        // Holds focus when nothing else does, so the keys always work.
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: SafeArea(bottom: false, child: body),
            bottomNavigationBar: NavigationBar(
              selectedIndex: shown,
              onDestinationSelected: go,
              destinations: [
                for (final d in _dests.take(settingsTab))
                  NavigationDestination(
                    key: ValueKey(d.key),
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: destLabel(L.of(context), d.key),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    final c = context.lab;
    return CallbackShortcuts(
      bindings: palette,
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              Container(
                width: 220,
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border(right: BorderSide(color: c.line)),
                ),
                child: SafeArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                        child: Row(
                          children: [
                            const LabradorMark(),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                'Labrador',
                                style: context.labText.heading,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _SideItem(
                        key: const ValueKey('nav-search'),
                        label: L.of(context).navSearch,
                        shortcut:
                            Theme.of(context).platform == TargetPlatform.macOS
                            ? '⌘K'
                            : 'Ctrl K',
                        icon: Icons.search,
                        selected: false,
                        onTap: () => openPalette(context),
                      ),
                      const SizedBox(height: 8),
                      for (final (i, d) in _dests.indexed)
                        _SideItem(
                          key: ValueKey(d.key),
                          label: destLabel(L.of(context), d.key),
                          icon: index == i ? d.selectedIcon : d.icon,
                          selected: index == i,
                          onTap: () => go(i),
                        ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: _ConnectionBadge(onTap: () => go(networkTab)),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

class _SideItem extends StatelessWidget {
  const _SideItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.shortcut,
  });
  final String label;
  final String? shortcut;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: selected ? c.surfaceRaised : Colors.transparent,
        borderRadius: BorderRadius.circular(LabRadius.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(LabRadius.sm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: selected ? c.brandText : c.inkMuted,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: context.labText.label.copyWith(
                      color: selected ? c.ink : c.inkMuted,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (shortcut case final k?)
                  Text(k, style: context.labText.caption),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConnectionBadge extends ConsumerWidget {
  const _ConnectionBadge({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final net = ref.watch(networkProvider);
    return Align(
      alignment: Alignment.centerLeft,
      child: TailnetChip(
        label: net.summary,
        connected: net.connected,
        onTap: onTap,
      ),
    );
  }
}

/// Page scaffold used by each tab: big title, actions, scrolling body,
/// padding from the design system (phone 16, desktop 24).
class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.title,
    this.actions = const [],
    required this.children,
    this.subtitle,
  });
  final String title;
  final Widget? subtitle;
  final List<Widget> actions;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final pad = wide ? LabSpace.s6 : LabSpace.s4;
    return ListView(
      padding: EdgeInsets.fromLTRB(pad, pad, pad, pad + 24),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: Text(title, style: context.labText.title)),
            ...actions,
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: LabSpace.s2),
          subtitle!,
        ],
        SizedBox(height: wide ? LabSpace.s6 : LabSpace.s4),
        ...children,
      ],
    );
  }
}
