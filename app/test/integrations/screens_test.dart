import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/app.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/state/providers.dart';
import 'package:labrador/ui/service_detail.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

ServiceInstance svc(String id, String integration, String name, String url) =>
    ServiceInstance(
      id: id,
      integrationId: integration,
      name: name,
      addresses: [ServiceAddress(url)],
    );

final sonarr = svc('s1', 'sonarr', 'Sonarr', 'http://nas:8989');
final radarr = svc('r1', 'radarr', 'Radarr', 'http://nas:7878');
final prowlarr = svc('p1', 'prowlarr', 'Prowlarr', 'http://nas:9696');
final jellyfin = svc('j1', 'jellyfin', 'Jellyfin', 'http://nas:8096');
final ha = svc('h1', 'home-assistant', 'Home Assistant', 'http://ha:8123');

/// What a busy Sonarr and Radarr answer (shapes as recorded from Sonarr 4
/// and Radarr 7; see test/contract for the live checks).
Map<String, Object?> arrRoutes() {
  final soon = DateTime.now().add(const Duration(days: 1)).toUtc();
  return {
    'GET /api/v3/queue': (ApiRequest r) =>
        r.url.queryParameters['pageSize'] == '1'
        ? {'totalRecords': 1, 'records': []}
        : r.url.port == 8989
        ? {
            'totalRecords': 1,
            'records': [
              {
                'id': 41,
                'title': 'Severance.S02E03.1080p.WEB',
                'status': 'downloading',
                'trackedDownloadStatus': 'ok',
                'trackedDownloadState': 'downloading',
                'size': 2000000000,
                'sizeleft': 500000000,
                'timeleft': '00:04:10',
                'downloadClient': 'qBittorrent',
                'series': {'title': 'Severance'},
                'episode': {
                  'seasonNumber': 2,
                  'episodeNumber': 3,
                  'title': 'Who Is Alive?',
                },
              },
            ],
          }
        : {'totalRecords': 0, 'records': []},
    'GET /api/v3/health': (ApiRequest r) => r.url.port == 8989
        ? [
            {
              'source': 'IndexerStatusCheck',
              'type': 'warning',
              'message': 'Indexers unavailable due to failures: NZBgeek',
            },
          ]
        : [],
    'GET /api/v3/wanted/missing': {'totalRecords': 12, 'records': []},
    'GET /api/v3/calendar': (ApiRequest r) => r.url.port == 8989
        ? [
            {
              'seasonNumber': 1,
              'episodeNumber': 4,
              'title': 'Pilot Light',
              'airDateUtc': soon.toIso8601String(),
              'hasFile': false,
              'series': {'title': 'The Testing Show'},
            },
          ]
        : [
            {
              'title': 'A Test Movie',
              'year': 2026,
              'digitalRelease': soon.toIso8601String(),
              'hasFile': false,
            },
          ],
    'GET /api/v3/series': [
      {
        'id': 1,
        'title': 'Severance',
        'year': 2022,
        'monitored': true,
        'statistics': {
          'episodeFileCount': 15,
          'episodeCount': 19,
          'sizeOnDisk': 30000000000,
        },
      },
    ],
    'GET /api/v3/movie': [
      {
        'id': 3,
        'title': 'Big Buck Bunny',
        'year': 2008,
        'hasFile': true,
        'monitored': true,
        'sizeOnDisk': 8000000000,
      },
    ],
    'GET /api/v3/series/lookup': [
      {
        'title': 'Severance',
        'year': 2022,
        'tvdbId': 371980,
        'id': 1,
        'network': 'Apple TV+',
      },
      {
        'title': 'The Expanse',
        'year': 2015,
        'tvdbId': 280619,
        'network': 'Prime Video',
        'overview': 'A thriller set two hundred years in the future.',
        'seasons': [
          {'seasonNumber': 1, 'monitored': true},
        ],
      },
    ],
    'GET /api/v3/movie/lookup': [
      {'title': 'The Expanse: A Fan Film', 'year': 2019, 'tmdbId': 1},
    ],
    'GET /api/v3/qualityprofile': [
      {'id': 1, 'name': 'Any'},
      {'id': 4, 'name': 'HD-1080p'},
    ],
    'GET /api/v3/rootfolder': [
      {'id': 1, 'path': '/tv', 'freeSpace': 1099511627776},
    ],
    'POST /api/v3/series': (ApiRequest r) => jsonDecode(r.body!),
    'POST /api/v3/command': {'id': 1},
    'DELETE /api/v3/queue/41': null,
  };
}

