import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

/// A film, series or anime Scryer looks after.
class ScryerTitle {
  const ScryerTitle({
    required this.id,
    required this.name,
    this.year,
    this.facet = '',
    this.monitored = true,
    this.onDisk,
    this.expected,
    this.size,
  });
  final String id, name, facet;
  final int? year;
  final bool monitored;

  /// Episodes on disk and expected; null for films.
  final int? onDisk, expected;
  final int? size;

  String get kind => switch (facet) {
    'MOVIE' => 'Movie',
    'SERIES' => 'Series',
    'ANIME' => 'Anime',
    _ => facet,
  };
}

class ScryerDownload {
  const ScryerDownload({
    required this.itemId,
    required this.clientId,
    required this.entry,
    this.canPause = false,
    this.canResume = false,
  });
  final String itemId, clientId;
  final QueueEntry entry;
  final bool canPause, canResume;
}

/// A film or episode Scryer wants and doesn't have.
class ScryerMissing {
  const ScryerMissing({
    required this.id,
    required this.titleId,
    required this.title,
    this.detail,
    this.scope,
  });
  final String id, titleId, title;
  final String? detail;

  /// What to look for, or null when this kind can't be asked for alone.
  final Map<String, Object?>? scope;
}

class ScryerEvent {
  const ScryerEvent(this.message, this.severity, this.when);
  final String message, severity;
  final DateTime? when;
}

class ScryerSubtitle {
  const ScryerSubtitle(this.language, this.detail);
  final String language, detail;
}

/// A page of a longer list.
typedef ScryerPage<T> = ({int total, List<T> items});

/// Scryer's GraphQL API. Its Sonarr-compatible address isn't used: it
/// covers only part of Sonarr's API.
class ScryerClient {
  ScryerClient(this.api);
  final ServiceApi api;

  Future<Map<String, Object?>> _q(
    String document, [
    Map<String, Object?> variables = const {},
  ]) => api.graphql('/graphql', document, variables);

  Future<ScryerPage<ScryerDownload>> queue() async {
    final p = (await _q('''
query Queue {
  downloadQueuePage(limit: 50, scryerSubmittedOnly: false) {
    totalCount
    items {
      clientId downloadClientItemId titleName clientName displayState
      progressPercent sizeBytes remainingSeconds supportsPause supportsResume
      attentionRequired attentionReason importErrorMessage
    }
  }
}''')).obj('downloadQueuePage');
    return (
      total: p.integer('totalCount'),
      items: [for (final i in p.list('items')) _download(i.asMap)],
    );
  }

  static ScryerDownload _download(Map<String, Object?> j) {
    final state = j.str('displayState');
    final left = j.integer('remainingSeconds');
    return ScryerDownload(
      itemId: j.str('downloadClientItemId'),
      clientId: j.str('clientId'),
      canPause: j.boolean('supportsPause') && state != 'PAUSED',
      canResume: j.boolean('supportsResume') && state == 'PAUSED',
      entry: QueueEntry(
        id: 0,
        title: j.str('titleName'),
        status: _words(state),
        progress: j.integer('progressPercent') / 100,
        timeLeft: left > 0 ? Duration(seconds: left) : null,
        client: j.strOrNull('clientName'),
        problem:
            j.strOrNull('importErrorMessage') ??
            (j.boolean('attentionRequired')
                ? j.str('attentionReason', 'Needs attention in Scryer')
                : null),
        size: j.integer('sizeBytes'),
      ),
    );
  }

  /// `IMPORT_PENDING` as "Import pending".
  static String _words(String s) =>
      s.isEmpty ? s : s[0] + s.substring(1).toLowerCase().replaceAll('_', ' ');

