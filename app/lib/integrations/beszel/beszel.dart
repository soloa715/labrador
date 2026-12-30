import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class BeszelSystem {
  const BeszelSystem({
    required this.id,
    required this.name,
    required this.status,
    this.cpu = 0,
    this.memory = 0,
    this.disk = 0,
    this.uptime,
    this.temperature,
    this.failedServices = 0,
  });
  final String id, name;

  /// up, down, paused or pending.
  final String status;

  /// Percent, 0 to 100.
  final double cpu, memory, disk;
  final Duration? uptime;
  final double? temperature;
  final int failedServices;
}

/// An alert the user set up in Beszel that is going off now, or one from
/// the history.
class BeszelAlert {
  const BeszelAlert({
    required this.name,
    required this.system,
    this.value,
    this.since,
    this.resolved,
  });
  final String name, system;
  final double? value;
  final DateTime? since, resolved;

  String get title => switch (name) {
    'Status' => 'Down',
    'CPU' || 'Memory' || 'Disk' || 'GPU' => '$name above ${_n(value)}%',
    'Temperature' => 'Temperature above ${_n(value)}°',
    _ => _Words.of(name),
  };

  static String _n(double? v) => v == null
      ? '?'
      : v == v.roundToDouble()
      ? '${v.round()}'
      : '$v';
}

/// `ContainerHealth` as "Container health".
abstract final class _Words {
  static String of(String s) => s.replaceAllMapped(
    RegExp('(?<=[a-z])[A-Z0-9]'),
    (m) => ' ${m[0]!.toLowerCase()}',
  );
}

/// Beszel's hub, a PocketBase app, with an API key from its settings.
class BeszelClient {
  BeszelClient(this.api);
  final ServiceApi api;

  Future<List<Map<String, Object?>>> _records(
    String collection, {
    String? filter,
    String? sort,
    int perPage = 200,
  }) async => [
    for (final r in (await api.get(
      '/api/collections/$collection/records',
      query: {'perPage': perPage, 'filter': filter, 'sort': sort},
    )).asMap.list('items'))
      r.asMap,
  ];

  Future<List<BeszelSystem>> systems() async => [
    for (final r in await _records('systems', sort: 'name'))
      () {
        final i = r.obj('info');
        final services = i.list('sv');
        return BeszelSystem(
          id: r.str('id'),
          name: r.str('name'),
          status: r.str('status'),
          cpu: i.number('cpu'),
          memory: i.number('mp'),
          disk: i.number('dp'),
          uptime: i.integer('u') > 0 ? Duration(seconds: i.integer('u')) : null,
          temperature: i['dt'] == null ? null : i.number('dt'),
          failedServices: services.length > 1 && services[1] is num
              ? (services[1]! as num).toInt()
              : 0,
        );
      }(),
  ];

  /// Alerts going off now, then the latest that are over. Beszel keeps
  /// alerts per user, so these are the key owner's.
  Future<({List<BeszelAlert> now, List<BeszelAlert> past})> alerts() async {
    final (systems, firing, history) = await all3(
      this.systems(),
      _records('alerts', filter: 'triggered = true'),
      _records('alerts_history', sort: '-created', perPage: 10),
    );
    final names = {for (final s in systems) s.id: s.name};
    BeszelAlert read(Map<String, Object?> a, {DateTime? since}) => BeszelAlert(
      name: a.str('name'),
      system: names[a.str('system')] ?? 'A removed system',
      value: a['value'] == null ? null : a.number('value'),
      since: since,
      resolved: a.str('resolved').isEmpty ? null : a.date('resolved'),
    );
    return (
      now: [for (final a in firing) read(a, since: a.date('updated'))],
      past: [
        for (final a in history)
          if (a.str('resolved').isNotEmpty) read(a, since: a.date('created')),
      ],
    );
  }
}

/// Beszel: every system's CPU, memory and disk, and alerts.
class BeszelIntegration extends Integration {
  BeszelIntegration();

  @override
  String get id => 'beszel';

  late final systemsData = serviceData(
    (api) => BeszelClient(api).systems(),
    poll: const Duration(seconds: 30),
  );
  late final alertsData = serviceData(
    (api) => BeszelClient(api).alerts(),
    poll: const Duration(seconds: 30),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = BeszelClient(api);
    final (systems, alerts) = await both(c.systems(), c.alerts());
    final up = systems.where((s) => s.status == 'up').toList();
    return [
      Metric('${up.length}/${systems.length}', 'Systems up'),
      Metric('${alerts.now.length}', 'Alerts'),
      if (up.isNotEmpty)
        Metric(
          '${up.map((s) => s.disk).reduce((a, b) => a > b ? a : b).round()}%',
          'Fullest disk',
        ),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DataCard(
      title: 'Alerts',
      data: alertsData,
      serviceId: s.id,
      hideWhen: (a) => a.now.isEmpty && a.past.isEmpty,
      builder: (context, ref, a) => ItemList(
        empty: '',
        rows: [
          for (final x in a.now)
            ItemRow(
              leading: Icon(
                Icons.warning_amber,
                size: 18,
                color: context.lab.warn,
              ),
              title: '${x.system}: ${x.title}',
              subtitle: x.since == null
                  ? 'Now'
                  : 'Now, since ${formatAgo(x.since!)}',
            ),
          for (final x in a.past)
            ItemRow(
              leading: Icon(
                Icons.check_circle_outline,
                size: 18,
                color: context.lab.inkMuted,
              ),
              title: '${x.system}: ${x.title}',
              subtitle: 'Over, ${formatAgo(x.resolved!)}',
            ),
        ],
      ),
    ),
    DataCard(
      title: 'Systems',
      data: systemsData,
      serviceId: s.id,
      builder: (context, ref, systems) => ItemList(
        empty: 'No systems yet. Add one in Beszel.',
        rows: [
          for (final x in systems)
            ItemRow(
              key: ValueKey('beszel-${x.id}'),
              title: x.name,
              subtitle: x.status != 'up'
                  ? null
                  : [
                      if (x.uptime != null) 'Up ${formatDuration(x.uptime!)}',
                      if (x.temperature != null) '${x.temperature!.round()}°',
                      if (x.failedServices > 0)
                        '${x.failedServices} failed services',
                    ].join(' · '),
              trailing: StatusPill(switch (x.status) {
                'up' => Health.healthy,
                'down' => Health.down,
                _ => Health.unknown,
              }, label: x.status[0].toUpperCase() + x.status.substring(1)),
              below: x.status != 'up'
                  ? null
                  : Column(
                      children: [
                        UsageBar('CPU', x.cpu / 100),
                        UsageBar('Memory', x.memory / 100),
                        UsageBar('Disk', x.disk / 100),
                      ],
                    ),
            ),
        ],
      ),
    ),
  ];
}
