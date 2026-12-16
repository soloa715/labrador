import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../blocker_ui.dart';
import '../integration.dart';

/// AdGuard Home's control API, with the web UI's user name and password
/// as HTTP Basic auth.
class AdGuardClient {
  AdGuardClient(this.api);
  final ServiceApi api;

  Future<BlockerState> state() async {
    final (status, stats) = await both(
      api.get('/control/status'),
      api.get('/control/stats'),
    );
    final s = status.asMap;
    final st = stats.asMap;
    final left = s.integer('protection_disabled_duration');
    return BlockerState(
      blocking: s.boolean('protection_enabled'),
      resumesIn: left > 0 ? Duration(milliseconds: left) : null,
      queries: st.integer('num_dns_queries'),
      blocked:
          st.integer('num_blocked_filtering') +
          st.integer('num_replaced_safebrowsing') +
          st.integer('num_replaced_parental'),
      clients: st.list('top_clients').length,
      topBlocked: [
        for (final d in st.list('top_blocked_domains').take(5))
          for (final e in d.asMap.entries)
            (e.key, (e.value as num?)?.toInt() ?? 0),
      ],
    );
  }

  Future<void> setBlocking(bool on, {Duration? pauseFor}) => api.post(
    '/control/protection',
    body: {
      'enabled': on,
      if (!on && pauseFor != null) 'duration': pauseFor.inMilliseconds,
    },
  );
}

class AdGuardIntegration extends Integration implements AdBlocker {
  AdGuardIntegration();

  @override
  String get id => 'adguard-home';

  late final data = serviceData(
    (api) => AdGuardClient(api).state(),
    poll: const Duration(seconds: 30),
  );

  @override
  Future<BlockerState> blocker(ServiceApi api) => AdGuardClient(api).state();

  @override
  Future<void> setBlocking(ServiceApi api, bool on, {Duration? pauseFor}) =>
      AdGuardClient(api).setBlocking(on, pauseFor: pauseFor);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async =>
      blockerMetrics(await blocker(api));

  @override
  List<Widget> sections(ServiceInstance s) => [
    BlockerCard(blocker: this, data: data, service: s),
  ];
}
