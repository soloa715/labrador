import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class PlexLibrary {
  const PlexLibrary({
    required this.key,
    required this.title,
    required this.type,
    this.count = 0,
    this.scanning = false,
  });
  final String key;
  final String title;

  /// movie, show, artist, photo.
  final String type;
  final int count;
  final bool scanning;

  String get noun => switch (type) {
    'movie' => count == 1 ? 'movie' : 'movies',
    'show' => count == 1 ? 'show' : 'shows',
    'artist' => count == 1 ? 'artist' : 'artists',
    'photo' => count == 1 ? 'photo' : 'photos',
    _ => count == 1 ? 'item' : 'items',
  };
}

class PlexSession {
  const PlexSession({
    required this.title,
    this.show,
    this.user,
    this.player,
    this.paused = false,
    this.progress,
    this.transcoding = false,
  });
  final String title;
  final String? show;
  final String? user;
  final String? player;
  final bool paused;
  final double? progress;
  final bool transcoding;
}

/// Plex Media Server's API with an X-Plex-Token, asking for JSON.
class PlexClient {
  PlexClient(this.api);
  final ServiceApi api;

  static Map<String, Object?> _mc(Object? j) => j.asMap.obj('MediaContainer');

  Future<List<PlexLibrary>> libraries() async {
    final dirs = _mc(await api.get('/library/sections')).list('Directory');
    return Future.wait([
      for (final d in dirs)
        () async {
          final m = d.asMap;
          final key = m.str('key');
          final all = _mc(
            await api.get(
              '/library/sections/$key/all',
              query: {'X-Plex-Container-Start': 0, 'X-Plex-Container-Size': 0},
            ),
          );
          return PlexLibrary(
            key: key,
            title: m.str('title'),
            type: m.str('type'),
            count: all.integer('totalSize', all.integer('size')),
            scanning: m.boolean('refreshing'),
          );
        }(),
    ]);
  }

  Future<List<PlexSession>> sessions() async => [
    for (final s in _mc(await api.get('/status/sessions')).list('Metadata'))
      () {
        final m = s.asMap;
        final duration = m.integer('duration');
        return PlexSession(
          title: m.str('title'),
          show: m.strOrNull('grandparentTitle'),
          user: m.obj('User').strOrNull('title'),
          player: m.obj('Player').strOrNull('title'),
          paused: m.obj('Player').str('state') == 'paused',
          progress: duration > 0 ? m.integer('viewOffset') / duration : null,
          transcoding: m['TranscodeSession'] != null,
        );
      }(),
  ];

  Future<List<LibraryHit>> recentlyAdded() async => [
    for (final s in _mc(
      await api.get(
        '/library/recentlyAdded',
        query: {'X-Plex-Container-Start': 0, 'X-Plex-Container-Size': 10},
      ),
    ).list('Metadata'))
      _hit(s.asMap),
  ];

  Future<List<LibraryHit>> search(String term) async => [
    for (final s in _mc(
      await api.get('/search', query: {'query': term}),
    ).list('Metadata'))
      if (const {'movie', 'show'}.contains(s.asMap.str('type'))) _hit(s.asMap),
  ];

  static LibraryHit _hit(Map<String, Object?> m) => LibraryHit(
    title: switch (m.str('type')) {
      'season' || 'episode' =>
        '${m.str('grandparentTitle', m.str('parentTitle'))} · ${m.str('title')}',
      _ => m.str('title'),
    },
    year: m['year'] == null ? null : m.integer('year'),
    type: switch (m.str('type')) {
      'movie' => 'Movie',
      'show' || 'season' || 'episode' => 'Show',
      'album' || 'track' || 'artist' => 'Music',
      _ => m.str('type'),
    },
  );

  /// Looks for new files in one library, or every library.
  Future<void> scan([String? key]) => api.get(
    key == null
        ? '/library/sections/all/refresh'
        : '/library/sections/$key/refresh',
  );
}

/// Plex: what's playing, libraries with scan, recently added, and search
/// on the Media tab.
class PlexIntegration extends Integration implements MediaLibrary {
  PlexIntegration();

