import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class OpnGateway {
  const OpnGateway({
    required this.name,
    required this.address,
    required this.status,
    required this.label,
    this.loss = '',
    this.delay = '',
  });
  final String name, address;

  /// none (online), delay, loss, delay+loss, down, force_down.
  final String status;

  /// The status in words, in the firewall's language.
  final String label;

  /// As the firewall writes them: "0.0 %", "8.1 ms"; empty when it doesn't
  /// monitor the gateway.
  final String loss, delay;

  Health get health => switch (status) {
    'none' => Health.healthy,
    'down' || 'force_down' => Health.down,
    'delay' || 'loss' || 'delay+loss' => Health.degraded,
    _ => Health.unknown,
  };
}

class OpnService {
  const OpnService({
    required this.id,
    required this.name,
    required this.running,
  });

  /// `name` or `name/instance`, as the restart address takes it.
  final String id, name;
  final bool running;
}

class OpnFirmware {
  const OpnFirmware({
    required this.status,
    required this.message,
    this.version = '',
    this.reboot = false,
  });

  /// update, upgrade, none or error.
  final String status, message, version;
  final bool reboot;

  bool get available => status == 'update' || status == 'upgrade';
}

/// OPNsense's API with a user's key and secret.
class OpnsenseClient {
  OpnsenseClient(this.api);
  final ServiceApi api;

  Future<List<OpnGateway>> gateways() async => [
    for (final g in (await api.get(
      '/api/routes/gateway/status',
    )).asMap.list('items').map((g) => g.asMap))
      OpnGateway(
        name: g.str('name'),
        // "~" stands for nothing to show.
        address: _some(g.str('address')),
        status: g.str('status'),
        label: g.str('status_translated', g.str('status')),
        loss: _some(g.str('loss')),
        delay: _some(g.str('delay')),
      ),
  ];

  static String _some(String s) => s == '~' ? '' : s;

  Future<List<OpnService>> services() async {
    final out = [
      for (final s in (await api.get(
        '/api/core/service/search',
      )).asMap.list('rows').map((s) => s.asMap))
        OpnService(
          id: s.str('id'),
          name: s.str('description', s.str('name')),
          running: s.integer('running') == 1,
        ),
    ];
    // Stopped ones first: those are what someone looks for.
    return [...out.where((s) => !s.running), ...out.where((s) => s.running)];
  }

  /// What the firewall found when it last looked for updates.
  Future<OpnFirmware> firmware() async {
    final f = (await api.get('/api/core/firmware/status')).asMap;
    return OpnFirmware(
      status: f.str('status'),
      message: f.str('status_msg'),
      version: f.obj('product').str('product_version'),
      reboot: f.str('status_reboot') == '1',
    );
  }

  Future<void> restart(OpnService s) async {
    final r = (await api.post(
      '/api/core/service/restart/'
      '${s.id.split('/').map(Uri.encodeComponent).join('/')}',
      body: const <String, Object?>{},
    )).asMap;
    if (r.str('result') != 'ok') {
      throw ApiException(200, 'OPNsense couldn\'t restart ${s.name}');
    }
  }
}

/// OPNsense: internet gateways, services with restart, and updates.
class OpnsenseIntegration extends Integration {
  OpnsenseIntegration();

  @override
  String get id => 'opnsense';

  late final gatewaysData = serviceData(
    (api) => OpnsenseClient(api).gateways(),
    poll: const Duration(seconds: 15),
  );
  late final servicesData = serviceData(
    (api) => OpnsenseClient(api).services(),
    poll: const Duration(seconds: 60),
  );
  late final firmwareData = serviceData(
    (api) => OpnsenseClient(api).firmware(),
    poll: const Duration(minutes: 30),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = OpnsenseClient(api);
    final gateways = await c.gateways();
    // Each part has a permission of its own; leave out what's not allowed.
    Future<T?> part<T>(Future<T> f) async {
      try {
        return await f;
      } on ApiException catch (e) {
        if (e.unauthorized) return null;
        rethrow;
      }
    }

    final services = await part(c.services());
    final up = gateways.where((g) => g.health != Health.down).length;
    return [
      Metric('$up/${gateways.length}', 'Gateways up'),
      if (gateways.where((g) => g.delay.isNotEmpty).firstOrNull case final g?)
        Metric(g.delay, 'Delay'),
      if (services != null)
        Metric('${services.where((s) => !s.running).length}', 'Stopped'),
    ];
  }

  Future<void> _restart(
    BuildContext context,
    WidgetRef ref,
    String id,
    OpnService s,
  ) async {
    final ok = await confirm(
      context,
      title: 'Restart ${s.name}?',
      body: 'Whatever uses it is interrupted for a moment. Restarting a VPN or web service can cut off this device too.',
      action: 'Restart',
    );
    if (!ok || !context.mounted) return;
    await runAction(
      context,
      ref,
      id,
      (api) => OpnsenseClient(api).restart(s),
      done: 'Restarted ${s.name}',
    );
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DataCard(
      title: 'Internet and gateways',
      data: gatewaysData,
      serviceId: s.id,
      builder: (context, ref, gateways) => ItemList(
        empty: 'No gateways set up.',
        rows: [
          for (final g in gateways)
            ItemRow(
              title: g.name,
              subtitle: [
                if (g.address.isNotEmpty) g.address,
                if (g.delay.isNotEmpty) 'Delay ${g.delay}',
                if (g.loss.isNotEmpty) 'Loss ${g.loss}',
              ].join(' · '),
              trailing: StatusPill(g.health, label: g.label),
            ),
        ],
      ),
    ),
    DataCard(
      title: 'Firmware',
      data: firmwareData,
      serviceId: s.id,
      builder: (context, ref, f) => ItemRow(
        leading: Icon(
          f.available
              ? Icons.system_update_alt
              : f.status == 'error'
              ? Icons.error_outline
              : Icons.check_circle_outline,
          size: 18,
          color: f.available
              ? context.lab.warn
              : f.status == 'error'
              ? context.lab.down
              : context.lab.inkMuted,
        ),
        title: f.version.isEmpty ? 'OPNsense' : 'OPNsense ${f.version}',
        subtitle: f.message,
      ),
    ),
    DataCard(
      title: 'Services',
      data: servicesData,
      serviceId: s.id,
      builder: (context, ref, services) => ItemList(
        empty: 'No services listed.',
        rows: [
          for (final x in services)
            ItemRow(
              title: x.name,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StatusPill(
                    x.running ? Health.healthy : Health.down,
                    label: x.running ? 'Running' : 'Stopped',
                  ),
                  IconButton(
                    key: ValueKey('opn-restart-${x.id}'),
                    tooltip: 'Restart',
                    icon: const Icon(Icons.restart_alt),
                    onPressed: () => _restart(context, ref, s.id, x),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  ];
}
