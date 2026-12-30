import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class TailscaleDevice {
  const TailscaleDevice({
    required this.name,
    required this.os,
    required this.online,
    this.address = '',
    this.lastSeen,
    this.expires,
    this.updateAvailable = false,
    this.authorized = true,
    this.shared = false,
  });
  final String name, os, address;
  final bool online, updateAvailable, authorized;

  /// Shared into this tailnet from someone else's.
  final bool shared;
  final DateTime? lastSeen;

  /// When its key runs out; null when that is switched off.
  final DateTime? expires;

  bool get expired => expires != null && expires!.isBefore(DateTime.now());
  bool get expiresSoon =>
      expires != null &&
      !expired &&
      expires!.isBefore(DateTime.now().add(const Duration(days: 14)));
}

/// Tailscale's API with an OAuth client that may only read devices. The
/// client ID and secret are exchanged for a token that lasts an hour.
class TailscaleClient {
  TailscaleClient(this.api) {
    api.relogin ??= (api) async {
      await TailscaleClient(api).login();
      return true;
    };
  }
  final ServiceApi api;

  static const _header = 'header:Authorization';

  Future<void> login() async {
    api.session.remove(_header);
    final r = await api.send(
      'POST',
      '/api/v2/oauth/token',
      text: Uri(
        queryParameters: {
          'client_id': api.username ?? '',
          'client_secret': api.secret ?? '',
        },
      ).query,
      contentType: 'application/x-www-form-urlencoded',
    );
    if (r.status == 400 || r.status == 401) {
      throw const ApiException(
        401,
        'Tailscale rejected the OAuth client. Check its ID and secret.',
      );
    }
    final token = ServiceApi.decode(ServiceApi.check(r)).asMap
        .str('access_token');
    if (token.isEmpty) {
      throw const ApiException(401, 'Tailscale gave no access token');
    }
    api.session[_header] = 'Bearer $token';
  }

  Future<List<TailscaleDevice>> devices() async {
    if (!api.session.containsKey(_header)) await login();
    final out = [
      for (final d in (await api.get(
        '/api/v2/tailnet/-/devices',
      )).asMap.list('devices').map((d) => d.asMap))
        TailscaleDevice(
          // "nas.tail1234.ts.net": the first part is what people call it.
          name: d.str('name', d.str('hostname')).split('.').first,
          os: d.str('os'),
          online: d.boolean('connectedToControl'),
          address: '${d.list('addresses').firstOrNull ?? ''}',
          lastSeen: d.date('lastSeen'),
          expires: d.boolean('keyExpiryDisabled') ? null : d.date('expires'),
          updateAvailable: d.boolean('updateAvailable'),
          authorized: d.boolean('authorized', true),
          shared: d.boolean('isExternal'),
        ),
    ];
    return out..sort(
      (a, b) => a.online == b.online
          ? a.name.compareTo(b.name)
          : a.online
          ? -1
          : 1,
    );
  }
}

/// Tailscale: every device, when it was last seen, and keys running out.
class TailscaleIntegration extends Integration {
  TailscaleIntegration();

  @override
  String get id => 'tailscale';

  late final devicesData = serviceData(
    (api) => TailscaleClient(api).devices(),
    poll: const Duration(seconds: 60),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final d = await TailscaleClient(api).devices();
    return [
      Metric('${d.where((x) => x.online).length}/${d.length}', 'Online'),
      Metric(
        '${d.where((x) => x.expired || x.expiresSoon).length}',
        'Keys expiring',
      ),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DataCard(
      title: 'Keys running out',
      data: devicesData,
      serviceId: s.id,
      hideWhen: (d) => !d.any((x) => x.expired || x.expiresSoon),
      builder: (context, ref, devices) => ItemList(
        empty: '',
        rows: [
          for (final d in devices)
            if (d.expired || d.expiresSoon)
              ItemRow(
                leading: Icon(
                  Icons.key_off_outlined,
                  size: 18,
                  color: d.expired ? context.lab.down : context.lab.warn,
                ),
                title: d.name,
                subtitle: d.expired
                    ? 'Expired. Sign in again on that device.'
                    : 'Expires ${formatDay(d.expires!)}',
              ),
        ],
      ),
    ),
    DataCard(
      title: 'Devices',
      data: devicesData,
      serviceId: s.id,
      builder: (context, ref, devices) => ItemList(
        empty: 'No devices in this tailnet.',
        rows: [
          for (final d in devices)
            ItemRow(
              title: d.name,
              subtitle: [
                [
                  if (d.os.isNotEmpty) d.os,
                  if (d.address.isNotEmpty) d.address,
                  if (d.shared) 'shared with you',
                ].join(' · '),
                [
                  if (!d.online && d.lastSeen != null)
                    'Last seen ${formatAgo(d.lastSeen!)}',
                  if (d.updateAvailable) 'update available',
                  if (!d.authorized) 'waiting for approval',
                ].join(' · '),
              ].where((l) => l.isNotEmpty).join('\n'),
              trailing: StatusPill(
                d.online ? Health.healthy : Health.unknown,
                label: d.online ? 'Online' : 'Offline',
              ),
            ),
        ],
      ),
    ),
  ];
}
