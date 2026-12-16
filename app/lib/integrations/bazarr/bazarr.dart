import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

/// One episode or movie still missing subtitles.
class WantedSubtitle {
  const WantedSubtitle(this.title, this.detail, this.languages);
  final String title;
  final String? detail;
  final List<String> languages;
}

class BazarrWanted {
  const BazarrWanted(this.total, this.items);
  final int total;
  final List<WantedSubtitle> items;
}

class BazarrClient {
  BazarrClient(this.api);
  final ServiceApi api;

  /// Counts of what's missing subtitles, and providers in trouble.
  Future<Map<String, Object?>> badges() async =>
      (await api.get('/api/badges')).asMap;

  Future<Map<String, Object?>> status() async =>
      (await api.get('/api/system/status')).asMap.obj('data');

  Future<List<String>> health() async => [
    for (final h in (await api.get('/api/system/health')).asMap.list('data'))
      [?h.asMap.strOrNull('object'), ?h.asMap.strOrNull('issue')].join(': '),
  ];

  static List<String> _langs(Map<String, Object?> j) => [
    for (final l in j.list('missing_subtitles'))
      l.asMap.str('name', l.asMap.str('code2')),
  ];

  Future<BazarrWanted> episodes() async {
    final j = (await api.get(
      '/api/episodes/wanted',
      query: {'start': 0, 'length': 10},
    )).asMap;
    return BazarrWanted(j.integer('total'), [
      for (final e in j.list('data'))
        WantedSubtitle(
          e.asMap.str('seriesTitle'),
          [
            e.asMap.str('episode_number'),
            e.asMap.str('episodeTitle'),
          ].where((s) => s.isNotEmpty).join(' · '),
          _langs(e.asMap),
        ),
    ]);
  }

  Future<BazarrWanted> movies() async {
    final j = (await api.get(
      '/api/movies/wanted',
      query: {'start': 0, 'length': 10},
    )).asMap;
    return BazarrWanted(j.integer('total'), [
      for (final m in j.list('data'))
        WantedSubtitle(m.asMap.str('title'), null, _langs(m.asMap)),
    ]);
  }

  /// The ids of Bazarr's scheduled tasks. Which exist depends on its
  /// settings: the subtitle searches only with Sonarr or Radarr set up.
  Future<Set<String>> tasks() async => {
    for (final t in (await api.get('/api/system/tasks')).asMap.list('data'))
      t.asMap.str('job_id'),
  };

  /// Runs one of Bazarr's scheduled tasks now (one [tasks] lists; any
  /// other id is a server error).
  Future<void> runTask(String id) =>
      api.post('/api/system/tasks', query: {'taskid': id});
}

/// Bazarr: what's missing subtitles, provider trouble, and searching
/// for them now.
class BazarrIntegration extends Integration {
  BazarrIntegration();

  @override
  String get id => 'bazarr';

  late final badgesData = serviceData(
    (api) => BazarrClient(api).badges(),
    poll: const Duration(seconds: 60),
  );
  late final healthData = serviceData((api) => BazarrClient(api).health());
  late final tasksData = serviceData((api) => BazarrClient(api).tasks());
  late final episodesData = serviceData((api) => BazarrClient(api).episodes());
  late final moviesData = serviceData((api) => BazarrClient(api).movies());

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final b = await BazarrClient(api).badges();
    return [
      Metric('${b.integer('episodes')}', 'Episodes missing subs'),
      Metric('${b.integer('movies')}', 'Movies missing subs'),
      if (b.integer('providers') > 0)
        Metric('${b.integer('providers')}', 'Providers down'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    _Actions(b: this, serviceId: s.id),
    _Health(b: this, serviceId: s.id),
    _Wanted(
      title: 'Episodes missing subtitles',
      value: episodesData,
      serviceId: s.id,
    ),
    _Wanted(
      title: 'Movies missing subtitles',
      value: moviesData,
      serviceId: s.id,
    ),
  ];
}

class _Actions extends ConsumerWidget {
  const _Actions({required this.b, required this.serviceId});
  final BazarrIntegration b;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final badges = ref.watch(b.badgesData(serviceId)).value;
    final tasks = ref.watch(b.tasksData(serviceId)).value ?? const {};
    Widget task(String key, String label, String task, IconData icon) =>
        OutlinedButton.icon(
          key: ValueKey(key),
          icon: Icon(icon),
          label: Text(label),
          onPressed: () => runAction(
            context,
            ref,
            serviceId,
            (api) => BazarrClient(api).runTask(task),
            done: 'Bazarr is searching',
          ),
        );
    return ActionBar(
      children: [
        if ((badges?.integer('episodes') ?? 0) > 0 &&
            tasks.contains('wanted_search_missing_subtitles_series'))
          task(
            'bazarrSearchEpisodes',
            'Search episodes',
            'wanted_search_missing_subtitles_series',
            Icons.subtitles_outlined,
          ),
        if ((badges?.integer('movies') ?? 0) > 0 &&
            tasks.contains('wanted_search_missing_subtitles_movies'))
          task(
            'bazarrSearchMovies',
            'Search movies',
            'wanted_search_missing_subtitles_movies',
            Icons.subtitles_outlined,
          ),
        if (tasks.contains('upgrade_subtitles'))
          task(
            'bazarrUpgrade',
            'Upgrade subtitles',
            'upgrade_subtitles',
            Icons.upgrade,
          ),
      ],
    );
  }
}

class _Health extends ConsumerWidget {
  const _Health({required this.b, required this.serviceId});
  final BazarrIntegration b;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard<List<String>>(
    title: 'Health',
    value: ref.watch(b.healthData(serviceId)),
    builder: (context, issues) => issues.isEmpty
        ? const EmptyNote('No problems.')
        : Column(
            children: [
              for (final i in issues)
                ItemRow(
                  leading: const Icon(Icons.warning_amber, size: 18),
                  title: i,
                ),
            ],
          ),
  );
}

class _Wanted extends ConsumerWidget {
  const _Wanted({
    required this.title,
    required this.value,
    required this.serviceId,
  });
  final String title;
  final FutureProviderFamily<BazarrWanted, String> value;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard<BazarrWanted>(
    title: title,
    value: ref.watch(value(serviceId)),
    builder: (context, w) => w.items.isEmpty
        ? const EmptyNote('Nothing missing.')
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final i in w.items)
                ItemRow(
                  title: i.title,
                  subtitle: [
                    ?i.detail,
                    i.languages.join(', '),
                  ].where((s) => s.isNotEmpty).join(' · '),
                ),
              if (w.total > w.items.length)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('and ${w.total - w.items.length} more'),
                ),
            ],
          ),
  );
}
