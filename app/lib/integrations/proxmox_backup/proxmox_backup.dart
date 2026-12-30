import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class PbsDatastore {
  const PbsDatastore({
    required this.name,
    this.total = 0,
    this.used = 0,
    this.full,
    this.error,
  });
  final String name;
  final int total, used;

  /// When it will be full at the current pace, as the server estimates it.
  final DateTime? full;
  final String? error;

  double get fraction => total == 0 ? 0 : used / total;
}

class PbsBackup {
  const PbsBackup({
    required this.type,
    required this.id,
    required this.where,
    required this.last,
    required this.count,
  });

  /// vm, ct or host.
  final String type, id;

  /// Datastore, and namespace when it isn't the root one.
  final String where;
  final DateTime last;
  final int count;

  String get title => switch (type) {
    'vm' => 'VM $id',
    'ct' => 'Container $id',
    _ => id,
  };
}

class PbsTask {
  const PbsTask({
    required this.type,
    required this.target,
    required this.status,
    required this.when,
  });
  final String type, target, status;
  final DateTime when;

  bool get warning => status.startsWith('WARNINGS');

  String get title {
    final what = switch (type) {
      'backup' => 'Backup',
      'verify' || 'verificationjob' || 'verify_group' => 'Verify',
      'prune' || 'prunejob' => 'Prune',
      'sync' || 'syncjob' => 'Sync',
      'garbage_collection' => 'Garbage collection',
      'tape-backup' || 'tape-backup-job' => 'Tape backup',
      'aptupdate' => 'Update check',
      _ => type.replaceAll(RegExp('[-_]'), ' '),
    };
    return target.isEmpty ? what : '$what: $target';
  }
}

/// Proxmox Backup Server's API with a token. Reads only.
class ProxmoxBackupClient {
  ProxmoxBackupClient(this.api);
  final ServiceApi api;

  Future<List<Map<String, Object?>>> _get(
    String path, [
    Map<String, Object?>? query,
  ]) async => [
    for (final e in (await api.get(
      '/api2/json$path',
      query: query,
    )).asMap.list('data'))
      e.asMap,
  ];

  Future<List<PbsDatastore>> datastores() async => [
    for (final d in await _get('/status/datastore-usage'))
      PbsDatastore(
        name: d.str('store'),
        total: d.integer('total'),
        used: d.integer('used'),
        // Absent without enough history, 0 or in the past when it isn't
        // filling up.
        full: _future(d.integer('estimated-full-date')),
        error: d.strOrNull('error'),
      ),
  ];

  static DateTime _time(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);

  static DateTime? _future(int s) {
    final t = _time(s);
    return t.isAfter(DateTime.now()) ? t : null;
  }

  /// The newest backup of every machine, newest first.
  Future<List<PbsBackup>> backups() async {
    final out = <PbsBackup>[];
    for (final s in await datastores()) {
      if (s.error != null) continue;
      final at = '/admin/datastore/${Uri.encodeComponent(s.name)}';
      final spaces = await _get('$at/namespace');
      for (final n in spaces.take(30)) {
        final ns = n.str('ns');
        for (final g in await _get('$at/groups', {
          if (ns.isNotEmpty) 'ns': ns,
        })) {
          out.add(
            PbsBackup(
              type: g.str('backup-type'),
              id: g.str('backup-id'),
              where: ns.isEmpty ? s.name : '${s.name}/$ns',
              last: _time(g.integer('last-backup')),
              count: g.integer('backup-count'),
            ),
          );
        }
      }
    }
    return out..sort((a, b) => b.last.compareTo(a.last));
  }

  /// Jobs of the last [days] days that failed or ended with warnings.
  Future<List<PbsTask>> failed({int days = 7}) async => [
    for (final t in await _get('/nodes/localhost/tasks', {
      'errors': 1,
      'limit': 50,
      'since':
          DateTime.now()
              .subtract(Duration(days: days))
              .millisecondsSinceEpoch ~/
          1000,
    }))
      // Running tasks have no status yet.
      if (t.str('status').isNotEmpty)
        PbsTask(
          type: t.str('worker_type'),
          target: t.str('worker_id'),
          status: t.str('status'),
          when: _time(t.integer('endtime', t.integer('starttime'))),
        ),
  ];
}

/// Proxmox Backup Server: how full the datastores are, the last backup of
/// each machine, and jobs that failed.
class ProxmoxBackupIntegration extends Integration {
  ProxmoxBackupIntegration();

  @override
  String get id => 'proxmox-backup';

  late final storesData = serviceData(
    (api) => ProxmoxBackupClient(api).datastores(),
    poll: const Duration(minutes: 1),
  );
  late final backupsData = serviceData(
    (api) => ProxmoxBackupClient(api).backups(),
    poll: const Duration(minutes: 5),
  );
  late final failedData = serviceData(
    (api) => ProxmoxBackupClient(api).failed(),
    poll: const Duration(minutes: 1),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = ProxmoxBackupClient(api);
    final (stores, failed) = await both(c.datastores(), c.failed(days: 1));
    return [
      if (stores.isNotEmpty)
        Metric(
          '${(stores.map((s) => s.fraction).reduce((a, b) => a > b ? a : b) * 100).round()}%',
          stores.length == 1 ? 'Full' : 'Fullest store',
        ),
      Metric('${failed.where((t) => !t.warning).length}', 'Failed today'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DataCard(
      title: 'Failed jobs, last 7 days',
      data: failedData,
      serviceId: s.id,
      builder: (context, ref, tasks) => ItemList(
        empty: 'None. Every job finished fine.',
        rows: [
          for (final t in tasks)
            ItemRow(
              leading: Icon(
                t.warning ? Icons.warning_amber : Icons.error_outline,
                size: 18,
                color: t.warning ? context.lab.warn : context.lab.down,
              ),
              title: t.title,
              subtitle: '${formatAgo(t.when)}\n${t.status}',
            ),
        ],
      ),
    ),
    DataCard(
      title: 'Datastores',
      data: storesData,
      serviceId: s.id,
      builder: (context, ref, stores) => ItemList(
        empty: 'No datastores this token may see. Give it the Audit role.',
        rows: [
          for (final d in stores)
            ItemRow(
              title: d.name,
              subtitle: d.error != null
                  ? null
                  : [
                      '${formatBytes(d.used)} of ${formatBytes(d.total)}',
                      if (d.full != null) 'full around ${formatDay(d.full!)}',
                    ].join(' · '),
              trailing: d.error == null
                  ? null
                  : const StatusPill(Health.down, label: 'Error'),
              below: d.error != null
                  ? ErrorText(d.error!)
                  : UsageBar('Used', d.fraction),
            ),
        ],
      ),
    ),
    DataCard(
      title: 'Last backups',
      data: backupsData,
      serviceId: s.id,
      builder: (context, ref, backups) => ItemList(
        empty: 'No backups yet.',
        rows: [
          for (final b in backups)
            ItemRow(
              title: b.title,
              subtitle:
                  '${b.where} · ${b.count} ${b.count == 1 ? 'backup' : 'backups'}',
              trailing: Text(formatAgo(b.last), style: context.labText.caption),
            ),
        ],
      ),
    ),
  ];
}
