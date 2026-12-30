import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class UnifiDevice {
  const UnifiDevice({
    required this.id,
    required this.site,
    required this.name,
    required this.model,
    required this.state,
    this.accessPoint = false,
    this.updatable = false,
    this.uptime,
    this.cpu,
    this.memory,
    this.clients = 0,
  });
  final String id, site, name, model;

  /// ONLINE, OFFLINE, UPDATING, GETTING_READY, ISOLATED…
  final String state;
  final bool accessPoint, updatable;
  final Duration? uptime;

  /// Percent.
  final double? cpu, memory;

  /// Clients connected straight to it.
  final int clients;

  bool get online => state == 'ONLINE';

  String get stateText {
    final s = state.toLowerCase().replaceAll('_', ' ');
    return s.isEmpty ? 'Unknown' : s[0].toUpperCase() + s.substring(1);
  }
}

class UnifiNetworkState {
  const UnifiNetworkState(this.devices, this.clients);
  final List<UnifiDevice> devices;
  final int clients;
}

class UnifiClientDevice {
  const UnifiClientDevice(this.name, this.address, this.via, this.since);
  final String name, address, via;
  final DateTime? since;
}

/// UniFi Network's official API with an API key.
class UnifiClient {
  UnifiClient(this.api);
  final ServiceApi api;

  /// UniFi consoles keep the Network app under /proxy/network; one
  /// installed by hand answers at the root.
  static const _roots = ['/proxy/network/integration/v1', '/integration/v1'];

  Future<String> _root() async {
    final known = api.session['root'];
    if (known != null) return known;
    Object? error;
    for (final r in _roots) {
      try {
        if ((await api.get('$r/info')).asMap
            .containsKey('applicationVersion')) {
          return api.session['root'] = r;
        }
      } on ApiException catch (e) {
        if (e.status == 0) rethrow;
        // The address that knows the API but not the key says so.
        if (error is! ApiException || e.unauthorized) error = e;
      }
    }
    if (error is ApiException && error.unauthorized) throw error;
    throw const ApiException(
      404,
      'This UniFi Network has no API here. It needs a version with Settings > Integrations.',
    );
  }

  Future<List<Map<String, Object?>>> _all(String path) async {
    final root = await _root();
    final out = <Map<String, Object?>>[];
    // 200 is the most a page may hold; ten pages is plenty for a home.
    for (var page = 0; page < 10; page++) {
      final r = (await api.get(
        '$root$path',
        query: {'offset': out.length, 'limit': 200},
      )).asMap;
      final data = r.list('data');
      out.addAll(data.map((d) => d.asMap));
      if (data.isEmpty || out.length >= r.integer('totalCount')) break;
    }
    return out;
  }

  Future<UnifiNetworkState> network() async {
    final root = await _root();
    final devices = <UnifiDevice>[];
    var clients = 0;
    for (final s in await _all('/sites')) {
      final site = s.str('id');
      final (list, connected) = await both(
        _all('/sites/$site/devices'),
        _all('/sites/$site/clients'),
      );
      clients += connected.length;
      final per = <String, int>{};
      for (final c in connected) {
        final up = c.str('uplinkDeviceId');
        per[up] = (per[up] ?? 0) + 1;
      }
      for (var i = 0; i < list.length; i += 8) {
        devices.addAll(
          await Future.wait(
            list
                .skip(i)
                .take(8)
                .map((d) => _device(root, site, d, per[d.str('id')] ?? 0)),
          ),
        );
      }
    }
    devices.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return UnifiNetworkState(devices, clients);
  }

  Future<UnifiDevice> _device(
    String root,
    String site,
    Map<String, Object?> d,
    int clients,
  ) async {
    var stats = const <String, Object?>{};
    if (d.str('state') == 'ONLINE') {
      try {
        stats = (await api.get(
          '$root/sites/$site/devices/${d.str('id')}/statistics/latest',
        )).asMap;
      } on ApiException catch (e) {
        // Just adopted: no statistics yet.
        if (e.status == 0 || e.unauthorized) rethrow;
      }
    }
    final f = d['features'];
    return UnifiDevice(
      id: d.str('id'),
      site: site,
      name: d.str('name', d.str('model')),
      model: d.str('model'),
      state: d.str('state'),
      accessPoint: f is List
          ? f.contains('accessPoint')
          : f.asMap['accessPoint'] != null,
      updatable: d.boolean('firmwareUpdatable'),
      uptime: stats['uptimeSec'] == null
          ? null
          : Duration(seconds: stats.integer('uptimeSec')),
      cpu: stats['cpuUtilizationPct'] == null
          ? null
          : stats.number('cpuUtilizationPct'),
      memory: stats['memoryUtilizationPct'] == null
          ? null
          : stats.number('memoryUtilizationPct'),
      clients: clients,
    );
  }