Future<ProviderContainer> pump(
  WidgetTester t, {
  required List<ServiceInstance> services,
  required FakeTransport transport,
  Size size = const Size(1200, 900),
  Map<String, String> keys = const {},
  FakeBackend? backend,
  AppConfig? config,
  MemorySecretStore? secrets,
  List<Override> extra = const [],
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  secrets ??= MemorySecretStore();
  for (final s in services) {
    await secrets.write(s.secretKey, keys[s.id] ?? 'key-${s.id}');
  }
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...overridesFor(
          config: config ?? AppConfig(onboarded: true, services: services),
          secrets: secrets,
          transport: transport,
          backend: backend,
          health: {
            for (final s in services) s.id: healthy(s.addresses.first.url),
          },
        ),
        ...extra,
      ],
      child: const LabradorApp(),
    ),
  );
  await t.pump();
  return ProviderScope.containerOf(t.element(find.byType(LabradorApp)));
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> openDetail(WidgetTester t, String id) async {
  final ctx = t.element(find.byType(Scaffold).first);
  openServiceDetail(ctx, id);
  await settle(t);
}

Future<void> done(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
}

void main() {
  testWidgets('Home tiles show live numbers from the integration', (t) async {
    await pump(t, services: [sonarr], transport: FakeTransport(arrRoutes()));
    await settle(t);
    final tile = find.byKey(const ValueKey('tile-Sonarr'));
    expect(
      find.descendant(of: tile, matching: find.text('Downloading')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tile, matching: find.text('12')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tile, matching: find.text('Issue')),
      findsOneWidget,
    );
    await done(t);
  });

  testWidgets('Sonarr: queue, health, upcoming, library; remove from queue', (
    t,
  ) async {
    final tr = FakeTransport(arrRoutes());
    await pump(t, services: [sonarr], transport: tr);
    await openDetail(t, 's1');
    expect(
      find.text('Indexers unavailable due to failures: NZBgeek'),
      findsOneWidget,
    );
    expect(find.text('Severance'), findsWidgets);
    expect(find.textContaining('S02E03 · Who Is Alive?'), findsOneWidget);
    expect(find.textContaining('75%'), findsOneWidget);
    expect(find.text('The Testing Show'), findsOneWidget);
    expect(find.text('Next 7 days'), findsOneWidget);

    await t.ensureVisible(find.byTooltip('Remove'));
    await t.tap(find.byTooltip('Remove'));
    await settle(t);
    await t.tap(find.text('Remove and blocklist'));
    await settle(t);
    final del = tr.calls('DELETE', '/api/v3/queue/41').single;
    expect(del.url.queryParameters['blocklist'], 'true');
    expect(del.url.queryParameters['removeFromClient'], 'true');
    await done(t);
  });

  testWidgets('Sonarr: search and add a show', (t) async {
    final tr = FakeTransport(arrRoutes());
    await pump(t, services: [sonarr], transport: tr);
    await openDetail(t, 's1');
    await t.tap(find.byKey(const ValueKey('add-sonarr')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('addSearch')), 'expanse');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t);
    expect(
      find.text('In library'),
      findsOneWidget,
      reason: 'Severance has an id',
    );
    await t.tap(find.byKey(const ValueKey('addHit-The Expanse')));
    await settle(t);
    // Pick the second quality profile.
    await t.tap(find.byKey(const ValueKey('addProfile')));
    await settle(t);
    await t.tap(find.text('HD-1080p').last);
    await settle(t);
    await t.tap(find.byKey(const ValueKey('addConfirm')));
    await settle(t);
    final body =
        jsonDecode(tr.calls('POST', '/api/v3/series').single.body!) as Map;
    expect(body['tvdbId'], 280619);
    expect(body['qualityProfileId'], 4);
    expect(body['rootFolderPath'], '/tv');
    expect(body['seasons'], isNotEmpty);
    expect(body['addOptions'], {
      'monitor': 'all',
      'searchForMissingEpisodes': true,
      'searchForCutoffUnmetEpisodes': false,
    });
    expect(find.textContaining('Added The Expanse'), findsOneWidget);
    await done(t);
  });

  testWidgets('Media tab: unified search, this week, downloading', (t) async {
    final routes = arrRoutes()
      ..['GET /Items'] = {
        'Items': [
          {'Name': 'The Expanse', 'Type': 'Series', 'ProductionYear': 2015},
        ],
      };
    await pump(
      t,
      services: [sonarr, radarr, jellyfin],
      transport: FakeTransport(routes),
    );
    await t.tap(find.byKey(const ValueKey('nav-media')));
    await settle(t);
    expect(find.text('This week'), findsOneWidget);
    expect(find.text('The Testing Show'), findsOneWidget);
    expect(find.text('A Test Movie (2026)'), findsOneWidget);
    expect(find.textContaining('S02E03'), findsOneWidget);

    await t.enterText(find.byKey(const ValueKey('mediaSearch')), 'expanse');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t);
    expect(find.text('On Jellyfin'), findsOneWidget);
    expect(find.text('Available'), findsOneWidget);
    expect(find.text('The Expanse (2015)'), findsNWidgets(2));
    expect(find.text('The Expanse: A Fan Film (2019)'), findsOneWidget);
    await done(t);
  });

  testWidgets('a service without its key says where to find it', (t) async {
    await pump(
      t,
      services: [sonarr],
      transport: FakeTransport(arrRoutes()),
      keys: {'s1': ''},
    );
    await openDetail(t, 's1');
    expect(
      find.textContaining('Settings > General > Security > API Key'),
      findsWidgets,
    );
    await done(t);
  });

  testWidgets('Jellyfin: who is watching, and stop a stream', (t) async {
    final tr = FakeTransport({
      'GET /Sessions': [
        {
          'Id': 'sess1',
          'UserName': 'mum',
          'Client': 'Jellyfin Android TV',
          'DeviceName': 'Living room TV',
          'NowPlayingItem': {
            'Name': 'Who Is Alive?',
            'SeriesName': 'Severance',
            'Type': 'Episode',
            'ParentIndexNumber': 2,
            'IndexNumber': 3,
            'RunTimeTicks': 30000000000,
          },
          'PlayState': {'PositionTicks': 15000000000, 'IsPaused': false},
          'TranscodingInfo': {
            'IsVideoDirect': false,
            'TranscodeReasons': ['VideoCodecNotSupported'],
          },
        },
        {'Id': 'idle', 'UserName': 'dad', 'Client': 'Web'},
      ],
      'GET /Items/Counts': {
        'MovieCount': 120,
        'SeriesCount': 30,
        'EpisodeCount': 900,
      },
      'GET /Library/VirtualFolders': [
        {'Name': 'Movies', 'CollectionType': 'movies'},
      ],
      'GET /Items': {'Items': []},
      'GET /System/Info': {'Version': '10.11.0', 'HasPendingRestart': true},
      'GET /System/ActivityLog/Entries': {'Items': []},
      'POST /Sessions/sess1/Playing/Stop': null,
    });
    await pump(t, services: [jellyfin], transport: tr);
    await settle(t);
    final tile = find.byKey(const ValueKey('tile-Jellyfin'));
    expect(
      find.descendant(of: tile, matching: find.text('Stream')),
      findsOneWidget,
    );
    await openDetail(t, 'j1');
    expect(find.text('Restart needed'), findsOneWidget);
    expect(find.text('Severance'), findsOneWidget);
    expect(find.textContaining('S02E03 · Who Is Alive?'), findsOneWidget);
    expect(
      find.textContaining(
        'Transcoding · video codec not supported · 25:00 / 50:00',
      ),
      findsOneWidget,
    );
    expect(find.text('120'), findsWidgets);
    expect(
      tr.requests.first.headers['Authorization'],
      contains('Token="key-j1"'),
    );
    await t.tap(find.byKey(const ValueKey('stop-sess1')));
    await settle(t);
    await t.tap(find.widgetWithText(OutlinedButton, 'Stop'));
    await settle(t);
    expect(tr.calls('POST', '/Sessions/sess1/Playing/Stop'), hasLength(1));
    await done(t);
  });

  testWidgets('Home Assistant: pin entities, control them from Home', (
    t,
  ) async {
    final states = [
      {
        'entity_id': 'light.porch',
        'state': 'on',
        'attributes': {'friendly_name': 'Porch light'},
      },
      {
        'entity_id': 'lock.front_door',
        'state': 'locked',
        'attributes': {'friendly_name': 'Front door'},
      },
      {
        'entity_id': 'sensor.outside',
        'state': '4.5',
        'attributes': {'friendly_name': 'Outside', 'unit_of_measurement': '°C'},
      },
    ];
    final tr = FakeTransport({
      'GET /api/states': states,
      'GET /api/config': {'location_name': 'Our house', 'version': '2026.12.1'},
      'POST /api/services/light/turn_off': [],
      'POST /api/services/lock/unlock': [],
    });
    final c = await pump(t, services: [ha], transport: tr);
    await openDetail(t, 'h1');
    expect(find.text('Our house'), findsOneWidget);
    expect(find.text('Lights on'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('haAllEntities')));
    await settle(t);
    expect(
      find.text('Outside'),
      findsNothing,
      reason: 'sensors hidden by default',
    );
    await t.tap(find.text('Controls'));
    await settle(t);
    expect(find.text('4.5 °C'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pin-light.porch')));
    await t.tap(find.byKey(const ValueKey('pin-lock.front_door')));
    await settle(t);
    expect(
      c.read(configProvider).services.single.stringList('pinnedEntities'),
      ['light.porch', 'lock.front_door'],
    );
    // Back to Home: the pinned card is there with working controls.
    t
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((r) => r.isFirst);
    await settle(t);
    final card = find.byKey(const ValueKey('haPinned-h1'));
    expect(card, findsOneWidget);
    await t.tap(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('ha-light.porch')),
      ),
    );
    await settle(t);
    final off = tr.calls('POST', '/api/services/light/turn_off').single;
    expect(jsonDecode(off.body!), {'entity_id': 'light.porch'});
    // Unlocking asks first.
    await t.tap(find.descendant(of: card, matching: find.text('Unlock')));
    await settle(t);
    expect(find.text('Unlock Front door?'), findsOneWidget);
    await t.tap(find.widgetWithText(OutlinedButton, 'Unlock').last);
    await settle(t);
    expect(tr.calls('POST', '/api/services/lock/unlock'), hasLength(1));
    await done(t);
  });

  testWidgets('Prowlarr: indexers, disable one', (t) async {
    final tr = FakeTransport({
      'GET /api/v1/indexer': [
        {'id': 1, 'name': 'NZBgeek', 'enable': true, 'protocol': 'usenet'},
        {'id': 2, 'name': '1337x', 'enable': true, 'protocol': 'torrent'},
      ],
      'GET /api/v1/indexerstatus': [
        {
          'indexerId': 2,
          'disabledTill': DateTime.now()
              .add(const Duration(hours: 1))
              .toUtc()
              .toIso8601String(),
        },
      ],
      'GET /api/v1/indexerstats': {
        'indexers': [
          {'indexerId': 1, 'numberOfQueries': 40, 'numberOfGrabs': 3},
        ],
      },
      'GET /api/v1/health': [],
      'GET /api/v1/applications': [
        {'name': 'Sonarr', 'syncLevel': 'fullSync'},
      ],
      'GET /api/v1/indexer/1': {
        'id': 1,
        'name': 'NZBgeek',
        'enable': true,
        'fields': [],
      },
      'PUT /api/v1/indexer/1': (ApiRequest r) => jsonDecode(r.body!),
    });
    await pump(t, services: [prowlarr], transport: tr);
    await settle(t);
    final tile = find.byKey(const ValueKey('tile-Prowlarr'));
    expect(
      find.descendant(of: tile, matching: find.text('Failing')),
      findsOneWidget,
    );
    await openDetail(t, 'p1');
    expect(find.textContaining('40 queries · 3 grabs'), findsOneWidget);
    expect(find.text('Full sync'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('indexer-1')));
    await settle(t);
    final put = tr.calls('PUT', '/api/v1/indexer/1').single;
    expect(jsonDecode(put.body!), containsPair('enable', false));
    expect(jsonDecode(put.body!), containsPair('fields', []));
    await done(t);
  });
}
