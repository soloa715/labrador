import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';
import '../workloads_ui.dart';

class UnraidDisk {
  const UnraidDisk({
    required this.name,
    required this.type,
    required this.status,
    this.temp,
    this.errors = 0,
    this.size = 0,
    this.used = 0,
    this.spinning,
  });
  final String name;

  /// DATA, PARITY or CACHE.
  final String type;

  /// DISK_OK and friends.
  final String status;
  final int? temp;
  final int errors;

  /// Bytes; 0 for parity disks, which hold no files.
  final int size, used;
  final bool? spinning;

  bool get ok => status == 'DISK_OK';

  /// Nothing in the slot, which is fine.
  bool get absent => status == 'DISK_NP';

  String get statusText => switch (status) {
    'DISK_OK' => 'OK',
    'DISK_NP' => 'Empty',
    'DISK_NP_MISSING' => 'Missing',
    'DISK_INVALID' => 'Invalid',
    'DISK_WRONG' => 'Wrong disk',
    'DISK_DSBL' || 'DISK_NP_DSBL' || 'DISK_DSBL_NEW' => 'Disabled',
    'DISK_NEW' => 'New',
    _ => status.isEmpty ? 'Unknown' : status,
  };
}

class UnraidArray {
  const UnraidArray({
    required this.state,
    required this.used,
    required this.total,
    required this.disks,
    this.check = '',
    this.checkProgress = 0,
    this.checkErrors,
    this.checkDate,
  });
  final String state;
  final int used, total;
  final List<UnraidDisk> disks;

  /// Parity check: NEVER_RUN, RUNNING, PAUSED, COMPLETED, CANCELLED, FAILED.
  final String check;
  final int checkProgress;
  final int? checkErrors;
  final DateTime? checkDate;

  double get fraction => total == 0 ? 0 : used / total;

  String get stateText => switch (state) {
    'STARTED' => 'Started',
    'STOPPED' => 'Stopped',
    _ => state.toLowerCase().replaceAll('_', ' '),
  };

  String get checkText => switch (check) {
    'RUNNING' => 'Parity check running, $checkProgress%',
    'PAUSED' => 'Parity check paused at $checkProgress%',
    'NEVER_RUN' || '' => 'No parity check yet',
    _ => [
      'Last parity check ${check.toLowerCase()}',
      if (checkDate != null) formatDay(checkDate!),
      if (checkErrors != null)
        checkErrors == 0 ? 'no errors' : '$checkErrors errors',
    ].join(', '),
  };
}

/// Unraid's own GraphQL API (Unraid 7.2, or the Unraid Connect plugin)
/// with an API key.
class UnraidClient {
  UnraidClient(this.api);
  final ServiceApi api;

  Future<Map<String, Object?>> _q(
    String q, [
    Map<String, Object?> variables = const {},
  ]) => api.graphql('/graphql', q, variables);

  static const _disk =
      'name status temp numErrors fsSize fsUsed type isSpinning';

  Future<UnraidArray> array() async {
    final a = (await _q(
      'query { array { state capacity { kilobytes { used total } } '
      'parities { $_disk } disks { $_disk } caches { $_disk } '
      'parityCheckStatus { status progress errors date } } }',
    )).obj('array');
    final kb = a.obj('capacity').obj('kilobytes');
    final p = a.obj('parityCheckStatus');
    return UnraidArray(
      state: a.str('state'),
      used: kb.integer('used') * 1024,
      total: kb.integer('total') * 1024,
      check: p.str('status'),
      checkProgress: p.integer('progress'),
      checkErrors: p['errors'] == null ? null : p.integer('errors'),
      checkDate: p.date('date'),
      disks: [
        for (final d in [
          ...a.list('parities'),
          ...a.list('disks'),
          ...a.list('caches'),
        ].map((d) => d.asMap))
          UnraidDisk(
            name: d.str('name', 'Disk'),
            type: d.str('type'),
            status: d.str('status'),
            temp: d['temp'] == null ? null : d.integer('temp'),
            errors: d.integer('numErrors'),
            size: d.integer('fsSize') * 1024,
            used: d.integer('fsUsed') * 1024,
            spinning: d['isSpinning'] is bool ? d.boolean('isSpinning') : null,
          ),
      ],
    );
  }

