import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../model/service.dart';
import '../state/services.dart';
import 'integration.dart';
import 'ui.dart';

/// Containers, VMs or LXCs on one host, grouped by compose project,
/// environment or node, each with start/stop/restart and logs.
class WorkloadsCard extends ConsumerWidget {
  const WorkloadsCard({
    super.key,
    required this.host,
    required this.data,
    required this.service,
    this.title,
    this.openLogs,
  });
  final WorkloadHost host;
  final FutureProviderFamily<List<Workload>, String> data;
  final ServiceInstance service;
  final String? title;

  /// Replaces the log screen for a workload (Pterodactyl's live console).
  final Widget Function(Workload w)? openLogs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(data(service.id));
    return AsyncCard<List<Workload>>(
      key: ValueKey('workloads-${service.id}'),
      title: title ?? _title(v.value),
      value: v,
      builder: (context, all) {
        if (all.isEmpty) return const EmptyNote('Nothing here yet.');
        final groups = <String?, List<Workload>>{};
        for (final w in all) {
          (groups[w.group] ??= []).add(w);
        }
        final sorted = groups.keys.toList()
          ..sort((a, b) => (a ?? '').compareTo(b ?? ''));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final g in sorted) ...[
              if (g != null)
                Padding(
                  padding: const EdgeInsets.only(
                    top: LabSpace.s2,
                    bottom: LabSpace.s1,
                  ),
                  child: Text(
                    g,
                    style: context.labText.caption.copyWith(
                      color: context.lab.inkMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              for (final w in groups[g]!..sort(_byName))
                WorkloadRow(
                  workload: w,
                  host: host,
                  service: service,
                  openLogs: openLogs,
                ),
            ],
          ],
        );
      },
    );
  }

  static int _byName(Workload a, Workload b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  String _title(List<Workload>? all) {
    if (all == null || all.isEmpty) return 'Workloads';
    final kinds = all.map((w) => w.kind).toSet();
    if (kinds.length == 1) {
      return switch (kinds.single) {
        WorkloadKind.container => 'Containers',
        WorkloadKind.vm => 'Virtual machines',
        WorkloadKind.lxc => 'Containers (LXC)',
        WorkloadKind.node => 'Nodes',
        WorkloadKind.stack => 'Stacks',
        WorkloadKind.game => 'Game servers',
      };
    }
    return 'Guests';
  }
}

class WorkloadRow extends ConsumerWidget {
  const WorkloadRow({
    super.key,
    required this.workload,
    required this.host,
    required this.service,
    this.openLogs,
  });
  final Workload workload;
  final WorkloadHost host;
  final ServiceInstance service;
  final Widget Function(Workload w)? openLogs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = workload;
    final health = !w.running
        ? Health.down
        : w.health == 'unhealthy'
        ? Health.degraded
        : Health.healthy;
    final usage = [
      if (w.cpu != null) 'CPU ${(w.cpu! * 100).toStringAsFixed(0)}%',
      if (w.memory != null)
        w.memoryMax == null || w.memoryMax == 0
            ? formatBytes(w.memory!)
            : '${formatBytes(w.memory!)} of ${formatBytes(w.memoryMax!)}',
    ].join(' · ');
    return ItemRow(
      key: ValueKey('wl-${w.id}'),
      leading: Icon(
        switch (w.kind) {
          WorkloadKind.container => Icons.inventory_2_outlined,
          WorkloadKind.vm => Icons.computer_outlined,
          WorkloadKind.lxc => Icons.view_in_ar_outlined,
          WorkloadKind.node => Icons.dns_outlined,
          WorkloadKind.stack => Icons.layers_outlined,
          WorkloadKind.game => Icons.sports_esports_outlined,
        },
        size: 18,
        color: context.lab.inkMuted,
      ),
      title: w.name,
      subtitle: [
        ?w.detail,
        if (w.state.isNotEmpty) w.state,
        if (usage.isNotEmpty) usage,
      ].join('\n'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusPill(
            health,
            label: w.running
                ? (w.health == null ? 'Running' : _cap(w.health!))
                : 'Stopped',
          ),
          PopupMenuButton<Object>(
            key: ValueKey('wlMenu-${w.id}'),
            tooltip: 'Actions',
            icon: const Icon(Icons.more_vert),
            itemBuilder: (_) => [
              for (final a in WorkloadAction.values)
                if (w.actions.contains(a))
                  PopupMenuItem(
                    key: ValueKey('wl-${a.name}-${w.id}'),
                    value: a,
                    child: Text(a.label),
                  ),
              PopupMenuItem(
                key: ValueKey('wl-logs-${w.id}'),
                value: 'logs',
                child: Text(openLogs == null ? 'Logs' : 'Console'),
              ),
            ],
            onSelected: (v) => v is WorkloadAction
                ? workloadAction(context, ref, host, service, w, v)
                : Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          openLogs?.call(w) ??
                          LogsScreen(host: host, service: service, workload: w),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

/// Runs [action] on [w], asking first when it interrupts something.
Future<bool> workloadAction(
  BuildContext context,
  WidgetRef ref,
  WorkloadHost host,
  ServiceInstance service,
  Workload w,
  WorkloadAction action,
) async {
  if (action.destructive) {
    final ok = await confirm(
      context,
      title: '${action.label} ${w.name}?',
      body: switch (action) {
        WorkloadAction.restart ||
        WorkloadAction.reboot ||
        WorkloadAction.redeploy =>
          'Whatever it is doing will be interrupted while it starts again.',
        _ => 'It stays off until you start it again.',
      },
      action: action.label,
    );
    if (!ok || !context.mounted) return false;
  }
  final past = switch (action) {
    WorkloadAction.start => 'Started',
    WorkloadAction.stop => 'Stopped',
    WorkloadAction.shutdown => 'Shutting down',
    WorkloadAction.restart => 'Restarted',
    WorkloadAction.reboot => 'Rebooting',
    WorkloadAction.redeploy => 'Redeployed',
  };
  return runAction(
    context,
    ref,
    service.id,
    (api) => host.act(api, w, action),
    done: '$past ${w.name}',
  );
}

/// The last lines of a workload's log, newest at the bottom.
class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({
    super.key,
    required this.host,
    required this.service,
    required this.workload,
  });
  final WorkloadHost host;
  final ServiceInstance service;
  final Workload workload;

  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends ConsumerState<LogsScreen> {
  late Future<String?> _logs = _load();
  final _scroll = ScrollController();

  Future<String?> _load() async {
    final api = await ref.read(serviceApiProvider(widget.service.id).future);
    final text = await widget.host.logs(api, widget.workload);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
    return text;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.workload.name),
      actions: [
        IconButton(
          key: const ValueKey('logsReload'),
          tooltip: 'Reload',
          icon: const Icon(Icons.refresh),
          onPressed: () => setState(() => _logs = _load()),
        ),
      ],
    ),
    body: FutureBuilder<String?>(
      future: _logs,
      builder: (context, snap) {
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(LabSpace.s4),
            child: ErrorText(snap.error!),
          );
        }
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final text = snap.data;
        return Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.all(LabSpace.s4),
            child: SelectableText(
              key: const ValueKey('logsText'),
              text == null
                  ? '${widget.service.name} doesn\'t share logs for this.'
                  : text.trim().isEmpty
                  ? 'The log is empty.'
                  : text,
              style: context.labText.mono,
            ),
          ),
        );
      },
    ),
  );
}
