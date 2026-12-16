import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'screens_test.dart' show done, openDetail, pump, settle, svc;

final emby = svc('e1', 'emby', 'Emby', 'http://nas:8096');
final lidarr = svc('l1', 'lidarr', 'Lidarr', 'http://nas:8686');
final bazarr = svc('b1', 'bazarr', 'Bazarr', 'http://nas:6767');
final navidrome = svc(
  'n1',
  'navidrome',
  'Navidrome',
  'http://nas:4533',
).copyWith(options: {'username': 'mum'});
final abs = svc('a1', 'audiobookshelf', 'Audiobookshelf', 'http://nas:13378');

Map<String, Object?> subsonic(Map<String, Object?> body) => {
  'subsonic-response': {'status': 'ok', 'version': '1.16.1', ...body},
};

Map<String, Object?> lidarrRoutes() => {
  'GET /api/v1/queue': {
    'totalRecords': 1,
    'records': [
      {
        'id': 7,
        'title': 'Daft.Punk-Discovery-FLAC',
        'status': 'downloading',
        'size': 400,
        'sizeleft': 100,
        'trackedDownloadStatus': 'ok',
        'artist': {'artistName': 'Daft Punk'},
        'album': {'title': 'Discovery'},
      },
    ],
  },
  'GET /api/v1/health': [],
  'GET /api/v1/wanted/missing': {'totalRecords': 12, 'records': []},
  'GET /api/v1/calendar': [
    {
      'title': 'New Album',
      'releaseDate': DateTime.now()
          .add(const Duration(days: 2))
          .toUtc()
          .toIso8601String(),
      'artist': {'artistName': 'Justice'},
      'statistics': {'trackFileCount': 0},
    },
  ],
  'GET /api/v1/artist': [
    {
      'id': 1,
      'artistName': 'Daft Punk',
      'monitored': true,
      'status': 'ended',
      'statistics': {
        'trackFileCount': 30,
        'totalTrackCount': 40,
        'sizeOnDisk': 1 << 30,
      },
      'images': [],
    },
  ],
  'GET /api/v1/system/status': {'version': '2.9.0'},
  'POST /api/v1/command': {'id': 1},
};