  Future<List<Workload>> containers() async => [
    for (final c in (await _q(
      'query { docker { containers { id names image state status '
      'isUpdateAvailable } } }',
    )).obj('docker').list('containers').map((c) => c.asMap))
      _container(c),
  ];

  static Workload _container(Map<String, Object?> c) {
    final on = c.str('state') == 'RUNNING';
    final names = c.list('names');
    return Workload(
      id: c.str('id'),
      name: names.isEmpty
          ? c.str('image')
          : '${names.first}'.replaceFirst('/', ''),
      kind: WorkloadKind.container,
      running: on,
      state: [
        c.str('status', c.str('state').toLowerCase()),
        if (c.boolean('isUpdateAvailable')) 'update available',
      ].join(' · '),
      detail: c.str('image'),
      actions: on
          ? {WorkloadAction.restart, WorkloadAction.stop}
          : {WorkloadAction.start},
    );
  }

  Future<List<Workload>> vms() async => [
    for (final v in (await _q(
      'query { vms { domains { id name state } } }',
    )).obj('vms').list('domains').map((v) => v.asMap))
      _vm(v),
  ];

  static Workload _vm(Map<String, Object?> v) {
    final s = v.str('state');
    final on = s == 'RUNNING' || s == 'IDLE';
    return Workload(
      id: v.str('id'),
      name: v.str('name', 'VM'),
      kind: WorkloadKind.vm,
      running: on,
      state: switch (s) {
        'RUNNING' || 'IDLE' => 'Running',
        'SHUTOFF' => 'Off',
        'SHUTDOWN' => 'Shutting down',
        'PMSUSPENDED' => 'Asleep',
        'NOSTATE' || '' => 'Unknown',
        _ => s[0] + s.substring(1).toLowerCase(),
      },
      actions: on
          ? {WorkloadAction.reboot, WorkloadAction.stop}
          : s == 'SHUTOFF' || s == 'CRASHED'
          ? {WorkloadAction.start}
          : const {},
    );
  }

  /// Unread notifications that need attention: (alerts, warnings).
  Future<(int, int)> notifications() async {
    final n = (await _q(
      'query { notifications { overview { unread { alert warning } } } }',
    )).obj('notifications').obj('overview').obj('unread');
    return (n.integer('alert'), n.integer('warning'));
  }

  Future<void> act(Workload w, WorkloadAction a) async {
    final vm = w.kind == WorkloadKind.vm;
    final verb = switch (a) {
      WorkloadAction.start => 'start',
      WorkloadAction.stop || WorkloadAction.shutdown => 'stop',
      _ => vm ? 'reboot' : 'restart',
    };
    await _q(
      vm
          ? 'mutation (\$id: PrefixedID!) { vm { $verb(id: \$id) } }'
          : verb == 'restart'
          ? r'mutation ($id: PrefixedID!) { docker { restart(id: $id) { id } } }'
          : 'mutation (\$id: PrefixedID!) { docker { $verb(id: \$id) { id } } }',
      {'id': w.id},
    );
  }

  Future<String> logs(Workload w) async => [
    for (final l in (await _q(
      r'query ($id: PrefixedID!) { docker { logs(id: $id, tail: 300) '
      '{ lines { message } } } }',
      {'id': w.id},
    )).obj('docker').obj('logs').list('lines'))
      l.asMap.str('message'),
  ].join('\n');
}

/// Unraid: the array and its disks, containers and virtual machines. The
/// array itself can't be started or stopped from here.
class UnraidIntegration extends Integration implements WorkloadHost {
  UnraidIntegration();

  @override
  String get id => 'unraid';

