import '../api.dart';
import '../integration.dart';
import 'arr_client.dart';
import 'arr_integration.dart';

/// Lidarr (API v1): music, by artist.
class LidarrIntegration extends ArrIntegration {
  LidarrIntegration();

  @override
  String get id => 'lidarr';
  @override
  MediaKind get kind => MediaKind.artist;
  @override
  String get noun => 'artist';
  @override
  String get missingSearchCommand => 'MissingAlbumSearch';

  @override
  ArrClient client(ServiceApi api) => ArrClient(api, version: 'v1');

  @override
  Future<List<MediaHit>> lookup(ServiceApi api, String term) async => [
    for (final r in (await api.get(
      '/api/v1/artist/lookup',
      query: {'term': term},
      timeout: lookupTimeout,
    )).asList)
      MediaHit(
        kind: MediaKind.artist,
        title: r.asMap.str('artistName'),
        overview: r.asMap.strOrNull('overview'),
        posterUrl: _image(r.asMap),
        libraryId: r.asMap.integer('id') > 0 ? r.asMap.integer('id') : null,
        network: r.asMap.strOrNull('disambiguation'),
        raw: r.asMap,
      ),
  ];

  /// Lidarr wants a metadata profile too (which release types to
  /// follow); the first one is "Standard".
  @override
  Future<void> add(ServiceApi api, MediaHit hit, AddRequest r) async {
    final meta = (await api.get('/api/v1/metadataprofile')).asList;
    await api.post(
      '/api/v1/artist',
      body: {
        ...hit.raw,
        'qualityProfileId': r.profileId,
        'metadataProfileId': meta.isEmpty ? 1 : meta.first.asMap.integer('id'),
        'rootFolderPath': r.rootFolder,
        'monitored': r.monitored,
        'monitorNewItems': r.monitored ? 'all' : 'none',
        'addOptions': {
          'monitor': r.monitored ? 'all' : 'none',
          'searchForMissingAlbums': r.searchNow,
        },
      },
    );
  }

  @override
  Future<List<Upcoming>> upcoming(
    ServiceApi api,
    DateTime from,
    DateTime to,
  ) async => [
    for (final a in (await api.get(
      '/api/v1/calendar',
      query: {
        'start': from.toUtc().toIso8601String(),
        'end': to.toUtc().toIso8601String(),
        'unmonitored': false,
        'includeArtist': true,
      },
    )).asList)
      if (a.asMap.date('releaseDate') case final d?)
        Upcoming(
          kind: MediaKind.artist,
          title: a.asMap.str('title'),
          when: d,
          detail: a.asMap.obj('artist').strOrNull('artistName'),
          hasFile: a.asMap.obj('statistics').integer('trackFileCount') > 0,
        ),
  ];

  @override
  Future<List<QueueEntry>> queue(ServiceApi api) async => [
    for (final r in await client(
      api,
    ).queueRecords({'includeArtist': true, 'includeAlbum': true}))
      ArrClient.queueEntry(r, (r) {
        final artist = r.obj('artist').str('artistName');
        final album = r.obj('album').str('title');
        if (artist.isEmpty && album.isEmpty) return (r.str('title'), null);
        return (album.isEmpty ? artist : album, artist.isEmpty ? null : artist);
      }),
  ];

  @override
  Future<List<LibraryItem>> library(ServiceApi api) async => [
    for (final a in (await api.get('/api/v1/artist')).asList)
      LibraryItem(
        id: a.asMap.integer('id'),
        title: a.asMap.str('artistName'),
        have: a.asMap.obj('statistics').integer('trackFileCount'),
        total: a.asMap.obj('statistics').integer('totalTrackCount'),
        size: a.asMap.obj('statistics').integer('sizeOnDisk'),
        monitored: a.asMap.boolean('monitored', true),
        status: a.asMap.strOrNull('status'),
        network: a.asMap.strOrNull('disambiguation'),
        posterUrl: _image(a.asMap),
      ),
  ];

  @override
  Future<int> missingCount(ServiceApi api) async => (await api.get(
    '/api/v1/wanted/missing',
    query: {'page': 1, 'pageSize': 1, 'monitored': true},
  )).asMap.integer('totalRecords');

  @override
  Future<void> searchItem(ServiceApi api, int id) =>
      client(api).command('ArtistSearch', {'artistId': id});

  @override
  Future<void> refreshItem(ServiceApi api, int id) =>
      client(api).command('RefreshArtist', {'artistId': id});

  /// Lidarr calls artist pictures "poster" too, with "fanart" and
  /// "banner"; take the poster, then anything with a remote URL.
  static String? _image(Map<String, Object?> j) {
    final poster = ArrClient.poster(j);
    if (poster != null) return poster;
    for (final i in j.list('images')) {
      if (i.asMap['remoteUrl'] case final String u) return u;
    }
    return null;
  }
}
