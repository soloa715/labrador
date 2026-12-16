import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

enum RequestStatus { pending, approved, declined, failed, completed }

class MediaRequest {
  const MediaRequest({
    required this.id,
    required this.status,
    required this.kind,
    required this.tmdbId,
    this.title,
    this.year,
    this.poster,
    this.by,
    this.available = false,
    this.created,
  });
  final int id;
  final RequestStatus status;
  final MediaKind kind;
  final int tmdbId;
  final String? title;
  final int? year;
  final String? poster;
  final String? by;

  /// Downloaded and on the media server.
  final bool available;
  final DateTime? created;

  MediaRequest withTitle(String? t, int? y, String? p) => MediaRequest(
    id: id,
    status: status,
    kind: kind,
    tmdbId: tmdbId,
    title: t,
    year: y,
    poster: p,
    by: by,
    available: available,
    created: created,
  );
}

class SeerrCounts {
  const SeerrCounts({
    this.pending = 0,
    this.processing = 0,
    this.available = 0,
    this.total = 0,
  });
  final int pending, processing, available, total;
}

class SeerrHit {
  const SeerrHit({
    required this.tmdbId,
    required this.kind,
    required this.title,
    this.year,
    this.overview,
    this.poster,
    this.state,
  });
  final int tmdbId;
  final MediaKind kind;
  final String title;
  final int? year;
  final String? overview;
  final String? poster;

  /// Already requested or available, in words; null if not requested.
  final String? state;
}

const _tmdbImages = 'https://image.tmdb.org/t/p/w185';

/// Seerr's API (also Jellyseerr and Overseerr) with its API key.
class SeerrClient {
  SeerrClient(this.api);
  final ServiceApi api;

  static String p(String path) => '/api/v1/$path';

  Future<SeerrCounts> counts() async {
    final c = (await api.get(p('request/count'))).asMap;
    return SeerrCounts(
      pending: c.integer('pending'),
      processing: c.integer('processing'),
      available: c.integer('available'),
      total: c.integer('total'),
    );
  }

  /// Newest requests first; [filter] is all, pending, approved, available…
  Future<List<MediaRequest>> requests({
    String filter = 'all',
    int take = 20,
  }) async {
    final list = [
      for (final r in (await api.get(
        p('request'),
        query: {'take': take, 'skip': 0, 'filter': filter, 'sort': 'added'},
      )).asMap.list('results'))
        () {
          final j = r.asMap;
          final media = j.obj('media');
          return MediaRequest(
            id: j.integer('id'),
            status: switch (j.integer('status')) {
              1 => RequestStatus.pending,
              3 => RequestStatus.declined,
              4 => RequestStatus.failed,
              5 => RequestStatus.completed,
              _ => RequestStatus.approved,
            },
            kind: j.str('type') == 'tv' ? MediaKind.show : MediaKind.movie,
            tmdbId: media.integer('tmdbId'),
            by: j.obj('requestedBy').strOrNull('displayName'),
            available: media.integer('status') == 5,
            created: j.date('createdAt'),
          );
        }(),
    ];
    // Requests carry only TMDB ids; Seerr looks the titles up (online).
    return Future.wait([
      for (final r in list)
        () async {
          try {
            final d = (await api.get(
              p('${r.kind == MediaKind.show ? 'tv' : 'movie'}/${r.tmdbId}'),
            )).asMap;
            final date = d.str(
              r.kind == MediaKind.show ? 'firstAirDate' : 'releaseDate',
            );
            return r.withTitle(
              d.strOrNull(r.kind == MediaKind.show ? 'name' : 'title'),
              date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
              d.strOrNull('posterPath'),
            );
          } on ApiException {
            return r;
          }
        }(),
    ]);
  }

  Future<void> approve(int id) => api.post(p('request/$id/approve'));
  Future<void> decline(int id) => api.post(p('request/$id/decline'));

  Future<List<SeerrHit>> search(String term) async {
    // Seerr wants spaces as %20, not +.
    final r = await api.send(
      'GET',
      '${p('search')}?query=${Uri.encodeComponent(term)}&page=1',
    );
    return [
      for (final h in ServiceApi.decode(
        ServiceApi.check(r),
      ).asMap.list('results'))
        if (const {'movie', 'tv'}.contains(h.asMap.str('mediaType')))
          () {
            final j = h.asMap;
            final tv = j.str('mediaType') == 'tv';
            final date = j.str(tv ? 'firstAirDate' : 'releaseDate');
            final st = j.obj('mediaInfo').integer('status');
            return SeerrHit(
              tmdbId: j.integer('id'),
              kind: tv ? MediaKind.show : MediaKind.movie,
              title: j.str(tv ? 'name' : 'title'),
              year: date.length >= 4
                  ? int.tryParse(date.substring(0, 4))
                  : null,
              overview: j.strOrNull('overview'),
              poster: j.strOrNull('posterPath'),
              state: switch (st) {
                2 => 'Requested',
                3 => 'Downloading',
                4 => 'Partly available',
                5 => 'Available',
                _ => null,
              },
            );
          }(),
    ];
  }

  Future<void> request(SeerrHit h) => api.post(
    p('request'),
    body: {
      'mediaType': h.kind == MediaKind.show ? 'tv' : 'movie',
      'mediaId': h.tmdbId,
      if (h.kind == MediaKind.show) 'seasons': 'all',
    },
  );
}

/// Seerr: requests to approve or decline, and asking for something new.
class SeerrIntegration extends Integration {
  SeerrIntegration();

