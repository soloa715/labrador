import '../api.dart';
import '../integration.dart';
import 'arr_client.dart';
import 'arr_integration.dart';

/// Sonarr v4 (API v3): shows.
class SonarrIntegration extends ArrIntegration {
  SonarrIntegration();

  @override
  String get id => 'sonarr';
  @override
  MediaKind get kind => MediaKind.show;
  @override
  String get noun => 'series';
  @override
  String get missingSearchCommand => 'MissingEpisodeSearch';

  @override
  Future<List<MediaHit>> lookup(ServiceApi api, String term) async => [
    for (final r in (await api.get(
      '/api/v3/series/lookup',
      query: {'term': term},
      timeout: lookupTimeout,
    )).asList)
      _hit(r.asMap),
  ];

  static MediaHit _hit(Map<String, Object?> j) => MediaHit(
    kind: MediaKind.show,
    title: j.str('title'),
    year: j.integer('year') == 0 ? null : j.integer('year'),
    overview: j.strOrNull('overview'),
    posterUrl: ArrClient.poster(j),
    libraryId: j.integer('id') > 0 ? j.integer('id') : null,
    network: j.strOrNull('network'),
    raw: j,
  );

  @override
  Future<void> add(ServiceApi api, MediaHit hit, AddRequest r) => api.post(
    '/api/v3/series',
    body: {
      ...hit.raw,
      'qualityProfileId': r.profileId,
      'rootFolderPath': r.rootFolder,
      'monitored': r.monitored,
      'seasonFolder': true,
      'addOptions': {
        'monitor': r.monitored ? 'all' : 'none',
        'searchForMissingEpisodes': r.searchNow,
        'searchForCutoffUnmetEpisodes': false,
      },
    },
  );

  @override
  Future<List<Upcoming>> upcoming(
    ServiceApi api,
    DateTime from,
    DateTime to,
  ) async => [
    for (final e in (await api.get(
      '/api/v3/calendar',
      query: {
        'start': from.toUtc().toIso8601String(),
        'end': to.toUtc().toIso8601String(),
        'includeSeries': true,
        'unmonitored': false,
      },
    )).asList)
      if (e.asMap.date('airDateUtc') case final airs?)
        Upcoming(
          kind: MediaKind.show,
          title: e.asMap.obj('series').str('title', 'Unknown show'),
          when: airs,
          detail: '${episodeCode(e.asMap)} · ${e.asMap.str('title')}',
          hasFile: e.asMap.boolean('hasFile'),
        ),
  ];

  static String episodeCode(Map<String, Object?> e) =>
      'S${e.integer('seasonNumber').toString().padLeft(2, '0')}'
      'E${e.integer('episodeNumber').toString().padLeft(2, '0')}';

  @override
  Future<List<QueueEntry>> queue(ServiceApi api) async => [
    for (final r in await client(
      api,
    ).queueRecords({'includeSeries': true, 'includeEpisode': true}))
      ArrClient.queueEntry(r, (r) {
        final series = r.obj('series');
        final ep = r.obj('episode');
        return (
          series.isEmpty ? r.str('title') : series.str('title'),
          ep.isEmpty
              ? (series.isEmpty ? null : r.str('title'))
              : '${episodeCode(ep)} · ${ep.str('title')}',
        );
      }),
  ];

  @override
  Future<List<LibraryItem>> library(ServiceApi api) async => [
    for (final s in (await api.get('/api/v3/series')).asList)
      LibraryItem(
        id: s.asMap.integer('id'),
        title: s.asMap.str('title'),
        year: s.asMap.integer('year') == 0 ? null : s.asMap.integer('year'),
        have: s.asMap.obj('statistics').integer('episodeFileCount'),
        total: s.asMap.obj('statistics').integer('episodeCount'),
        size: s.asMap.obj('statistics').integer('sizeOnDisk'),
        monitored: s.asMap.boolean('monitored', true),
        status: s.asMap.strOrNull('status'),
        network: s.asMap.strOrNull('network'),
        posterUrl: ArrClient.poster(s.asMap),
      ),
  ];

  @override
  Future<int> missingCount(ServiceApi api) async => (await api.get(
    '/api/v3/wanted/missing',
    query: {'page': 1, 'pageSize': 1, 'monitored': true},
  )).asMap.integer('totalRecords');

  @override
  Future<void> searchItem(ServiceApi api, int id) =>
      client(api).command('SeriesSearch', {'seriesId': id});

  @override
  Future<void> refreshItem(ServiceApi api, int id) =>
      client(api).command('RefreshSeries', {'seriesId': id});
}