  Future<void> setPaused(ScryerDownload d, bool paused) => _q(
    paused
        ? r'mutation Pause($input: PauseDownloadInput!) { pauseDownload(input: $input) { kind } }'
        : r'mutation Resume($input: ResumeDownloadInput!) { resumeDownload(input: $input) { kind } }',
    {
      'input': {'clientId': d.clientId, 'downloadClientItemId': d.itemId},
    },
  );

  Future<ScryerPage<ScryerMissing>> missing({int limit = 25}) async {
    final p = (await _q(
      r'''
query Missing($limit: Int!) {
  wantedItems(wantedKind: MISSING, limit: $limit) {
    totalCount
    items { id titleId titleName seasonNumber episodeNumber episodeId mediaType episode { title } }
  }
}''',
      {'limit': limit},
    )).obj('wantedItems');
    return (
      total: p.integer('totalCount'),
      items: [for (final i in p.list('items')) _missing(i.asMap)],
    );
  }

  static ScryerMissing _missing(Map<String, Object?> j) {
    final type = j.str('mediaType');
    final s = j.strOrNull('seasonNumber'), e = j.strOrNull('episodeNumber');
    final episode = j.strOrNull('episodeId');
    return ScryerMissing(
      id: j.str('id'),
      titleId: j.str('titleId'),
      title: j.str('titleName', 'Untitled'),
      detail: type == 'EPISODE'
          ? [
              if (s != null && e != null)
                'S${s.padLeft(2, '0')}E${e.padLeft(2, '0')}',
              ?j.obj('episode').strOrNull('title'),
            ].join(' · ')
          : 'Movie',
      scope: switch (type) {
        'MOVIE' => {'title': true},
        'EPISODE' when episode != null => {'episode': episode},
        _ => null,
      },
    );
  }

  /// Picks the best release for [m] and sends it to the download client.
  /// Returns the release's name.
  Future<String> getBest(ScryerMissing m) async {
    final r = (await _q(
      r'''
mutation Best($input: QueueBestReleaseInput!) {
  queueBestRelease(input: $input) { status sourceTitle }
}''',
      {
        'input': {'titleId': m.titleId, 'scope': m.scope},
      },
    )).obj('queueBestRelease');
    if (r.str('status') != 'QUEUED') {
      throw const ApiException(200, 'Scryer is already getting this one');
    }
    return r.str('sourceTitle', m.title);
  }

  Future<ScryerPage<ScryerTitle>> titles(String search) async {
    final p = (await _q(
      r'''
query Titles($q: String) {
  titles(query: $q, limit: 30, sort: {key: ADDED, direction: DESC}) {
    totalCount
    items { id name year facet monitored sizeBytes episodesOnDisk episodesExpected }
  }
}''',
      {'q': search.trim().isEmpty ? null : search.trim()},
    )).obj('titles');
    return (
      total: p.integer('totalCount'),
      items: [
        for (final t in p.list('items').map((t) => t.asMap))
          ScryerTitle(
            id: t.str('id'),
            name: t.str('name'),
            year: t['year'] == null ? null : t.integer('year'),
            facet: t.str('facet'),
            monitored: t.boolean('monitored', true),
            onDisk: t['episodesOnDisk'] == null
                ? null
                : t.integer('episodesOnDisk'),
            expected: t['episodesExpected'] == null
                ? null
                : t.integer('episodesExpected'),
            size: t['sizeBytes'] == null ? null : t.integer('sizeBytes'),
          ),
      ],
    );
  }

  /// Subtitle files Scryer keeps next to a title's videos.
  Future<List<ScryerSubtitle>> subtitles(String titleId) async => [
    for (final s in (await _q(
      r'''
query Subtitles($id: ID!) {
  externalSubtitles(titleId: $id) { language provider forced hearingImpaired releaseInfo }
}''',
      {'id': titleId},
    )).list('externalSubtitles').map((s) => s.asMap))
      ScryerSubtitle(
        s.str('language'),
        [
          ?s.strOrNull('provider'),
          if (s.boolean('forced')) 'forced',
          if (s.boolean('hearingImpaired')) 'for the hard of hearing',
          ?s.strOrNull('releaseInfo'),
        ].join(' · '),
      ),
  ];

