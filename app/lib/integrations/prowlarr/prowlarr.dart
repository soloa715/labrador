import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../arr/arr_client.dart';
import '../arr/arr_integration.dart' show HealthIssuesCard;
import '../integration.dart';
import '../ui.dart';

class Indexer {
  const Indexer({
    required this.id,
    required this.name,
    required this.enabled,
    required this.protocol,
    this.privacy,
    this.disabledUntil,
    this.failure,
    this.queries = 0,
    this.grabs = 0,
    this.failedQueries = 0,
    this.responseMs,
  });
  final int id;
  final String name;
  final bool enabled;

  /// torrent or usenet.
  final String protocol;
  final String? privacy;

  /// Prowlarr backs off from a failing indexer until this time.
  final DateTime? disabledUntil;
  final DateTime? failure;
  final int queries, grabs, failedQueries;
  final int? responseMs;

  bool get failing =>
      disabledUntil != null && disabledUntil!.isAfter(DateTime.now());
}

class Release {
  const Release({
    required this.guid,
    required this.indexerId,
    required this.title,
    required this.indexer,
    this.size = 0,
    this.seeders,
    this.grabs,
    this.ageHours,
    this.protocol = '',
  });
  final String guid;
  final int indexerId;
  final String title;
  final String indexer;
  final int size;
  final int? seeders;
  final int? grabs;
  final double? ageHours;
  final String protocol;
}

class ProwlarrClient extends ArrClient {
  ProwlarrClient(super.api) : super(version: 'v1');

  Future<List<Indexer>> indexers() async {
    final (list, status, stats) = await all3(
      api.get(p('indexer')),
      api.get(p('indexerstatus')),
      api.get(p('indexerstats')),
    );
    final byStatus = {
      for (final s in status.asList) s.asMap.integer('indexerId'): s.asMap,
    };
    final byStats = {
      for (final s in stats.asMap.list('indexers'))
        s.asMap.integer('indexerId'): s.asMap,
    };
    return [
      for (final i in list.asList)
        () {
          final j = i.asMap;
          final id = j.integer('id');
          final st = byStatus[id] ?? const {};
          final sx = byStats[id] ?? const {};
          return Indexer(
            id: id,
            name: j.str('name'),
            enabled: j.boolean('enable'),
            protocol: j.str('protocol'),
            privacy: j.strOrNull('privacy'),
            disabledUntil: st.date('disabledTill'),
            failure: st.date('mostRecentFailure'),
            queries: sx.integer('numberOfQueries'),
            grabs: sx.integer('numberOfGrabs'),
            failedQueries: sx.integer('numberOfFailedQueries'),
            responseMs: sx['averageResponseTime'] == null
                ? null
                : sx.integer('averageResponseTime'),
          );
        }(),
    ];
  }

  /// Turns an indexer on or off (Prowlarr wants the whole definition back).
  Future<void> setEnabled(int id, bool enabled) async {
    final def = (await api.get(p('indexer/$id'))).asMap;
    await api.put(p('indexer/$id'), body: {...def, 'enable': enabled});
  }

  /// Tests every indexer; returns the names that failed with why.
  Future<Map<int, String>> testAll() async {
    final out = <int, String>{};
    for (final r in (await api.post(p('indexer/testall'))).asList) {
      final j = r.asMap;
      if (!j.boolean('isValid', true)) {
        final f = j.list('validationFailures');
        out[j.integer('id')] = f.isEmpty
            ? 'Test failed'
            : f.first.asMap.str('errorMessage');
      }
    }
    return out;
  }

