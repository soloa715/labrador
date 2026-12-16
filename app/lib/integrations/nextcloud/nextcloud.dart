import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class NextcloudInfo {
  const NextcloudInfo({
    this.version,
    this.maintenance = false,
    this.users,
    this.files,
    this.active5m,
    this.active24h,
    this.freeSpace,
    this.quotaUsed,
    this.quotaTotal,
    this.appUpdates,
  });
  final String? version;
  final bool maintenance;

  /// Server-wide numbers; null without an admin's app password.
  final int? users, files, active5m, active24h, freeSpace, appUpdates;

  /// This account's own storage.
  final int? quotaUsed, quotaTotal;
}

/// Nextcloud's status.php and OCS API, with a user name and app password
/// (Personal settings > Security > Devices & sessions).
class NextcloudClient {
  NextcloudClient(this.api);
  final ServiceApi api;

  static const _ocs = {'OCS-APIRequest': 'true'};

  Future<Map<String, Object?>> _ocsGet(String path) async {
    final r = ServiceApi.check(
      await api.send(
        'GET',
        path,
        query: {'format': 'json'},
        extraHeaders: _ocs,
      ),
    );
    return ServiceApi.decode(r).asMap.obj('ocs').obj('data');
  }

  Future<NextcloudInfo> info() async {
    final status = (await api.get('/status.php')).asMap;
    final me = await _ocsGet('/ocs/v2.php/cloud/user');
    Map<String, Object?> s = const {};
    try {
      s = await _ocsGet('/ocs/v2.php/apps/serverinfo/api/v1/info');
    } on ApiException catch (e) {
      // Server info is for admins (or the serverinfo app is off).
      if (!e.unauthorized && e.status != 404) rethrow;
    }
    final nc = s.obj('nextcloud');
    final active = s.obj('activeUsers');
    final quota = me.obj('quota');
    int? opt(Map<String, Object?> m, String k) =>
        m[k] == null ? null : m.integer(k);
    final total = quota.integer('total');
    return NextcloudInfo(
      version: status.strOrNull('versionstring'),
      maintenance: status.boolean('maintenance'),
      users: opt(nc.obj('storage'), 'num_users'),
      files: opt(nc.obj('storage'), 'num_files'),
      active5m: opt(active, 'last5minutes'),
      active24h: opt(active, 'last24hours'),
      freeSpace: opt(nc.obj('system'), 'freespace'),
      appUpdates: nc.obj('system').obj('apps').integer('num_updates_available'),
      quotaUsed: opt(quota, 'used'),
      // Negative totals mean "unlimited".
      quotaTotal: total > 0 ? total : null,
    );
  }
}

/// Nextcloud: version and maintenance mode, users, files, free space and
/// this account's quota.
class NextcloudIntegration extends Integration {
  NextcloudIntegration();

  @override
  String get id => 'nextcloud';

  late final data = serviceData(
    (api) => NextcloudClient(api).info(),
    poll: const Duration(minutes: 2),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final i = await NextcloudClient(api).info();
    return [
      if (i.maintenance) const Metric('On', 'Maintenance'),
      if (i.active5m != null) Metric('${i.active5m}', 'Active now'),
      if (i.files != null) Metric(_n(i.files!), 'Files'),
      if (i.freeSpace != null) Metric(formatBytes(i.freeSpace!), 'Free'),
      if (i.freeSpace == null && i.quotaUsed != null)
        Metric(formatBytes(i.quotaUsed!), 'Used'),
    ];
  }

  static String _n(int n) =>
      n >= 10000 ? '${(n / 1000).toStringAsFixed(n >= 100000 ? 0 : 1)}k' : '$n';

  @override
  List<Widget> sections(ServiceInstance s) => [
    _Overview(p: this, serviceId: s.id),
  ];
}

class _Overview extends ConsumerWidget {
  const _Overview({required this.p, required this.serviceId});
  final NextcloudIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard<NextcloudInfo>(
    title: 'Overview',
    value: ref.watch(p.data(serviceId)),
    builder: (context, i) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (i.maintenance)
          Padding(
            padding: const EdgeInsets.only(bottom: LabSpace.s3),
            child: Text(
              'Maintenance mode is on: people can’t use Nextcloud until it’s turned off (occ maintenance:mode --off).',
              style: context.labText.body.copyWith(color: context.lab.warn),
            ),
          ),
        StatRow([
          if (i.users != null) Metric('${i.users}', 'Users'),
          if (i.active5m != null) Metric('${i.active5m}', 'Active now'),
          if (i.active24h != null) Metric('${i.active24h}', 'Today'),
          if (i.files != null) Metric('${i.files}', 'Files'),
          if (i.freeSpace != null)
            Metric(formatBytes(i.freeSpace!), 'Free space'),
        ]),
        if (i.quotaUsed != null) ...[
          const SizedBox(height: LabSpace.s4),
          Text(
            i.quotaTotal == null
                ? 'You use ${formatBytes(i.quotaUsed!)}'
                : 'You use ${formatBytes(i.quotaUsed!)} of ${formatBytes(i.quotaTotal!)}',
            style: context.labText.body,
          ),
          if (i.quotaTotal != null) ...[
            const SizedBox(height: LabSpace.s2),
            ThinProgress(i.quotaUsed! / i.quotaTotal!),
          ],
        ],
        if ((i.appUpdates ?? 0) > 0) ...[
          const SizedBox(height: LabSpace.s3),
          Text(
            '${i.appUpdates} app ${i.appUpdates == 1 ? 'update' : 'updates'} available',
            style: context.labText.caption,
          ),
        ],
        if (i.users == null) ...[
          const SizedBox(height: LabSpace.s3),
          const EmptyNote('Server-wide numbers need an admin’s app password.'),
        ],
      ],
    ),
  );
}
