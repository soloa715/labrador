import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'screens_test.dart' show done, openDetail, pump, settle, svc;

final emby = svc('e1', 'emby', 'Emby', 'http://nas:8096');
final lidarr = svc('l1', 'lidarr', 'Lidarr', 'http://nas:8686');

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
    expect(find.descendant(of: tile, matching: find.text('12')), findsOneWidget);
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
    expect(tr.calls('GET', '/api/v1/queue').first.headers['X-Api-Key'], 'key-l1');
    await done(t);
  });
}