  Future<List<ScryerEvent>> activity() async => [
    for (final e in (await _q(
      'query Activity { activityEvents(limit: 15) { message severity occurredAt } }',
    )).list('activityEvents').map((e) => e.asMap))
      ScryerEvent(e.str('message'), e.str('severity'), e.date('occurredAt')),
  ];

  /// Missing, queued and total titles in one request.
  Future<({int missing, int queued, int titles})> counts() async {
    final d = await _q('''
query Counts {
  wantedItems(wantedKind: MISSING, limit: 1) { totalCount }
  downloadQueuePage(limit: 1, scryerSubmittedOnly: false) { totalCount }
  dashboardSummary { titlesMovie titlesSeries titlesAnime }
}''');
    final t = d.obj('dashboardSummary');
    return (
      missing: d.obj('wantedItems').integer('totalCount'),
      queued: d.obj('downloadQueuePage').integer('totalCount'),
      titles:
          t.integer('titlesMovie') +
          t.integer('titlesSeries') +
          t.integer('titlesAnime'),
    );
  }
}

/// Scryer: the download queue, what's missing, recent activity, and its
/// titles with their subtitles.
class ScryerIntegration extends Integration {
  ScryerIntegration();

  @override
  String get id => 'scryer';

  late final queueData = serviceData(
    (api) => ScryerClient(api).queue(),
    poll: const Duration(seconds: 10),
  );
  late final missingData = serviceData((api) => ScryerClient(api).missing());
  late final activityData = serviceData(
    (api) => ScryerClient(api).activity(),
    poll: const Duration(seconds: 60),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = await ScryerClient(api).counts();
    return [
      Metric('${c.missing}', 'Missing'),
      Metric('${c.queued}', 'In queue'),
      Metric('${c.titles}', 'Titles'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DataCard(
      title: 'Queue',
      data: queueData,
      serviceId: s.id,
      builder: (context, ref, q) => ItemList(
        empty: 'Nothing is downloading.',
        rows: [
          for (final d in q.items) _queueRow(context, ref, s.id, d),
          if (q.total > q.items.length)
            EmptyNote('and ${q.total - q.items.length} more in Scryer'),
        ],
      ),
    ),
    DataCard(
      title: 'Missing',
      data: missingData,
      serviceId: s.id,
      builder: (context, ref, m) => ItemList(
        empty: 'Nothing is missing.',
        rows: [
          for (final i in m.items)
            ItemRow(
              title: i.title,
              subtitle: i.detail,
              trailing: i.scope == null
                  ? null
                  : IconButton(
                      key: ValueKey('scryer-get-${i.id}'),
                      tooltip: 'Get the best release',
                      icon: const Icon(Icons.download_outlined),
                      onPressed: () => runAction(
                        context,
                        ref,
                        s.id,
                        (api) => ScryerClient(api).getBest(i),
                        done: 'Getting ${i.title}',
                      ),
                    ),
            ),
          if (m.total > m.items.length)
            EmptyNote('and ${m.total - m.items.length} more in Scryer'),
        ],
      ),
    ),
    _Titles(service: s),
    DataCard(
      title: 'Activity',
      data: activityData,
      serviceId: s.id,
      builder: (context, ref, events) => ItemList(
        empty: 'No activity yet.',
        rows: [
          for (final e in events)
            ItemRow(
              leading: Icon(
                switch (e.severity) {
                  'ERROR' || 'WARNING' => Icons.error_outline,
                  'SUCCESS' => Icons.check_circle_outline,
                  _ => Icons.info_outline,
                },
                size: 18,
                color: switch (e.severity) {
                  'ERROR' => context.lab.down,
                  'WARNING' => context.lab.warn,
                  _ => context.lab.inkMuted,
                },
              ),
              title: e.message,
              subtitle: e.when == null ? null : formatAgo(e.when!),
            ),
        ],
      ),
    ),
  ];

  Widget _queueRow(
    BuildContext context,
    WidgetRef ref,
    String serviceId,
    ScryerDownload d,
  ) {
    final e = d.entry;
    return ItemRow(
      title: e.title,
      subtitle: [
        [
          e.status,
          ?e.client,
          if (e.size > 0) formatBytes(e.size),
          if (e.timeLeft != null) '${formatDuration(e.timeLeft!)} left',
        ].join(' · '),
        ?e.problem,
      ].join('\n'),
      below: ThinProgress(e.progress),
      trailing: d.canPause || d.canResume
          ? IconButton(
              key: ValueKey('scryer-toggle-${d.itemId}'),
              tooltip: d.canPause ? 'Pause' : 'Resume',
              icon: Icon(d.canPause ? Icons.pause : Icons.play_arrow),
              onPressed: () => runAction(
                context,
                ref,
                serviceId,
                (api) => ScryerClient(api).setPaused(d, d.canPause),
                done: '${d.canPause ? 'Paused' : 'Resumed'} ${e.title}',
              ),
            )
          : null,
    );
  }
}

/// Titles, newest first, with a search box.
class _Titles extends ConsumerStatefulWidget {
  const _Titles({required this.service});
  final ServiceInstance service;

  @override
  ConsumerState<_Titles> createState() => _TitlesState();
}

class _TitlesState extends ConsumerState<_Titles> {
  late Future<ScryerPage<ScryerTitle>> _page = _load('');

  Future<ScryerPage<ScryerTitle>> _load(String q) async =>
      ScryerClient(await ref.read(serviceApiProvider(widget.service.id).future))
          .titles(q);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: LabSpace.s4),
    child: LabCard(
      title: 'Titles',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('scryer-search'),
            decoration: const InputDecoration(
              hintText: 'Search your titles',
              prefixIcon: Icon(Icons.search),
            ),
            textInputAction: TextInputAction.search,
            onSubmitted: (q) => setState(() {
              _page = _load(q);
            }),
          ),
          const SizedBox(height: LabSpace.s2),
          FutureBuilder(
            future: _page,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const ThinProgress(null);
              }
              if (snap.hasError) return ErrorText(snap.error!);
              final p = snap.requireData;
              return ItemList(
                empty: 'No titles found.',
                rows: [
                  for (final t in p.items)
                    ItemRow(
                      key: ValueKey('scryer-title-${t.id}'),
                      title: t.year == null ? t.name : '${t.name} (${t.year})',
                      subtitle: [
                        t.kind,
                        if (t.onDisk != null && t.expected != null)
                          '${t.onDisk} of ${t.expected} episodes',
                        if (t.size != null) formatBytes(t.size!),
                        if (!t.monitored) 'not monitored',
                      ].join(' · '),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => showSubtitles(context, t),
                    ),
                  if (p.total > p.items.length)
                    EmptyNote('and ${p.total - p.items.length} more'),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  Future<void> showSubtitles(BuildContext context, ScryerTitle t) {
    final found = ref
        .read(serviceApiProvider(widget.service.id).future)
        .then((api) => ScryerClient(api).subtitles(t.id));
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            LabSpace.s4,
            0,
            LabSpace.s4,
            LabSpace.s4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Subtitles for ${t.name}', style: context.labText.title),
              const SizedBox(height: LabSpace.s2),
              FutureBuilder(
                future: found,
                builder: (context, snap) => snap.hasError
                    ? ErrorText(snap.error!)
                    : !snap.hasData
                    ? const ThinProgress(null)
                    : ItemList(
                        empty: 'Scryer has no separate subtitle files for this title.',
                        rows: [
                          for (final s in snap.requireData)
                            ItemRow(title: s.language, subtitle: s.detail),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
