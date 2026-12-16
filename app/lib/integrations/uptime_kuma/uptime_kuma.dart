import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

enum MonitorState { up, down, pending, maintenance }

class Monitor {
  const Monitor({
    required this.name,
    required this.state,
    this.type,
    this.target,
    this.responseMs,
    this.certDays,
  });
  final String name;
  final MonitorState state;
  final String? type;

  /// URL or host:port it checks.
  final String? target;
  final int? responseMs;
  final int? certDays;
}

/// Reads Uptime Kuma's Prometheus /metrics, signed in with an API key
/// (Settings > API Keys) as the Basic-auth password.
class UptimeKumaClient {
  UptimeKumaClient(this.api);
  final ServiceApi api;

  Future<List<Monitor>> monitors() async {
    final r = ServiceApi.check(await api.send('GET', '/metrics'));
    return parseKumaMetrics(r.body);
  }
}

final _line = RegExp(r'^(\w+)\{(.*)\}\s+(\S+)');
final _label = RegExp(r'(\w+)="((?:[^"\\]|\\.)*)"');

/// Monitors from Prometheus text: monitor_status, monitor_response_time
/// and monitor_cert_days_remaining, keyed by monitor_name.
List<Monitor> parseKumaMetrics(String text) {
  final status = <String, (int, Map<String, String>)>{};
  final ms = <String, int>{};
  final cert = <String, int>{};
  for (final raw in text.split('\n')) {
    final m = _line.firstMatch(raw.trim());
    if (m == null) continue;
    final labels = {
      for (final l in _label.allMatches(m[2]!))
        l[1]!: l[2]!.replaceAll(r'\"', '"'),
    };
    final name = labels['monitor_name'];
    final v = double.tryParse(m[3]!);
    if (name == null || v == null) continue;
    switch (m[1]) {
      case 'monitor_status':
        status[name] = (v.toInt(), labels);
      case 'monitor_response_time':
        ms[name] = v.round();
      case 'monitor_cert_days_remaining':
        cert[name] = v.round();
    }
  }
  String? target(Map<String, String> l) {
    final url = l['monitor_url'];
    if (url != null && url.isNotEmpty && url != 'null' && url != 'https://') {
      return url;
    }
    final h = l['monitor_hostname'];
    if (h == null || h.isEmpty || h == 'null') return null;
    final p = l['monitor_port'];
    return p == null || p.isEmpty || p == 'null' ? h : '$h:$p';
  }

  return [
    for (final e in status.entries)
      Monitor(
        name: e.key,
        state: switch (e.value.$1) {
          1 => MonitorState.up,
          0 => MonitorState.down,
          3 => MonitorState.maintenance,
          _ => MonitorState.pending,
        },
        type: e.value.$2['monitor_type'],
        target: target(e.value.$2),
        responseMs: ms[e.key],
        certDays: cert[e.key],
      ),
  ]..sort(
    (a, b) => a.state == b.state
        ? a.name.compareTo(b.name)
        // Down first, then pending and maintenance, then up.
        : _rank(a.state).compareTo(_rank(b.state)),
  );
}

int _rank(MonitorState s) => switch (s) {
  MonitorState.down => 0,
  MonitorState.pending => 1,
  MonitorState.maintenance => 2,
  MonitorState.up => 3,
};

/// Uptime Kuma: every monitor's state, response time and certificate.
class UptimeKumaIntegration extends Integration {
  UptimeKumaIntegration();

  @override
  String get id => 'uptime-kuma';

  late final data = serviceData(
    (api) => UptimeKumaClient(api).monitors(),
    poll: const Duration(seconds: 30),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final list = await UptimeKumaClient(api).monitors();
    int n(MonitorState s) => list.where((m) => m.state == s).length;
    return [
      Metric('${n(MonitorState.down)}', 'Down'),
      Metric('${n(MonitorState.up)}', 'Up'),
      if (n(MonitorState.pending) > 0)
        Metric('${n(MonitorState.pending)}', 'Pending'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    _Monitors(p: this, serviceId: s.id),
  ];
}

class _Monitors extends ConsumerWidget {
  const _Monitors({required this.p, required this.serviceId});
  final UptimeKumaIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard<List<Monitor>>(
    title: 'Monitors',
    value: ref.watch(p.data(serviceId)),
    builder: (context, list) => list.isEmpty
        ? const EmptyNote('No monitors yet. Add them in Uptime Kuma.')
        : Column(
            children: [
              for (final m in list)
                ItemRow(
                  title: m.name,
                  subtitle: [
                    ?m.target,
                    if (m.responseMs != null && m.responseMs! >= 0)
                      '${m.responseMs} ms',
                    if (m.certDays != null && m.certDays! >= 0)
                      'Certificate: ${m.certDays} days left',
                  ].join(' · '),
                  trailing: StatusPill(
                    switch (m.state) {
                      MonitorState.up => Health.healthy,
                      MonitorState.down => Health.down,
                      _ => Health.degraded,
                    },
                    label: switch (m.state) {
                      MonitorState.up => 'Up',
                      MonitorState.down => 'Down',
                      MonitorState.pending => 'Pending',
                      MonitorState.maintenance => 'Maintenance',
                    },
                  ),
                ),
            ],
          ),
  );
}