  late final arrayData = serviceData(
    (api) => UnraidClient(api).array(),
    poll: const Duration(seconds: 60),
  );
  late final noticesData = serviceData(
    (api) => UnraidClient(api).notifications(),
    poll: const Duration(seconds: 60),
  );
  late final containersData = serviceData(
    (api) => UnraidClient(api).containers(),
    poll: const Duration(seconds: 15),
  );
  late final vmsData = serviceData(
    (api) => UnraidClient(api).vms(),
    poll: const Duration(seconds: 15),
  );

  @override
  Future<List<Workload>> workloads(ServiceApi api) async {
    final c = UnraidClient(api);
    // Docker or VMs may be switched off; show whichever answers.
    Object? failed;
    Future<List<Workload>> part(Future<List<Workload>> f) async {
      try {
        return await f;
      } on ApiException catch (e) {
        failed = e;
        return const [];
      }
    }

    final (containers, vms) = await both(part(c.containers()), part(c.vms()));
    if (containers.isEmpty && vms.isEmpty && failed != null) throw failed!;
    return [...containers, ...vms];
  }

  @override
  Future<void> act(ServiceApi api, Workload w, WorkloadAction a) =>
      UnraidClient(api).act(w, a);

  @override
  Future<String?> logs(ServiceApi api, Workload w) async =>
      w.kind == WorkloadKind.vm ? null : UnraidClient(api).logs(w);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final a = await UnraidClient(api).array();
    final temps = [for (final d in a.disks) ?d.temp];
    final bad = a.disks.where((d) => !d.ok && !d.absent).length;
    return [
      a.state == 'STARTED'
          ? Metric('${(a.fraction * 100).round()}%', 'Array full')
          : Metric(a.stateText, 'Array'),
      if (bad > 0) Metric('$bad', 'Disk problems'),
      if (temps.isNotEmpty)
        Metric('${temps.reduce((a, b) => a > b ? a : b)}°', 'Hottest disk'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DataCard(
      title: 'Notifications',
      data: noticesData,
      serviceId: s.id,
      hideWhen: (n) => n.$1 + n.$2 == 0,
      builder: (context, ref, n) => ItemRow(
        leading: Icon(
          Icons.warning_amber,
          size: 18,
          color: n.$1 > 0 ? context.lab.down : context.lab.warn,
        ),
        title: [
          if (n.$1 > 0) '${n.$1} ${n.$1 == 1 ? 'alert' : 'alerts'}',
          if (n.$2 > 0) '${n.$2} ${n.$2 == 1 ? 'warning' : 'warnings'}',
        ].join(', '),
        subtitle: 'Unread in Unraid',
      ),
    ),
    DataCard(
      title: 'Array',
      data: arrayData,
      serviceId: s.id,
      builder: (context, ref, a) => ItemList(
        empty: '',
        rows: [
          ItemRow(
            title: '${formatBytes(a.used)} of ${formatBytes(a.total)}',
            subtitle: a.checkText,
            trailing: StatusPill(
              a.state == 'STARTED' ? Health.healthy : Health.down,
              label: a.stateText,
            ),
            below: UsageBar('Used', a.fraction),
          ),
          for (final d in a.disks)
            if (!d.absent)
              ItemRow(
                title: d.name,
                subtitle: [
                  if (d.type == 'PARITY') 'Parity',
                  if (d.size > 0)
                    '${formatBytes(d.used)} of ${formatBytes(d.size)}',
                  if (d.spinning == false)
                    'Asleep'
                  else if (d.temp != null)
                    '${d.temp}°',
                  if (d.errors > 0) '${d.errors} errors',
                ].join(' · '),
                trailing: StatusPill(
                  !d.ok
                      ? Health.down
                      : d.errors > 0
                      ? Health.degraded
                      : Health.healthy,
                  label: d.statusText,
                ),
                below: d.size > 0 ? UsageBar('Used', d.used / d.size) : null,
              ),
        ],
      ),
    ),
    WorkloadsCard(
      host: this,
      data: containersData,
      service: s,
      title: 'Containers',
    ),
    WorkloadsCard(
      host: this,
      data: vmsData,
      service: s,
      title: 'Virtual machines',
    ),
  ];
}
