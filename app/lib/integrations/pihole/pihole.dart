import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../blocker_ui.dart';
import '../integration.dart';

/// Pi-hole 6's REST API. With a password set, signs in at /api/auth for a
/// session id sent as X-FTL-SID; through a Labrador server the server
/// puts the password in that sign-in.
class PiholeClient {
  PiholeClient(this.api) {
    api.relogin ??= (api) async {
      await PiholeClient(api).login();
      return true;
    };
  }
  final ServiceApi api;

  Future<void> login() async {
    api.session.remove('header:X-FTL-SID');
    final r = await api.send(
      'POST',
      '/api/auth',
      text: jsonEncode({'password': api.secret ?? ''}),
      contentType: 'application/json',
    );
    final s = ServiceApi.decode(ServiceApi.check(r)).asMap.obj('session');
    if (!s.boolean('valid')) {
      throw ApiException(401, 'Pi-hole rejected the password');
    }
    final sid = s.strOrNull('sid');
    // No sid: Pi-hole has no password and needs no session.
    if (sid != null) api.session['header:X-FTL-SID'] = sid;
  }

  Future<BlockerState> state() async {
    final (summary, blocking, top) = await all3(
      api.get('/api/stats/summary'),
      api.get('/api/dns/blocking'),
      api.get('/api/stats/top_domains', query: {'blocked': true, 'count': 5}),
    );
    final q = summary.asMap.obj('queries');
    final b = blocking.asMap;
    final timer = b['timer'];
    return BlockerState(
      blocking: b.str('blocking') == 'enabled',
      resumesIn: timer is num
          ? Duration(milliseconds: (timer * 1000).round())
          : null,
      queries: q.integer('total'),
      blocked: q.integer('blocked'),
      listed: summary.asMap.obj('gravity').integer('domains_being_blocked'),
      clients: summary.asMap.obj('clients').integer('active'),
      topBlocked: [
        for (final d in top.asMap.list('domains'))
          (d.asMap.str('domain'), d.asMap.integer('count')),
      ],
    );
  }

  Future<void> setBlocking(bool on, {Duration? pauseFor}) => api.post(
    '/api/dns/blocking',
    body: {
      'blocking': on,
      'timer': on || pauseFor == null ? null : pauseFor.inSeconds,
    },
  );
}

class PiholeIntegration extends Integration implements AdBlocker {
  PiholeIntegration();

  @override
  String get id => 'pihole';

  late final data = serviceData(
    (api) => PiholeClient(api).state(),
    poll: const Duration(seconds: 30),
  );

  @override
  Future<BlockerState> blocker(ServiceApi api) => PiholeClient(api).state();

  @override
  Future<void> setBlocking(ServiceApi api, bool on, {Duration? pauseFor}) =>
      PiholeClient(api).setBlocking(on, pauseFor: pauseFor);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async =>
      blockerMetrics(await blocker(api));

  @override
  List<Widget> sections(ServiceInstance s) => [
    BlockerCard(blocker: this, data: data, service: s),
  ];
}