  Future<List<Release>> search(String query) async => [
    for (final r in (await api.get(
      p('search'),
      query: {'query': query, 'type': 'search', 'limit': 100},
    )).asList)
      Release(
        guid: r.asMap.str('guid'),
        indexerId: r.asMap.integer('indexerId'),
        title: r.asMap.str('title'),
        indexer: r.asMap.str('indexer'),
        size: r.asMap.integer('size'),
        seeders: r.asMap['seeders'] == null ? null : r.asMap.integer('seeders'),
        grabs: r.asMap['grabs'] == null ? null : r.asMap.integer('grabs'),
        ageHours: r.asMap['ageHours'] == null
            ? null
            : r.asMap.number('ageHours'),
        protocol: r.asMap.str('protocol'),
      ),
  ];

  /// Sends a release to Prowlarr's download client.
  Future<void> grab(Release r) =>
      api.post(p('search'), body: {'guid': r.guid, 'indexerId': r.indexerId});

  /// The apps Prowlarr syncs indexers to (Sonarr, Radarr…).
  Future<List<(String, String)>> applications() async => [
    for (final a in (await api.get(p('applications'))).asList)
      (a.asMap.str('name'), a.asMap.str('syncLevel')),
  ];
}

/// Prowlarr: indexer health, enable/disable, test, and search across all
/// indexers with grab.
class ProwlarrIntegration extends Integration {
  ProwlarrIntegration();

  @override
  String get id => 'prowlarr';

  late final indexersData = serviceData(
    (api) => ProwlarrClient(api).indexers(),
    poll: const Duration(minutes: 1),
  );
  late final healthData = serviceData(
    (api) => ProwlarrClient(api).health(),
    poll: const Duration(minutes: 1),
  );
  late final appsData = serviceData(
    (api) => ProwlarrClient(api).applications(),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final list = await ProwlarrClient(api).indexers();
    final on = list.where((i) => i.enabled).toList();
    final failing = on.where((i) => i.failing).length;
    return [
      Metric('${on.length}', 'Indexers'),
      Metric('$failing', 'Failing'),
      Metric('${list.fold<int>(0, (a, i) => a + i.grabs)}', 'Grabs'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    _ProwlarrActions(p: this, service: s),
    HealthIssuesCard(data: healthData, serviceId: s.id),
    _IndexersCard(p: this, serviceId: s.id),
    _AppsCard(p: this, serviceId: s.id),
  ];
}

class _ProwlarrActions extends ConsumerWidget {
  const _ProwlarrActions({required this.p, required this.service});
  final ProwlarrIntegration p;
  final ServiceInstance service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ActionBar(
      children: [
        FilledButton.icon(
          key: const ValueKey('prowlarrSearch'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ReleaseSearchScreen(service: service),
            ),
          ),
          icon: const Icon(Icons.search),
          label: const Text('Search indexers'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('prowlarrTestAll'),
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            var failed = <int, String>{};
            final ok = await runAction(
              context,
              ref,
              service.id,
              (api) async => failed = await ProwlarrClient(api).testAll(),
              done: 'Tested every indexer',
            );
            if (ok && failed.isNotEmpty) {
              messenger.showSnackBar(
                SnackBar(
                  content: Text(
                    '${failed.length} failed: ${failed.values.first}',
                  ),
                ),
              );
            }
          },
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Test all'),
        ),
      ],
    );
  }
}