  @override
  String get id => 'seerr';

  late final countsData = serviceData(
    (api) => SeerrClient(api).counts(),
    poll: const Duration(minutes: 1),
  );
  late final requestsData = serviceData(
    (api) => SeerrClient(api).requests(),
    poll: const Duration(minutes: 1),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = await SeerrClient(api).counts();
    return [
      Metric('${c.pending}', 'To approve'),
      Metric('${c.processing}', 'Downloading'),
      Metric('${c.available}', 'Available'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    ActionBar(
      children: [
        Builder(
          builder: (context) => FilledButton.icon(
            key: const ValueKey('seerrRequest'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SeerrSearchScreen(service: s),
              ),
            ),
            icon: const Icon(Icons.add),
            label: const Text('Request a movie or show'),
          ),
        ),
      ],
    ),
    _Requests(p: this, serviceId: s.id),
  ];
}

class _Requests extends ConsumerWidget {
  const _Requests({required this.p, required this.serviceId});
  final SeerrIntegration p;
  final String serviceId;

  Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    MediaRequest r,
    bool ok,
  ) async {
    await runAction(
      context,
      ref,
      serviceId,
      (api) =>
          ok ? SeerrClient(api).approve(r.id) : SeerrClient(api).decline(r.id),
      done: '${r.title ?? 'Request'} ${ok ? 'approved' : 'declined'}',
    );
    ref.invalidate(p.requestsData(serviceId));
    ref.invalidate(p.countsData(serviceId));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AsyncCard<List<MediaRequest>>(
        title: 'Requests',
        value: ref.watch(p.requestsData(serviceId)),
        builder: (context, list) {
          if (list.isEmpty) return const EmptyNote('No requests yet.');
          final sorted = [
            ...list.where((r) => r.status == RequestStatus.pending),
            ...list.where((r) => r.status != RequestStatus.pending),
          ];
          return Column(
            children: [
              for (final r in sorted)
                ItemRow(
                  leading: Poster(
                    r.poster == null ? null : '$_tmdbImages${r.poster}',
                    width: 36,
                  ),
                  title: [
                    r.title ?? '${r.kind.label} ${r.tmdbId}',
                    if (r.year != null) '(${r.year})',
                  ].join(' '),
                  subtitle: [
                    r.kind.label,
                    if (r.by != null) 'by ${r.by}',
                    switch (r.status) {
                      RequestStatus.pending => 'Waiting for approval',
                      RequestStatus.declined => 'Declined',
                      RequestStatus.failed => 'Failed',
                      _ when r.available => 'Available',
                      RequestStatus.completed => 'Done',
                      RequestStatus.approved => 'Approved',
                    },
                  ].join(' · '),
                  trailing: r.status != RequestStatus.pending
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: ValueKey('seerrDecline-${r.id}'),
                              tooltip: 'Decline',
                              icon: Icon(Icons.close, color: context.lab.down),
                              onPressed: () => _act(context, ref, r, false),
                            ),
                            IconButton(
                              key: ValueKey('seerrApprove-${r.id}'),
                              tooltip: 'Approve',
                              icon: Icon(Icons.check, color: context.lab.ok),
                              onPressed: () => _act(context, ref, r, true),
                            ),
                          ],
                        ),
                ),
            ],
          );
        },
      );
}

/// Search TMDB through Seerr and request a title.
class SeerrSearchScreen extends ConsumerStatefulWidget {
  const SeerrSearchScreen({super.key, required this.service});
  final ServiceInstance service;

  @override
  ConsumerState<SeerrSearchScreen> createState() => _SeerrSearchState();
}

class _SeerrSearchState extends ConsumerState<SeerrSearchScreen> {
  final _q = TextEditingController();
  Future<List<SeerrHit>>? _results;
  final _requested = <int>{};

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
          .then((api) => SeerrClient(api).search(q));
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Request on ${widget.service.name}')),
    body: ListView(
      padding: const EdgeInsets.all(LabSpace.s4),
      children: [
        TextField(
          key: const ValueKey('seerrQuery'),
          controller: _q,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Movie or show',
          ),
          onSubmitted: (_) => _search(),
        ),
        const SizedBox(height: LabSpace.s4),
        if (_results != null)
          FutureBuilder<List<SeerrHit>>(
            future: _results,
            builder: (context, snap) {
              if (snap.hasError) return ErrorText(snap.error!);
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.data!.isEmpty) return const EmptyNote('Nothing found.');
              return Column(
                children: [
                  for (final h in snap.data!)
                    ItemRow(
                      leading: Poster(
                        h.poster == null ? null : '$_tmdbImages${h.poster}',
                        width: 36,
                      ),
                      title: [
                        h.title,
                        if (h.year != null) '(${h.year})',
                      ].join(' '),
                      subtitle: [h.kind.label, ?h.state].join(' · '),
                      trailing: h.state != null || _requested.contains(h.tmdbId)
                          ? Icon(Icons.check, color: context.lab.ok)
                          : FilledButton(
                              key: ValueKey('seerrAsk-${h.tmdbId}'),
                              onPressed: () async {
                                final ok = await runAction(
                                  context,
                                  ref,
                                  widget.service.id,
                                  (api) => SeerrClient(api).request(h),
                                  done: 'Requested ${h.title}',
                                );
                                if (ok) {
                                  setState(() => _requested.add(h.tmdbId));
                                }
                              },
                              child: const Text('Request'),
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
