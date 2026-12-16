import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/catalog.dart';
import '../integrations/registry.dart';
import '../model/service.dart';
import '../net/health.dart';
import '../state/providers.dart';
import '../state/services.dart';
import 'discover.dart';
import 'open_web.dart';
import 'service_detail.dart';
import 'service_editor.dart';
import 'shell.dart';
import 'update_ui.dart';

/// Home: what needs attention first, then every service as a tile.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({
    super.key,
    this.onOpenNetwork,
    this.onOpenSettings,
    this.onSearch,
  });
  final VoidCallback? onOpenNetwork;

  /// Phones only: desktops search from the sidebar and Ctrl/Cmd K.
  final VoidCallback? onSearch;

  /// Phones only: Settings isn't in the tab bar there.
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(configProvider.select((c) => c.services));
    final health = ref.watch(healthProvider);
    final net = ref.watch(networkProvider);
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final attention = [
      for (final s in services)
        if (health[s.id]?.health case Health.down || Health.degraded) s,
    ];

    return RefreshIndicator(
      onRefresh: () => ref.read(healthProvider.notifier).checkAll(),
      child: PageFrame(
        title: 'Home',
        subtitle: wide
            ? null
            : Align(
                alignment: Alignment.centerLeft,
                child: TailnetChip(
                  label: net.summary,
                  connected: net.connected,
                  onTap: onOpenNetwork,
                ),
              ),
        actions: [
          if (onSearch != null)
            IconButton(
              key: const ValueKey('search'),
              tooltip: 'Search',
              icon: const Icon(Icons.search),
              onPressed: onSearch,
            ),
          IconButton(
            key: const ValueKey('discover'),
            tooltip: 'Find services',
            icon: const Icon(Icons.radar),
            onPressed: () => openDiscovery(context),
          ),
          IconButton(
            key: const ValueKey('addService'),
            tooltip: 'Add a service',
            icon: const Icon(Icons.add),
            onPressed: () => openServiceEditor(context),
          ),
          if (onOpenSettings != null)
            IconButton(
              key: const ValueKey('openSettings'),
              tooltip: 'Settings',
              icon: const Icon(Icons.tune),
              onPressed: onOpenSettings,
            ),
        ],
        children: [
          const UpdateBanner(),
          if (net.error != null) ...[
            LabCard(
              accent: context.lab.down,
              child: Text(net.error!, style: context.labText.body),
            ),
            const SizedBox(height: LabSpace.s4),
          ],
          if (services.isEmpty)
            const _EmptyHome()
          else ...[
            if (attention.isNotEmpty) ...[
              _NeedsAttention(services: attention, health: health),
              const SizedBox(height: LabSpace.s6),
            ],
            for (final s in services)
              if (integrationFor(s.integrationId)?.homeCard(s) case final card?)
                Padding(
                  padding: const EdgeInsets.only(bottom: LabSpace.s2),
                  child: card,
                ),
            Text(
              'Services',
              style: context.labText.label.copyWith(
                color: context.lab.inkMuted,
              ),
            ),
            const SizedBox(height: LabSpace.s3),
            _TileGrid(services: services, health: health),
          ],
        ],
      ),
    );
  }
}

class _EmptyHome extends StatelessWidget {
  const _EmptyHome();

  @override
  Widget build(BuildContext context) {
    return LabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('No services yet', style: context.labText.heading),
          const SizedBox(height: LabSpace.s2),
          Text(
            'Labrador can look for apps on your tailnet, WireGuard network or the hosts you name, '
            'or you can add one by its address.',
            style: context.labText.body.copyWith(color: context.lab.inkMuted),
          ),
          const SizedBox(height: LabSpace.s4),
          Wrap(
            spacing: LabSpace.s3,
            runSpacing: LabSpace.s3,
            children: [
              FilledButton.icon(
                key: const ValueKey('emptyDiscover'),
                onPressed: () => openDiscovery(context),
                icon: const Icon(Icons.radar),
                label: const Text('Find services'),
              ),
              OutlinedButton.icon(
                onPressed: () => openServiceEditor(context),
                icon: const Icon(Icons.add),
                label: const Text('Add by address'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NeedsAttention extends ConsumerWidget {
  const _NeedsAttention({required this.services, required this.health});
  final List<ServiceInstance> services;
  final Map<String, HealthResult> health;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.lab;
    return LabCard(
      key: const ValueKey('needsAttention'),
      title: 'Needs attention',
      accent: c.down.withValues(alpha: .5),
      child: Column(
        children: [
          for (final s in services)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  ServiceLogo(name: s.name),
                  const SizedBox(width: LabSpace.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: context.labText.label),
                        Text(
                          _reason(health[s.id]),
                          style: context.labText.caption,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  StatusPill(health[s.id]!.health, label: health[s.id]!.label),
                  const SizedBox(width: LabSpace.s2),
                  OutlinedButton(
                    onPressed: () => ref.read(healthProvider.notifier).check(s),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _reason(HealthResult? r) {
    if (r == null) return '';
    final d = r.detail ?? '';
    return d.split('\n').first;
  }
}

class _TileGrid extends ConsumerWidget {
  const _TileGrid({required this.services, required this.health});
  final List<ServiceInstance> services;
  final Map<String, HealthResult> health;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (context, box) {
        final cols = (box.maxWidth / 280).floor().clamp(1, 6);
        final w = (box.maxWidth - LabSpace.s3 * (cols - 1)) / cols;
        return Wrap(
          spacing: LabSpace.s3,
          runSpacing: LabSpace.s3,
          children: [
            for (final s in services)
              SizedBox(
                width: w,
                child: _Tile(service: s, result: health[s.id]),
              ),
          ],
        );
      },
    );
  }
}

class _Tile extends ConsumerWidget {
  const _Tile({required this.service, this.result});
  final ServiceInstance service;
  final HealthResult? result;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = manifestFor(service.integrationId);
    final r = result;
    // L2 numbers when the integration has them, else response and version.
    final live = integrationFor(service.integrationId) == null
        ? null
        : ref.watch(dashboardProvider(service.id)).value;
    final metrics = live != null && live.isNotEmpty
        ? live.take(3).toList()
        : <Metric>[
            if (r?.latency != null)
              Metric('${r!.latency!.inMilliseconds} ms', 'Response'),
            if (r?.version != null) Metric(r!.version!, 'Version'),
          ];
    return ServiceTile(
      key: ValueKey('tile-${service.name}'),
      name: service.name,
      health: r?.health ?? Health.unknown,
      healthLabel: r == null ? 'Checking' : r.label,
      subtitle: r?.address != null
          ? '${m.name == service.name ? m.category.label : m.name} · ${r!.address!.kind.label}'
          : m.name == service.name
          ? m.category.label
          : m.name,
      metrics: metrics,
      onTap: () => openServiceDetail(context, service.id),
      onSecondary: (pos) => _menu(context, ref, pos),
      action: m.hasWebUi
          ? Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 36)),
                onPressed: () => openWebUi(context, ref, service),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Open'),
              ),
            )
          : null,
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, Offset pos) async {
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: const [
        PopupMenuItem(value: 'open', child: Text('Open web UI')),
        PopupMenuItem(value: 'check', child: Text('Check now')),
        PopupMenuItem(value: 'edit', child: Text('Edit')),
      ],
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'open':
        await openWebUi(context, ref, service);
      case 'check':
        await ref.read(healthProvider.notifier).check(service);
      case 'edit':
        await openServiceEditor(context, existing: service);
    }
  }
}
