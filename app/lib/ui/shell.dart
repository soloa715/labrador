import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../state/providers.dart';
import 'home.dart';
import 'media.dart';
import 'network.dart';
import 'settings.dart';

/// Width at which the phone tab bar becomes a sidebar.
const desktopBreakpoint = 840.0;

class _Dest {
  const _Dest(this.label, this.icon, this.selectedIcon, this.key);
  final String label;
  final IconData icon, selectedIcon;
  final String key;
}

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
  _Dest('Network', Icons.hub_outlined, Icons.hub, 'nav-network'),
  _Dest('Settings', Icons.tune_outlined, Icons.tune, 'nav-settings'),
];

/// Adaptive app shell: bottom tab bar on phones, sidebar on tablets and
/// desktops. Downloads and Servers join later in Phase 2.
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => ShellState();
}

class ShellState extends ConsumerState<Shell> {
  int index = 0;

  void go(int i) => setState(() => index = i);

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onOpenNetwork: () => go(2)),
      const MediaScreen(),
      const NetworkScreen(),
      const SettingsScreen(),
    ];
    final body = IndexedStack(index: index, children: pages);
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    if (!wide) {
      return Scaffold(
        body: SafeArea(bottom: false, child: body),
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: go,
          destinations: [
            for (final d in _dests)
              NavigationDestination(
                key: ValueKey(d.key),
                icon: Icon(d.icon),
                selectedIcon: Icon(d.selectedIcon),
                label: d.label,
              ),
          ],
        ),
      );
    }
    final c = context.lab;
    return Scaffold(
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
                  for (final (i, d) in _dests.indexed)
                    _SideItem(
                      key: ValueKey(d.key),
                      label: d.label,
                      icon: index == i ? d.selectedIcon : d.icon,
                      selected: index == i,
                      onTap: () => go(i),
                    ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: _ConnectionBadge(onTap: () => go(2)),
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: body),
        ],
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
  });
  final String label;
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: selected ? c.brandText : c.inkMuted,
                ),
                const SizedBox(width: 12),
                Text(
                  label,
                  style: context.labText.label.copyWith(
                    color: selected ? c.ink : c.inkMuted,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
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
