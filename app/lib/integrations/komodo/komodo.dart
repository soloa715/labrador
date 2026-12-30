import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';
import '../workloads_ui.dart';

class KomodoUpdate {
  const KomodoUpdate({
    required this.what,
    required this.target,
    required this.success,
    required this.running,
    required this.when,
    this.who = '',
  });
  final String what, target, who;
  final bool success, running;
  final DateTime when;
}

/// Komodo Core's API: every call is a POST to `/read/<Name>` or
/// `/execute/<Name>` with an API key and its secret.
class KomodoClient {
  KomodoClient(this.api, {this.wait = const Duration(seconds: 1)});
  final ServiceApi api;

  /// Between looks at whether an action has finished.
  final Duration wait;

  Future<Object?> read(String name, [Map<String, Object?> body = const {}]) =>
      api.post('/read/$name', body: body);

  Future<List<Workload>> servers() async => [
    for (final s in (await read('ListServers')).asList.map((s) => s.asMap))
      if (!s.boolean('template')) _server(s),
  ];

  static const _gb = 1024 * 1024 * 1024;

  static Workload _server(Map<String, Object?> s) {
    final i = s.obj('info');
    final state = i.str('state');
    final up = state == 'Ok';
    final stats = up ? i.obj('stats') : const <String, Object?>{};
    final disk = stats.number('disk_total_gb');
    return Workload(
      id: s.str('id'),
      name: s.str('name'),
      kind: WorkloadKind.node,
      running: up,
      state: switch (state) {
        'Ok' => 'Online',
        'Disabled' => 'Disabled in Komodo',
        _ => 'Not answering',
      },
      detail: disk > 0
          ? 'Disk ${(stats.number('disk_used_gb') / disk * 100).round()}% used'
          : null,
      cpu: stats['cpu_perc'] == null ? null : stats.number('cpu_perc') / 100,
      memory: stats['mem_used_gb'] == null
          ? null
          : (stats.number('mem_used_gb') * _gb).round(),
      memoryMax: stats['mem_total_gb'] == null
          ? null
          : (stats.number('mem_total_gb') * _gb).round(),
    );
  }

  Future<List<Workload>> stacks() async => [
    for (final s in (await read('ListStacks')).asList.map((s) => s.asMap))
      if (!s.boolean('template'))
        _workload(
          s,
          WorkloadKind.stack,
          detail: [
            for (final v in s.obj('info').list('services'))
              v.asMap.str('service'),
          ].join(', '),
          update: s
              .obj('info')
              .list('services')
              .any((v) => v.asMap.boolean('update_available')),
        ),
  ];

  Future<List<Workload>> deployments() async => [
    for (final s in (await read('ListDeployments')).asList.map((s) => s.asMap))
      if (!s.boolean('template'))
        _workload(
          s,
          WorkloadKind.container,
          detail: s.obj('info').str('image'),
          update: s.obj('info').boolean('update_available'),
        ),
  ];

  static Workload _workload(
    Map<String, Object?> s,
    WorkloadKind kind, {
    required String detail,
    required bool update,
  }) {
    final i = s.obj('info');
    final state = i.str('state');
    final running = const {
      'running',
      'unhealthy',
      'restarting',
      'deploying',
    }.contains(state);
    final missing = state == 'down' || state == 'not_deployed';
    final server = i.str('server_name', i.str('swarm_name'));
    return Workload(
      id: s.str('id'),
      name: s.str('name'),
      kind: kind,
      running: running,
      health: state == 'unhealthy' ? 'unhealthy' : null,
      state: [
        i.str('status').isEmpty || missing ? words(state) : i.str('status'),
        if (update) 'update available',
      ].join(' · '),
      group: server.isEmpty ? null : server,
      detail: detail.isEmpty ? null : detail,
      actions: running
          ? {
              WorkloadAction.stop,
              WorkloadAction.restart,
              WorkloadAction.redeploy,
            }
          : {if (!missing) WorkloadAction.start, WorkloadAction.redeploy},
    );
  }

  /// `not_deployed` or `DeployStack` as "Not deployed", "Deploy stack".
  static String words(String s) {
    final w = s
        .replaceAllMapped(
          RegExp('(?<=[a-z0-9])[A-Z]'),
          (m) => ' ${m[0]!.toLowerCase()}',
        )
        .replaceAll('_', ' ');
    return w.isEmpty ? w : w[0].toUpperCase() + w.substring(1);
  }