void main() {
  testWidgets('Emby: the Jellyfin screens, signed in with X-Emby-Token', (
    t,
  ) async {
    final tr = FakeTransport({
      'GET /Sessions': [
        {
          'Id': 's1',
          'UserName': 'mum',
          'Client': 'Emby Theater',
          'DeviceName': 'TV',
          'NowPlayingItem': {'Name': 'Arrival', 'Type': 'Movie'},
          'PlayState': {'PositionTicks': 0, 'IsPaused': true},
        },
      ],
      'GET /Items/Counts': {'MovieCount': 55, 'SeriesCount': 9},
      'GET /Library/VirtualFolders': [
        {'Name': 'Films', 'CollectionType': 'movies'},
      ],
      'GET /Items': {'Items': []},
      'GET /System/Info': {'Version': '4.9.1'},
      'GET /System/ActivityLog/Entries': {'Items': []},
    });
    await pump(t, services: [emby], transport: tr);
    await openDetail(t, 'e1');
    expect(find.text('Arrival'), findsOneWidget);
    expect(find.text('55'), findsWidgets);
    expect(find.text('Films'), findsOneWidget);
    final r = tr.calls('GET', '/Sessions').first;
    expect(r.headers['X-Emby-Token'], 'key-e1');
    expect(r.headers.containsKey('Authorization'), isFalse);
    await done(t);
  });

  testWidgets('Lidarr: artists with tracks, albums out soon, the queue', (
    t,
  ) async {
    final tr = FakeTransport(lidarrRoutes());
    await pump(t, services: [lidarr], transport: tr);
    await settle(t);
    final tile = find.byKey(const ValueKey('tile-Lidarr'));
    expect(
      find.descendant(of: tile, matching: find.text('12')),
      findsOneWidget,
    );
    await openDetail(t, 'l1');
    expect(find.text('Discovery'), findsOneWidget);
    expect(find.textContaining('New Album'), findsOneWidget);
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('browse-lidarr')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await t.tap(find.byKey(const ValueKey('browse-lidarr')));
    await settle(t);
    expect(find.textContaining('30/40 tracks'), findsOneWidget);
    expect(
      tr.calls('GET', '/api/v1/queue').first.headers['X-Api-Key'],
      'key-l1',
    );
    await done(t);
  });

  testWidgets('Bazarr: what is missing subtitles, and search for them', (
    t,
  ) async {
    final tr = FakeTransport({
      'GET /api/badges': {'episodes': 4, 'movies': 1, 'providers': 1},
      'GET /api/system/health': {
        'data': [
          {'object': 'OpenSubtitles.com', 'issue': 'Too many requests'},
        ],
      },
      'GET /api/episodes/wanted': {
        'total': 4,
        'data': [
          {
            'seriesTitle': 'Severance',
            'episode_number': '2x03',
            'episodeTitle': 'Who Is Alive?',
            'missing_subtitles': [
              {'name': 'English', 'code2': 'en'},
              {'name': 'Arabic', 'code2': 'ar'},
            ],
          },
        ],
      },
      'GET /api/movies/wanted': {
        'total': 1,
        'data': [
          {
            'title': 'Arrival',
            'missing_subtitles': [
              {'name': 'Hebrew', 'code2': 'he'},
            ],
          },
        ],
      },
      'GET /api/system/tasks': {
        'data': [
          {'job_id': 'wanted_search_missing_subtitles_series'},
          {'job_id': 'wanted_search_missing_subtitles_movies'},
          {'job_id': 'check_health'},
        ],
      },
      'POST /api/system/tasks': null,
    });
    await pump(t, services: [bazarr], transport: tr);
    await openDetail(t, 'b1');
    expect(find.text('Severance'), findsOneWidget);
    expect(find.text('2x03 · Who Is Alive? · English, Arabic'), findsOneWidget);
    expect(find.text('and 3 more'), findsOneWidget);
    expect(find.text('Arrival'), findsOneWidget);
    expect(find.text('OpenSubtitles.com: Too many requests'), findsOneWidget);
    // Not scheduled in this Bazarr, so no button for it.
    expect(find.byKey(const ValueKey('bazarrUpgrade')), findsNothing);
    await t.tap(find.byKey(const ValueKey('bazarrSearchEpisodes')));
    await settle(t);
    final run = tr.calls('POST', '/api/system/tasks').single;
    expect(
      run.url.queryParameters['taskid'],
      'wanted_search_missing_subtitles_series',
    );
    expect(run.headers['X-API-KEY'], 'key-b1');
    await done(t);
  });

  testWidgets('Navidrome: Subsonic sign-in, listeners, scan', (t) async {
    final tr = FakeTransport({
      'GET /rest/getScanStatus': subsonic({
        'scanStatus': {
          'scanning': false,
          'count': 12400,
          'folderCount': 310,
          'lastScan': '2026-12-15T03:00:00Z',
        },
      }),
      'GET /rest/getNowPlaying': subsonic({
        'nowPlaying': {
          'entry': [
            {
              'title': 'Digital Love',
              'artist': 'Daft Punk',
              'username': 'mum',
              'playerName': 'Symfonium',
            },
          ],
        },
      }),
      'GET /rest/getAlbumList2': subsonic({
        'albumList2': {
          'album': [
            {'name': 'Discovery', 'artist': 'Daft Punk'},
          ],
        },
      }),
      'GET /rest/startScan': subsonic({
        'scanStatus': {'scanning': true, 'count': 0},
      }),
    });
    await pump(t, services: [navidrome], transport: tr);
    await openDetail(t, 'n1');
    expect(find.text('12k'), findsWidgets);
    expect(find.text('Digital Love · Daft Punk'), findsOneWidget);
    expect(find.text('Discovery'), findsOneWidget);
    final q = tr.calls('GET', '/rest/getScanStatus').first.url.queryParameters;
    expect(q['u'], 'mum');
    expect(q['p'], 'enc:6b65792d6e31'); // "key-n1"
    expect(q['f'], 'json');
    await t.tap(find.byKey(const ValueKey('navidromeScan')));
    await settle(t);
    expect(tr.calls('GET', '/rest/startScan'), hasLength(1));
    await done(t);
  });

  testWidgets('Navidrome: a wrong password says so', (t) async {
    final tr = FakeTransport({
      'GET /rest/getScanStatus': {
        'subsonic-response': {
          'status': 'failed',
          'error': {'code': 40, 'message': 'Wrong username or password'},
        },
      },
      'GET /rest/getNowPlaying': {
        'subsonic-response': {
          'status': 'failed',
          'error': {'code': 40, 'message': 'Wrong username or password'},
        },
      },
      'GET /rest/getAlbumList2': {
        'subsonic-response': {
          'status': 'failed',
          'error': {'code': 40, 'message': 'Wrong username or password'},
        },
      },
    });
    await pump(t, services: [navidrome], transport: tr);
    await openDetail(t, 'n1');
    expect(find.textContaining('Wrong username or password'), findsWidgets);
    await done(t);
  });

  testWidgets('Audiobookshelf: libraries, listeners, scan', (t) async {
    final tr = FakeTransport({
      'GET /api/libraries': {
        'libraries': [
          {'id': 'lib1', 'name': 'Audiobooks', 'mediaType': 'book'},
          {'id': 'lib2', 'name': 'Podcasts', 'mediaType': 'podcast'},
        ],
      },
      'GET /api/libraries/lib1/stats': {
        'totalItems': 212,
        'totalSize': 50 << 30,
        'totalDuration': 7200000,
      },
      'GET /api/libraries/lib2/stats': {'totalItems': 9, 'totalSize': 0},
      'GET /api/users/online': {
        'usersOnline': [
          {'id': 'u1', 'username': 'dad'},
        ],
        'openSessions': [
          {
            'userId': 'u1',
            'displayTitle': 'Project Hail Mary',
            'displayAuthor': 'Andy Weir',
            'deviceInfo': {'deviceName': 'Pixel'},
          },
        ],
      },
      'POST /api/libraries/lib1/scan': null,
    });
    await pump(t, services: [abs], transport: tr);
    await settle(t);
    final tile = find.byKey(const ValueKey('tile-Audiobookshelf'));
    expect(
      find.descendant(of: tile, matching: find.text('212')),
      findsOneWidget,
    );
    await openDetail(t, 'a1');
    expect(find.text('Project Hail Mary'), findsOneWidget);
    expect(find.text('dad · Andy Weir · Pixel'), findsOneWidget);
    expect(find.textContaining('212 items · 2000 hours'), findsOneWidget);
    expect(find.textContaining('9 podcasts'), findsOneWidget);
    expect(
      tr.calls('GET', '/api/libraries').first.headers['Authorization'],
      'Bearer key-a1',
    );
    await t.tap(find.byKey(const ValueKey('absScan-lib1')));
    await settle(t);
    expect(tr.calls('POST', '/api/libraries/lib1/scan'), hasLength(1));
    await done(t);
  });
}