  @override
  String get id => 'plex';

  late final sessionsData = serviceData(
    (api) => PlexClient(api).sessions(),
    poll: const Duration(seconds: 15),
  );
  late final librariesData = serviceData((api) => PlexClient(api).libraries());
  late final recentData = serviceData((api) => PlexClient(api).recentlyAdded());

  @override
  Future<List<LibraryHit>> searchLibrary(ServiceApi api, String term) =>
      PlexClient(api).search(term);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = PlexClient(api);
    final (sessions, libs) = await both(c.sessions(), c.libraries());
    int count(String type) =>
        libs.where((l) => l.type == type).fold(0, (a, l) => a + l.count);
    return [
      Metric('${sessions.length}', sessions.length == 1 ? 'Stream' : 'Streams'),
      Metric('${count('movie')}', 'Movies'),
      Metric('${count('show')}', 'Shows'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    _NowPlaying(p: this, serviceId: s.id),
    _Libraries(p: this, serviceId: s.id),
    _Recent(p: this, serviceId: s.id),
  ];
}

class _Recent extends ConsumerWidget {
  const _Recent({required this.p, required this.serviceId});
  final PlexIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AsyncCard<List<LibraryHit>>(
        title: 'Recently added',
        value: ref.watch(p.recentData(serviceId)),
        builder: (context, list) => list.isEmpty
            ? const EmptyNote('Nothing added yet.')
            : Column(
                children: [
                  for (final h in list)
                    ItemRow(
                      title: h.title,
                      subtitle: [
                        h.type,
                        if (h.year != null) '${h.year}',
                      ].join(' · '),
                    ),
                ],
              ),
      );
}

class _NowPlaying extends ConsumerWidget {
  const _NowPlaying({required this.p, required this.serviceId});
  final PlexIntegration p;
  final String serviceId;

  @override
  Widget build(
    BuildContext context,
    WidgetRef ref,
  ) => AsyncCard<List<PlexSession>>(
    title: 'Now playing',
    value: ref.watch(p.sessionsData(serviceId)),
    builder: (context, list) => list.isEmpty
        ? const EmptyNote('Nobody is watching right now.')
        : Column(
            children: [
              for (final s in list)
                ItemRow(
                  leading: Icon(
                    s.paused
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                    size: 20,
                    color: context.lab.inkMuted,
                  ),
                  title: s.show == null ? s.title : '${s.show} · ${s.title}',
                  subtitle: [
                    ?s.user,
                    ?s.player,
                    if (s.transcoding) 'Transcoding' else 'Direct',
                  ].join(' · '),
                  below: s.progress == null ? null : ThinProgress(s.progress!),
                ),
            ],
          ),
  );
}

class _Libraries extends ConsumerWidget {
  const _Libraries({required this.p, required this.serviceId});
  final PlexIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AsyncCard<List<PlexLibrary>>(
        title: 'Libraries',
        value: ref.watch(p.librariesData(serviceId)),
        trailing: TextButton.icon(
          key: const ValueKey('plexScanAll'),
          onPressed: () => runAction(
            context,
            ref,
            serviceId,
            (api) => PlexClient(api).scan(),
            done: 'Scanning every library',
          ),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('Scan all'),
        ),
        builder: (context, libs) => libs.isEmpty
            ? const EmptyNote('No libraries yet. Add one in Plex.')
            : Column(
                children: [
                  for (final l in libs)
                    ItemRow(
                      title: l.title,
                      subtitle: l.scanning
                          ? 'Scanning…'
                          : '${l.count} ${l.noun}',
                      trailing: IconButton(
                        key: ValueKey('plexScan-${l.key}'),
                        tooltip: 'Scan for new files',
                        icon: const Icon(Icons.refresh),
                        onPressed: () => runAction(
                          context,
                          ref,
                          serviceId,
                          (api) => PlexClient(api).scan(l.key),
                          done: 'Scanning ${l.title}',
                        ),
                      ),
                    ),
                ],
              ),
      );
}