class _IndexersCard extends ConsumerWidget {
  const _IndexersCard({required this.p, required this.serviceId});
  final ProwlarrIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.lab;
    return AsyncCard<List<Indexer>>(
      title: 'Indexers',
      value: ref.watch(p.indexersData(serviceId)),
      builder: (context, list) => list.isEmpty
          ? const EmptyNote('No indexers yet. Add them in Prowlarr.')
          : Column(
              children: [
                for (final i in list)
                  ItemRow(
                    leading: Icon(
                      i.protocol == 'usenet'
                          ? Icons.newspaper
                          : Icons.cloud_download_outlined,
                      size: 18,
                      color: c.inkMuted,
                    ),
                    title: i.name,
                    subtitle: [
                      if (i.failing)
                        'Failing, retried after ${formatTime(i.disabledUntil!)}',
                      '${i.queries} queries · ${i.grabs} grabs',
                      if (i.failedQueries > 0) '${i.failedQueries} failed',
                      if (i.responseMs != null) '${i.responseMs} ms',
                    ].join(' · '),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (i.enabled)
                          StatusPill(
                            i.failing ? Health.degraded : Health.healthy,
                            label: i.failing ? 'Failing' : 'OK',
                          ),
                        Switch(
                          key: ValueKey('indexer-${i.id}'),
                          value: i.enabled,
                          onChanged: (v) => runAction(
                            context,
                            ref,
                            serviceId,
                            (api) => ProwlarrClient(api).setEnabled(i.id, v),
                            done: '${i.name} ${v ? 'enabled' : 'disabled'}',
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _AppsCard extends ConsumerWidget {
  const _AppsCard({required this.p, required this.serviceId});
  final ProwlarrIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncCard<List<(String, String)>>(
      title: 'Synced apps',
      value: ref.watch(p.appsData(serviceId)),
      builder: (context, apps) => apps.isEmpty
          ? const EmptyNote(
              'Prowlarr isn\'t syncing indexers to any app. Connect Sonarr and Radarr under Settings > Apps in Prowlarr.',
            )
          : Column(
              children: [
                for (final (name, level) in apps)
                  ItemRow(
                    title: name,
                    subtitle: switch (level) {
                      'fullSync' => 'Full sync',
                      'addOnly' => 'Add and remove only',
                      'disabled' => 'Sync off',
                      _ => level,
                    },
                  ),
              ],
            ),
    );
  }
}

/// Search every indexer through Prowlarr and send a release to its
/// download client.
class ReleaseSearchScreen extends ConsumerStatefulWidget {
  const ReleaseSearchScreen({super.key, required this.service});
  final ServiceInstance service;

  @override
  ConsumerState<ReleaseSearchScreen> createState() =>
      _ReleaseSearchScreenState();
}

class _ReleaseSearchScreenState extends ConsumerState<ReleaseSearchScreen> {
  final _q = TextEditingController();
  Future<List<Release>>? _results;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _search() {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _results = ref
          .read(serviceApiProvider(widget.service.id).future)
          .then((api) => ProwlarrClient(api).search(q))
          .then(
            (r) => r
              ..sort(
                (a, b) => (b.seeders ?? b.grabs ?? 0).compareTo(
                  a.seeders ?? a.grabs ?? 0,
                ),
              ),
          );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Search ${widget.service.name}')),
      body: ListView(
        padding: const EdgeInsets.all(LabSpace.s4),
        children: [
          TextField(
            key: const ValueKey('releaseQuery'),
            controller: _q,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search all indexers',
            ),
            onSubmitted: (_) => _search(),
          ),
          const SizedBox(height: LabSpace.s4),
          if (_results != null)
            FutureBuilder<List<Release>>(
              future: _results,
              builder: (context, snap) {
                if (snap.hasError) return ErrorText(snap.error!);
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final list = snap.data!;
                if (list.isEmpty) return const EmptyNote('No releases found.');
                return Column(
                  children: [
                    for (final r in list)
                      ItemRow(
                        title: r.title,
                        subtitle: [
                          r.indexer,
                          if (r.size > 0) formatBytes(r.size),
                          if (r.seeders != null) '${r.seeders} seeders',
                          if (r.seeders == null && r.grabs != null)
                            '${r.grabs} grabs',
                          if (r.ageHours != null) _age(r.ageHours!),
                        ].join(' · '),
                        trailing: IconButton(
                          key: ValueKey('grab-${r.guid}'),
                          tooltip: 'Send to download client',
                          icon: const Icon(Icons.download),
                          onPressed: () => runAction(
                            context,
                            ref,
                            widget.service.id,
                            (api) => ProwlarrClient(api).grab(r),
                            done: 'Sent to the download client',
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  static String _age(double hours) => hours < 48
      ? '${hours.round()} h old'
      : '${(hours / 24).round()} days old';
}
