import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/blocker_ui.dart';
import '../integrations/integration.dart';
import '../integrations/registry.dart';
import '../integrations/ui.dart';
import '../model/service.dart';
import '../model/wake.dart';
import '../net/wake.dart';
import '../state/providers.dart';
import '../state/services.dart';

/// Blocking state of one Pi-hole or AdGuard Home, every 30 seconds.
final blockerStateProvider = FutureProvider.autoDispose
    .family<BlockerState, String>((ref, id) async {
      ref.watch(refreshProvider(id));
      final t = Timer(const Duration(seconds: 30), ref.invalidateSelf);
      ref.onDispose(t.cancel);
      final s = ref
          .read(configProvider)
          .services
          .where((e) => e.id == id)
          .firstOrNull;
      final blocker = s == null ? null : integrationFor(s.integrationId);
      if (blocker is! AdBlocker) {
        throw StateError('That service doesn\'t block ads.');
      }
      final api = await ref.watch(serviceApiProvider(id).future);
      return (blocker as AdBlocker).blocker(api);
    }, retry: noRetry);

/// The services whose integration blocks ads (Pi-hole, AdGuard Home).
List<(ServiceInstance, AdBlocker)> adBlockers(List<ServiceInstance> all) => [
  for (final s in all)
    if (integrationFor(s.integrationId) case final AdBlocker b) (s, b),
];

/// Network tab: one switch per DNS ad blocker.
class DnsBlockingCard extends ConsumerWidget {
  const DnsBlockingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blockers = adBlockers(
      ref.watch(configProvider.select((c) => c.services)),
    );
    return LabCard(
      title: 'DNS ad blocking',
      child: blockers.isEmpty
          ? const EmptyNote(
              'Add Pi-hole or AdGuard Home to switch ad blocking on and off from here.',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (s, b) in blockers)
                  _BlockerRow(service: s, blocker: b),
              ],
            ),
    );
  }
}

class _BlockerRow extends ConsumerWidget {
  const _BlockerRow({required this.service, required this.blocker});
  final ServiceInstance service;
  final AdBlocker blocker;

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool on) async {
    Duration? pauseFor;
    if (!on) {
      final choice = await showDialog<Duration>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text('Pause ${service.name}?'),
          children: [
            for (final (key, label, d) in const [
              ('5m', 'For 5 minutes', Duration(minutes: 5)),
              ('1h', 'For 1 hour', Duration(hours: 1)),
              ('off', 'Until I turn it back on', Duration.zero),
            ])
              SimpleDialogOption(
                key: ValueKey('dnsPause-$key'),
                onPressed: () => Navigator.pop(ctx, d),
                child: Text(label),
              ),
          ],
        ),
      );
      if (choice == null || !context.mounted) return;
      pauseFor = choice == Duration.zero ? null : choice;
    }
    await runAction(
      context,
      ref,
      service.id,
      (api) => blocker.setBlocking(api, on, pauseFor: pauseFor),
      done: on
          ? '${service.name}: blocking is back on'
          : pauseFor == null
          ? '${service.name}: blocking paused until you turn it back on'
          : '${service.name}: blocking paused for ${formatDuration(pauseFor)}',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(blockerStateProvider(service.id));
    final s = value.value;
    final c = context.lab;
    return ItemRow(
      title: service.name,
      subtitle: switch (value) {
        AsyncValue(hasError: true, :final error?) when s == null =>
          describeError(error),
        _ when s == null => 'Checking…',
        _ when s.blocking =>
          'Blocking · ${compactCount(s.queries)} queries · '
              '${(s.blockedShare * 100).toStringAsFixed(1)}% blocked',
        _ when s.resumesIn != null =>
          'Paused · back on in ${formatDuration(s.resumesIn!)}',
        _ => 'Paused until you turn it back on',
      },
      leading: Icon(
        s?.blocking == false ? Icons.shield_outlined : Icons.shield,
        color: s == null
            ? c.inkMuted
            : s.blocking
            ? c.ok
            : c.warn,
      ),
      trailing: Switch(
        key: ValueKey('dnsSwitch-${service.id}'),
        value: s?.blocking ?? false,
        onChanged: s == null ? null : (on) => _toggle(context, ref, on),
      ),
    );
  }
}

/// Network tab: wake sleeping PCs and servers with Wake-on-LAN.
class WakeOnLanCard extends ConsumerWidget {
  const WakeOnLanCard({super.key});

