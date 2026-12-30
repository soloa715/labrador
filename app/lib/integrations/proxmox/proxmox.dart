import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';
import '../workloads_ui.dart';

/// Proxmox VE's API (`/api2/json`), with an API token. Every response is
/// wrapped in `{"data": …}`.
class ProxmoxClient {
  ProxmoxClient(this.api);
  final ServiceApi api;

  Future<Object?> data(String path, [Map<String, Object?>? q]) async =>
      (await api.get('/api2/json$path', query: q)).asMap['data'];

  Future<List<Workload>> nodes() async => [
    for (final n in (await data('/cluster/resources', {'type': 'node'})).asList)
      () {
        final j = n.asMap;
        final online = j.str('status') == 'online';
        return Workload(
          id: j.str('node'),
          name: j.str('node'),
          kind: WorkloadKind.node,
          running: online,
          state: online ? 'Online' : 'Offline',
          detail: online && j['uptime'] != null
              ? 'Up ${formatDuration(Duration(seconds: j.integer('uptime')))} · ${j.integer('maxcpu')} CPUs'
              : null,
          cpu: online ? j.number('cpu') : null,
          memory: online ? j.integer('mem') : null,
          memoryMax: online ? j.integer('maxmem') : null,
        );
      }(),
  ];

  Future<List<Workload>> guests() async => [
    for (final g in (await data('/cluster/resources', {'type': 'vm'})).asList)
      if (g.asMap.integer('template') != 1) _guest(g.asMap),
  ];

  static Workload _guest(Map<String, Object?> j) {
    final type = j.str('type');
    final status = j.str('status');
    final running = status == 'running';
    final vmid = j.integer('vmid');
    return Workload(
      id: '$type/$vmid',
      name: j.str('name', '$vmid'),
      kind: type == 'lxc' ? WorkloadKind.lxc : WorkloadKind.vm,
      running: running,
      state: switch (status) {
        'running' => 'Running',
        'stopped' => 'Stopped',
        'paused' => 'Paused',
        _ => status,
      },
      group: j.str('node'),
      detail: [
        '$vmid',
        if (running && j['uptime'] != null)
          'up ${formatDuration(Duration(seconds: j.integer('uptime')))}',
        if (j['maxcpu'] != null) '${j.integer('maxcpu')} CPUs',
      ].join(' · '),
      cpu: running ? j.number('cpu') : null,
      memory: running ? j.integer('mem') : null,
      memoryMax: j['maxmem'] == null ? null : j.integer('maxmem'),
      actions: running
          ? {
              WorkloadAction.shutdown,
              WorkloadAction.reboot,
              WorkloadAction.stop,
            }
          : {WorkloadAction.start},
      ref: {'node': j.str('node'), 'type': type, 'vmid': vmid},
    );
  }

  /// Starts a task (start, shutdown, reboot, stop) and returns its UPID.
  Future<String> act(Workload w, WorkloadAction a) async {
    final verb = switch (a) {
      WorkloadAction.start => 'start',
      WorkloadAction.shutdown => 'shutdown',
      WorkloadAction.reboot ||
      WorkloadAction.restart ||
      WorkloadAction.redeploy => 'reboot',
      WorkloadAction.stop => 'stop',
    };
    final r = (await api.postForm(
      '/api2/json/nodes/${w.ref['node']}/${w.ref['type']}/${w.ref['vmid']}/status/$verb',
      const {},
    )).asMap;
    return r.str('data');
  }
}

/// Proxmox VE: nodes with load, and every VM and LXC with start, shut
/// down, reboot and stop.
class ProxmoxIntegration extends Integration implements WorkloadHost {
  ProxmoxIntegration();

  @override
  String get id => 'proxmox';

  late final workloadsData = serviceData(
    workloads,
    poll: const Duration(seconds: 10),
  );

  @override
  Future<List<Workload>> workloads(ServiceApi api) async {
    final c = ProxmoxClient(api);
    final (nodes, guests) = await both(c.nodes(), c.guests());
    return [...nodes, ...guests];
  }

  @override
  Future<void> act(ServiceApi api, Workload w, WorkloadAction a) =>
      ProxmoxClient(api).act(w, a);

  @override
  Future<String?> logs(ServiceApi api, Workload w) async => null;

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final all = await workloads(api);
    final guests = all.where((w) => w.kind != WorkloadKind.node);
    final nodes = all.where((w) => w.kind == WorkloadKind.node).toList();
    final offline = nodes.where((n) => !n.running).length;
    final cpu = nodes.where((n) => n.cpu != null);
    return [
      Metric(
        '${guests.where((g) => g.running).length}/${guests.length}',
        'Guests up',
      ),
      if (offline > 0)
        Metric('$offline', offline == 1 ? 'Node down' : 'Nodes down')
      else if (cpu.isNotEmpty)
        Metric(
          '${(cpu.fold<double>(0, (a, n) => a + n.cpu!) / cpu.length * 100).round()}%',
          'CPU',
        ),
      Metric('${nodes.length}', nodes.length == 1 ? 'Node' : 'Nodes'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    WorkloadsCard(host: this, data: workloadsData, service: s),
  ];
}
