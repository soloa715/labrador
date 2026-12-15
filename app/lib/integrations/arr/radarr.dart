import '../api.dart';
import '../integration.dart';
import 'arr_client.dart';
import 'arr_integration.dart';

/// Radarr (API v3): movies.
class RadarrIntegration extends ArrIntegration {
  RadarrIntegration();

  @override
  String get id => 'radarr';
  @override
  MediaKind get kind => MediaKind.movie;
  @override
  String get noun => 'movie';
  @override
  String get missingSearchCommand => 'MissingMoviesSearch';

  @override
  Future<List<MediaHit>> lookup(ServiceApi api, String term) async => [
    for (final r in (await api.get(
      '/api/v3/movie/lookup',
      query: {'term': term},
      timeout: lookupTimeout,
    )).asList)
      MediaHit(
        kind: MediaKind.movie,
        title: r.asMap.str('title'),
        year: r.asMap.integer('year') == 0 ? null : r.asMap.integer('year'),
        overview: r.asMap.strOrNull('overview'),
        posterUrl: ArrClient.poster(r.asMap),
        libraryId: r.asMap.integer('id') > 0 ? r.asMap.integer('id') : null,
        network: r.asMap.strOrNull('studio'),
        raw: r.asMap,
      ),
  ];

  @override
  Future<void> add(ServiceApi api, MediaHit hit, AddRequest r) => api.post(
    '/api/v3/movie',
    body: {
      ...hit.raw,
      'qualityProfileId': r.profileId,
      'rootFolderPath': r.rootFolder,
      'monitored': r.monitored,
      'minimumAvailability': 'released',
      'addOptions': {
        'monitor': r.monitored ? 'movieOnly' : 'none',
        'searchForMovie': r.searchNow,
      },
    },
  );

  @override
  Future<List<Upcoming>> upcoming(
    ServiceApi api,
    DateTime from,
    DateTime to,
  ) async {
    final out = <Upcoming>[];
    final movies = (await api.get(
      '/api/v3/calendar',
      query: {
        'start': from.toUtc().toIso8601String(),
        'end': to.toUtc().toIso8601String(),
        'unmonitored': false,
      },
    )).asList;
    for (final m in movies) {
      final j = m.asMap;
      for (final (field, label) in const [
        ('inCinemas', 'In cinemas'),
        ('digitalRelease', 'Digital release'),
        ('physicalRelease', 'Physical release'),
      ]) {
        final d = j.date(field);
        if (d == null || d.isBefore(from) || d.isAfter(to)) continue;
        out.add(
          Upcoming(
            kind: MediaKind.movie,
            title: j.integer('year') == 0
                ? j.str('title')
                : '${j.str('title')} (${j.integer('year')})',
            when: d,
            detail: label,
            hasFile: j.boolean('hasFile'),
          ),
        );
      }
    }
    return out;
  }

  @override
  Future<List<QueueEntry>> queue(ServiceApi api) async => [
    for (final r in await client(api).queueRecords({'includeMovie': true}))
      ArrClient.queueEntry(r, (r) {
        final movie = r.obj('movie');
        if (movie.isEmpty) return (r.str('title'), null);
        final y = movie.integer('year');
        return (
          y == 0 ? movie.str('title') : '${movie.str('title')} ($y)',
          r.str('title'),
        );
      }),
  ];

  @override
  Future<List<LibraryItem>> library(ServiceApi api) async => [
    for (final m in (await api.get('/api/v3/movie')).asList)
      LibraryItem(
        id: m.asMap.integer('id'),
        title: m.asMap.str('title'),
        year: m.asMap.integer('year') == 0 ? null : m.asMap.integer('year'),
        have: m.asMap.boolean('hasFile') ? 1 : 0,
        total: 1,
        size: m.asMap.integer('sizeOnDisk'),
        monitored: m.asMap.boolean('monitored', true),
        status: m.asMap.strOrNull('status'),
        network: m.asMap.strOrNull('studio'),
        posterUrl: ArrClient.poster(m.asMap),
      ),
  ];

  @override
  Future<int> missingCount(ServiceApi api) async => (await api.get(
    '/api/v3/wanted/missing',
    query: {'page': 1, 'pageSize': 1, 'monitored': true},
  )).asMap.integer('totalRecords');

  @override
  Future<void> searchItem(ServiceApi api, int id) =>
      client(api).command('MoviesSearch', {
        'movieIds': [id],
      });

  @override
  Future<void> refreshItem(ServiceApi api, int id) =>
      client(api).command('RefreshMovie', {
        'movieIds': [id],
      });
}