  Future<void> _wake(BuildContext context, WidgetRef ref, WakeTarget t) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final route = await ref.read(wakeProvider)(t);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            route == WakeRoute.server
                ? 'The Labrador server sent ${t.name} a wake packet. It can take a minute to start.'
                : 'Sent ${t.name} a wake packet from this device. It can take a minute to start.',
          ),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Couldn\'t wake ${t.name}: ${describeError(e)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targets = ref.watch(configProvider.select((c) => c.wakeTargets));
    final linked = ref.watch(configProvider.select((c) => c.server != null));
    return LabCard(
      title: 'Wake-on-LAN',
      trailing: TextButton.icon(
        key: const ValueKey('wakeAdd'),
        onPressed: () => showWakeEditor(context),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add'),
      ),
      child: targets.isEmpty
          ? const EmptyNote(
              'Wake a sleeping PC or server. Add it with its network card\'s MAC address, and turn on Wake-on-LAN in its BIOS or network settings.',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final t in targets)
                  ItemRow(
                    key: ValueKey('wakeRow-${t.id}'),
                    title: t.name,
                    subtitle: [
                      t.mac,
                      linked && t.viaServer
                          ? 'from the Labrador server'
                          : 'from this device',
                    ].join(' · '),
                    leading: Icon(
                      Icons.power_settings_new,
                      color: context.lab.inkMuted,
                    ),
                    onTap: () => showWakeEditor(context, existing: t),
                    trailing: FilledButton(
                      key: ValueKey('wake-${t.id}'),
                      onPressed: () => _wake(context, ref, t),
                      child: const Text('Wake'),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Adds a device to wake, or edits or removes [existing].
Future<void> showWakeEditor(BuildContext context, {WakeTarget? existing}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _WakeEditor(existing: existing),
    );

class _WakeEditor extends ConsumerStatefulWidget {
  const _WakeEditor({this.existing});
  final WakeTarget? existing;

  @override
  ConsumerState<_WakeEditor> createState() => _WakeEditorState();
}

class _WakeEditorState extends ConsumerState<_WakeEditor> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _mac = TextEditingController(text: widget.existing?.mac);
  late final _broadcast = TextEditingController(
    text: widget.existing?.broadcast ?? WakeTarget.defaultBroadcast,
  );
  late final _port = TextEditingController(
    text: '${widget.existing?.port ?? 9}',
  );
  late bool _viaServer = widget.existing?.viaServer ?? true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _mac.dispose();
    _broadcast.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final mac = normalizeMac(_mac.text);
    final port = int.tryParse(_port.text.trim());
    final broadcast = _broadcast.text.trim();
    final name = _name.text.trim();
    final error = name.isEmpty
        ? 'Give it a name.'
        : mac == null
        ? 'That isn\'t a MAC address. It looks like 00:11:22:AA:BB:CC.'
        : !isIpv4(broadcast)
        ? 'The broadcast address looks like 255.255.255.255 or 192.168.1.255.'
        : port == null || port < 1 || port > 65535
        ? 'The port is a number from 1 to 65535 (usually 9).'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final cfg = ref.read(configProvider.notifier);
    final e = widget.existing;
    await cfg.upsertWakeTarget(
      e == null
          ? WakeTarget.create(
              name: name,
              mac: mac!,
              broadcast: broadcast,
              port: port!,
              viaServer: _viaServer,
            )
          : e.copyWith(
              name: name,
              mac: mac,
              broadcast: broadcast,
              port: port,
              viaServer: _viaServer,
            ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final linked = ref.watch(configProvider.select((c) => c.server != null));
    final e = widget.existing;
    return AlertDialog(
      title: Text(e == null ? 'Add a device to wake' : 'Edit ${e.name}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('wakeName'),
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: LabSpace.s3),
              TextField(
                key: const ValueKey('wakeMac'),
                controller: _mac,
                decoration: const InputDecoration(
                  labelText: 'MAC address',
                  hintText: '00:11:22:AA:BB:CC',
                ),
              ),
              const SizedBox(height: LabSpace.s3),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: const ValueKey('wakeBroadcast'),
                      controller: _broadcast,
                      decoration: const InputDecoration(
                        labelText: 'Broadcast address',
                      ),
                    ),
                  ),
                  const SizedBox(width: LabSpace.s3),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('wakePort'),
                      controller: _port,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Port'),
                    ),
                  ),
                ],
              ),
              if (linked)
                CheckboxListTile(
                  key: const ValueKey('wakeViaServer'),
                  contentPadding: EdgeInsets.zero,
                  value: _viaServer,
                  onChanged: (v) => setState(() => _viaServer = v ?? true),
                  title: const Text('Send from the Labrador server'),
                  subtitle: const Text(
                    'Works away from home. Off: only from this device on the home network.',
                  ),
                )
              else ...[
                const SizedBox(height: LabSpace.s3),
                Text(
                  'Sent from this device, so it works on the home network. Linked to a Labrador server, it works from anywhere.',
                  style: context.labText.caption,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: LabSpace.s3),
                Text(
                  _error!,
                  key: const ValueKey('wakeError'),
                  style: context.labText.body.copyWith(color: context.lab.down),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (e != null)
          TextButton(
            key: const ValueKey('wakeRemove'),
            onPressed: () async {
              await ref.read(configProvider.notifier).removeWakeTarget(e.id);
              if (context.mounted) Navigator.pop(context);
            },
            child: Text('Remove', style: TextStyle(color: context.lab.down)),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('wakeSave'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