  /// Everything connected now, latest first.
  Future<List<UnifiClientDevice>> clients() async {
    final out = <UnifiClientDevice>[];
    for (final s in await _all('/sites')) {
      final site = s.str('id');
      final (list, devices) = await both(
        _all('/sites/$site/clients'),
        _all('/sites/$site/devices'),
      );
      final names = {for (final d in devices) d.str('id'): d.str('name')};
      for (final c in list) {
        final address = c.str('ipAddress');
        out.add(
          UnifiClientDevice(
            c.str('name').isEmpty
                ? (address.isEmpty ? 'Unnamed' : address)
                : c.str('name'),
            address,
            names[c.str('uplinkDeviceId')] ?? '',
            c.date('connectedAt'),
          ),
        );
      }
    }
    final old = DateTime.fromMillisecondsSinceEpoch(0);
    return out..sort((a, b) => (b.since ?? old).compareTo(a.since ?? old));
  }

  Future<void> restart(UnifiDevice d) async => api.post(
    '${await _root()}/sites/${d.site}/devices/${d.id}/actions',
    body: {'action': 'RESTART'},
  );
}

/// UniFi Network: access points, switches and gateways with restart, and
/// who is connected.
class UnifiIntegration extends Integration {
  UnifiIntegration();

  @override
  String get id => 'unifi';

  late final networkData = serviceData(
    (api) => UnifiClient(api).network(),
    poll: const Duration(seconds: 30),
  );
  late final clientsData = serviceData(
    (api) => UnifiClient(api).clients(),
    poll: const Duration(seconds: 60),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final n = await UnifiClient(api).network();
    final aps = n.devices.where((d) => d.accessPoint);
    final down = n.devices.where((d) => !d.online).length;
    return [
      Metric('${n.clients}', 'Clients'),
      Metric('${aps.where((d) => d.online).length}/${aps.length}', 'APs up'),
      if (down > 0) Metric('$down', 'Not online'),
    ];
  }

  Future<void> _restart(
    BuildContext context,
    WidgetRef ref,
    String id,
    UnifiDevice d,
  ) async {
    final ok = await confirm(
      context,
      title: 'Restart ${d.name}?',
      body: d.clients == 0
          ? 'It is offline for a few minutes while it starts again.'
          : 'It is offline for a few minutes, and ${d.clients} ${d.clients == 1 ? 'client loses its' : 'clients lose their'} connection. This device may be one of them.',
      action: 'Restart',
    );
    if (!ok || !context.mounted) return;
    await runAction(
      context,
      ref,
      id,
      (api) => UnifiClient(api).restart(d),
      done: 'Restarting ${d.name}',
    );
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DataCard(
      title: 'Devices',
      data: networkData,
      serviceId: s.id,
      builder: (context, ref, n) => ItemList(
        empty: 'No UniFi devices adopted yet.',
        rows: [
          for (final d in n.devices)
            ItemRow(
              leading: Icon(
                d.accessPoint ? Icons.wifi : Icons.lan_outlined,
                size: 18,
                color: context.lab.inkMuted,
              ),
              title: d.name,
              subtitle: [
                [
                  if (d.model != d.name) d.model,
                  '${d.clients} ${d.clients == 1 ? 'client' : 'clients'}',
                  if (d.updatable) 'update available',
                ].join(' · '),
                [
                  if (d.uptime != null) 'Up ${formatDuration(d.uptime!)}',
                  if (d.cpu != null) 'CPU ${d.cpu!.round()}%',
                  if (d.memory != null) 'memory ${d.memory!.round()}%',
                ].join(' · '),
              ].where((l) => l.isNotEmpty).join('\n'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StatusPill(switch (d.state) {
                    'ONLINE' => Health.healthy,
                    'OFFLINE' => Health.down,
                    _ => Health.degraded,
                  }, label: d.stateText),
                  if (d.online)
                    IconButton(
                      key: ValueKey('unifi-restart-${d.id}'),
                      tooltip: 'Restart',
                      icon: const Icon(Icons.restart_alt),
                      onPressed: () => _restart(context, ref, s.id, d),
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
    DataCard(
      title: 'Clients',
      data: clientsData,
      serviceId: s.id,
      builder: (context, ref, clients) => ItemList(
        empty: 'Nobody is connected.',
        rows: [
          for (final c in clients.take(50))
            ItemRow(
              title: c.name,
              subtitle: [
                if (c.address.isNotEmpty && c.address != c.name) c.address,
                if (c.via.isNotEmpty) 'on ${c.via}',
              ].join(' · '),
              trailing: c.since == null
                  ? null
                  : Text(formatAgo(c.since!), style: context.labText.caption),
            ),
          if (clients.length > 50)
            EmptyNote('and ${clients.length - 50} more in UniFi'),
        ],
      ),
    ),
  ];
}