  /// Runs an action. Komodo answers at once and works on; this waits up to
  /// 20 looks for it to finish so a failure is shown, then lets it run.
  Future<void> act(Workload w, WorkloadAction a) async {
    final stack = w.kind == WorkloadKind.stack;
    final verb = switch (a) {
      WorkloadAction.start => 'Start',
      WorkloadAction.stop || WorkloadAction.shutdown => 'Stop',
      WorkloadAction.restart || WorkloadAction.reboot => 'Restart',
      WorkloadAction.redeploy => 'Deploy',
    };
    final name = stack
        ? '${verb}Stack'
        : a == WorkloadAction.redeploy
        ? 'Deploy'
        : '${verb}Deployment';
    var u = (await api.post(
      '/execute/$name',
      body: {stack ? 'stack' : 'deployment': w.id},
    )).asMap;
    final id = u.obj('_id').str(r'$oid', u.str('id'));
    for (var i = 0; i < 20 && u.str('status') != 'Complete'; i++) {
      if (id.isEmpty) return;
      await Future<void>.delayed(wait);
      u = (await read('GetUpdate', {'id': id})).asMap;
    }
    if (u.str('status') == 'Complete' && !u.boolean('success', true)) {
      final failed = u
          .list('logs')
          .map((l) => l.asMap)
          .where((l) => !l.boolean('success', true));
      final why = failed.isEmpty ? '' : failed.last.str('stderr').trim();
      throw ApiException(
        200,
        why.isEmpty
            ? 'Komodo couldn\'t do that. Its update log says why.'
            : why.split('\n').last,
      );
    }
  }

  Future<String> logs(Workload w) async {
    final l =
        (await (w.kind == WorkloadKind.stack
                ? read('GetStackLog', {
                    'stack': w.id,
                    'services': const <String>[],
                    'tail': 300,
                  })
                : read('GetDeploymentLog', {'deployment': w.id, 'tail': 300})))
            .asMap;
    return [
      l.str('stdout'),
      l.str('stderr'),
    ].where((s) => s.trim().isNotEmpty).join('\n');
  }

  /// The latest things Komodo did, with their targets' names from [names].
  Future<List<KomodoUpdate>> updates(Map<String, String> names) async => [
    for (final u in (await read(
      'ListUpdates',
    )).asMap.list('updates').take(15).map((u) => u.asMap))
      KomodoUpdate(
        what: words(u.str('operation')),
        target:
            names[u.obj('target').str('id')] ??
            u.obj('target').str('type').toLowerCase(),
        success: u.boolean('success'),
        running: u.str('status') != 'Complete',
        when: DateTime.fromMillisecondsSinceEpoch(u.integer('start_ts')),
        // Komodo's own user is all zeros.
        who: RegExp(r'^[0-9a-f]{24}$').hasMatch(u.str('username'))
            ? ''
            : u.str('username'),
      ),
  ];
}

/// Komodo: servers with load, stacks and deployments with start, stop,
/// restart, redeploy and logs, and what was done lately.
class KomodoIntegration extends Integration implements WorkloadHost {
  KomodoIntegration();

  @override
  String get id => 'komodo';

  late final workloadsData = serviceData(
    workloads,
    poll: const Duration(seconds: 15),
  );
  late final updatesData = serviceData((api) async {
    final c = KomodoClient(api);
    final (servers, stacks, deployments) = await all3(
      c.servers(),
      c.stacks(),
      c.deployments(),
    );
    return c.updates({
      for (final w in [...servers, ...stacks, ...deployments]) w.id: w.name,
    });
  }, poll: const Duration(seconds: 30));

  @override
  Future<List<Workload>> workloads(ServiceApi api) async {
    final c = KomodoClient(api);
    final (servers, stacks, deployments) = await all3(
      c.servers(),
      c.stacks(),
      c.deployments(),
    );
    return [...servers, ...stacks, ...deployments];
  }

  @override
  Future<void> act(ServiceApi api, Workload w, WorkloadAction a) =>
      KomodoClient(api).act(w, a);

  @override
  Future<String?> logs(ServiceApi api, Workload w) async =>
      w.kind == WorkloadKind.node ? null : KomodoClient(api).logs(w);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = KomodoClient(api);
    final (servers, stacks, deployments) = await all3(
      c.read('GetServersSummary'),
      c.read('GetStacksSummary'),
      c.read('GetDeploymentsSummary'),
    );
    String up(Object? s, String k) =>
        '${s.asMap.integer(k)}/${s.asMap.integer('total')}';
    final sick =
        stacks.asMap.integer('unhealthy') +
        deployments.asMap.integer('unhealthy');
    return [
      Metric(up(servers, 'healthy'), 'Servers up'),
      if (sick > 0) Metric('$sick', 'Unhealthy'),
      Metric(up(stacks, 'running'), 'Stacks up'),
      Metric(up(deployments, 'running'), 'Deployments up'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    WorkloadsCard(
      host: this,
      data: workloadsData,
      service: s,
      title: 'Servers, stacks and deployments',
    ),
    DataCard(
      title: 'Recent updates',
      data: updatesData,
      serviceId: s.id,
      builder: (context, ref, updates) => ItemList(
        empty: 'Nothing has been done yet.',
        rows: [
          for (final u in updates)
            ItemRow(
              leading: Icon(
                u.running
                    ? Icons.hourglass_empty
                    : u.success
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                size: 18,
                color: u.success || u.running
                    ? context.lab.inkMuted
                    : context.lab.down,
              ),
              title: '${u.what}: ${u.target}',
              subtitle: [
                u.running
                    ? 'Running'
                    : u.success
                    ? 'Done'
                    : 'Failed',
                formatAgo(u.when),
                if (u.who.isNotEmpty) u.who,
              ].join(' · '),
            ),
        ],
      ),
    ),
  ];
}
