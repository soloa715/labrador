import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'screens_test.dart' show done, openDetail, pump, settle, svc;

final pihole = svc('ph1', 'pihole', 'Pi-hole', 'http://dns:80');
final adguard = svc(
  'ag1',
  'adguard-home',
  'AdGuard Home',
  'http://dns:3000',
).copyWith(options: {'username': 'admin'});

/// Pi-hole 6 as recorded: 401 until signed in, then X-FTL-SID.
Map<String, Object?> piholeRoutes({bool blocking = true}) {
  var on = blocking;
  bool authed(ApiRequest r) => r.headers['X-FTL-SID'] == 'sid1';
  ApiResponse denied() => const ApiResponse(
    401,
    '{"error":{"key":"unauthorized","message":"Unauthorized"}}',
  );
  return {
    'POST /api/auth': (ApiRequest r) =>
        (jsonDecode(r.body!) as Map)['password'] == 'key-ph1'
        ? {
            'session': {'valid': true, 'sid': 'sid1', 'validity': 1800},
          }
        : const ApiResponse(401, '{"session":{"valid":false}}'),
    'GET /api/stats/summary': (ApiRequest r) => authed(r)
        ? {
            'queries': {'total': 48210, 'blocked': 6120},
            'clients': {'active': 14, 'total': 20},
            'gravity': {'domains_being_blocked': 152000},
          }
        : denied(),
    'GET /api/dns/blocking': (ApiRequest r) => authed(r)
        ? {'blocking': on ? 'enabled' : 'disabled', 'timer': on ? null : 299.5}
        : denied(),
    'GET /api/stats/top_domains': (ApiRequest r) => authed(r)
        ? {
            'domains': [
              {'domain': 'ads.example.com', 'count': 900},
            ],
          }
        : denied(),
    'POST /api/dns/blocking': (ApiRequest r) {
      if (!authed(r)) return denied();
      on = (jsonDecode(r.body!) as Map)['blocking'] as bool;
      return {'blocking': on ? 'enabled' : 'disabled'};
    },
  };
}

final plex = svc('px1', 'plex', 'Plex', 'http://nas:32400');

Map<String, Object?> plexRoutes() => {
  'GET /library/sections': {
    'MediaContainer': {
      'Directory': [
        {'key': '1', 'title': 'Movies', 'type': 'movie'},
        {'key': '2', 'title': 'TV Shows', 'type': 'show', 'refreshing': true},
      ],
    },
  },
  'GET /library/sections/1/all': {
    'MediaContainer': {'size': 0, 'totalSize': 812},
  },
  'GET /library/sections/2/all': {
    'MediaContainer': {'size': 0, 'totalSize': 64},
  },
  'GET /status/sessions': {
    'MediaContainer': {
      'size': 1,
      'Metadata': [
        {
          'title': 'Pilot',
          'grandparentTitle': 'Severance',
          'type': 'episode',
          'viewOffset': 600000,
          'duration': 3000000,
          'User': {'title': 'maya'},
          'Player': {'title': 'Living room TV', 'state': 'playing'},
        },
      ],
    },
  },
  'GET /library/recentlyAdded': {
    'MediaContainer': {
      'Metadata': [
        {'title': 'Arrival', 'type': 'movie', 'year': 2016},
      ],
    },
  },
  'GET /library/sections/1/refresh': null,
};

final immich = svc('im1', 'immich', 'Immich', 'http://nas:2283');
final nextcloud = svc(
  'nc1',
  'nextcloud',
  'Nextcloud',
  'https://cloud.home',
).copyWith(options: {'username': 'maya'});
final kuma = svc('uk1', 'uptime-kuma', 'Uptime Kuma', 'http://nas:3001');
final seerr = svc('se1', 'seerr', 'Seerr', 'http://nas:5055');

const kumaMetrics = '''
# HELP monitor_status Monitor Status (1 = UP, 0= DOWN, 2= PENDING, 3= MAINTENANCE)
# TYPE monitor_status gauge
monitor_status{monitor_name="Jellyfin",monitor_type="http",monitor_url="http://nas:8096",monitor_hostname="null",monitor_port="null"} 1
monitor_status{monitor_name="NAS ping",monitor_type="ping",monitor_url="https://",monitor_hostname="10.0.0.2",monitor_port="null"} 0
monitor_response_time{monitor_name="Jellyfin",monitor_type="http",monitor_url="http://nas:8096",monitor_hostname="null",monitor_port="null"} 42
monitor_cert_days_remaining{monitor_name="Jellyfin",monitor_type="http",monitor_url="http://nas:8096",monitor_hostname="null",monitor_port="null"} 61
''';

void main() {
  testWidgets('Immich: counts, disk and a paused job', (t) async {
    final tr = FakeTransport({
      'GET /api/server/storage': {
        'diskUseRaw': 600 * 1024 * 1024 * 1024,
        'diskSizeRaw': 1000 * 1024 * 1024 * 1024,
      },
      'GET /api/server/statistics': {
        'photos': 25310,
        'videos': 812,
        'usage': 410 * 1024 * 1024 * 1024,
      },
      'GET /api/jobs': {
        'thumbnailGeneration': {
          'jobCounts': {'active': 1, 'waiting': 120, 'failed': 0},
          'queueStatus': {'isActive': true, 'isPaused': false},
        },
        'smartSearch': {
          'jobCounts': {'active': 0, 'waiting': 0, 'failed': 0},
          'queueStatus': {'isActive': false, 'isPaused': false},
        },
      },
      'PUT /api/jobs/thumbnailGeneration': null,
    });
    await pump(t, services: [immich], transport: tr);
    await settle(t);
    expect(find.text('25.3k'), findsOneWidget); // Home tile
    await openDetail(t, 'im1');
    expect(find.text('25310'), findsOneWidget);
    expect(find.text('1 running · 120 waiting'), findsOneWidget);
    expect(find.text('Smart search'), findsNothing);
    await t.tap(find.byKey(const ValueKey('immichJob-thumbnailGeneration')));
    await settle(t);
    expect(
      jsonDecode(tr.calls('PUT', '/api/jobs/thumbnailGeneration').single.body!),
      {'command': 'pause', 'force': false},
    );
    await done(t);
  });

  testWidgets('Nextcloud: a non-admin sees their quota, and maintenance', (
    t,
  ) async {
    final tr = FakeTransport({
      'GET /status.php': {
        'installed': true,
        'maintenance': true,
        'versionstring': '32.0.2',
      },
      'GET /ocs/v2.php/cloud/user': {
        'ocs': {
          'data': {
            'quota': {
              'used': 2 * 1024 * 1024 * 1024,
              'total': 10 * 1024 * 1024 * 1024,
            },
          },
        },
      },
      'GET /ocs/v2.php/apps/serverinfo/api/v1/info': const ApiResponse(403, ''),
    });
    await pump(t, services: [nextcloud], transport: tr);
    await openDetail(t, 'nc1');
    expect(find.textContaining('Maintenance mode is on'), findsOneWidget);
    expect(find.text('You use 2.0 GB of 10.0 GB'), findsOneWidget);
    expect(find.textContaining('admin’s app password'), findsOneWidget);
    final r = tr.calls('GET', '/ocs/v2.php/cloud/user').first;
    expect(r.headers['OCS-APIRequest'], 'true');
    expect(
      r.headers['Authorization'],
      'Basic ${base64.encode(utf8.encode('maya:key-nc1'))}',
    );
    await done(t);
  });

  testWidgets('Uptime Kuma: down monitors first, from /metrics', (t) async {
    final tr = FakeTransport({
      'GET /metrics': const ApiResponse(200, kumaMetrics),
    });
    await pump(t, services: [kuma], transport: tr);
    await openDetail(t, 'uk1');
    final down = t.getTopLeft(find.text('NAS ping')).dy;
    final up = t.getTopLeft(find.text('Jellyfin')).dy;
    expect(down, lessThan(up));
    expect(find.text('10.0.0.2'), findsOneWidget);
    expect(
      find.text('http://nas:8096 · 42 ms · Certificate: 61 days left'),
      findsOneWidget,
    );
    expect(
      tr.calls('GET', '/metrics').first.headers['Authorization'],
      'Basic ${base64.encode(utf8.encode(':key-uk1'))}',
    );
    await done(t);
  });

  testWidgets('Seerr: approve a pending request, request a show', (t) async {
    final tr = FakeTransport({
      'GET /api/v1/request/count': {
        'pending': 1,
        'processing': 2,
        'available': 9,
      },
      'GET /api/v1/request': {
        'results': [
          {
            'id': 7,
            'status': 2,
            'type': 'movie',
            'media': {'tmdbId': 603, 'status': 5},
            'requestedBy': {'displayName': 'sam'},
          },
          {
            'id': 8,
            'status': 1,
            'type': 'tv',
            'media': {'tmdbId': 95396, 'status': 2},
            'requestedBy': {'displayName': 'maya'},
          },
        ],
      },
      'GET /api/v1/movie/603': {
        'title': 'The Matrix',
        'releaseDate': '1999-03-30',
      },
      'GET /api/v1/tv/95396': {
        'name': 'Severance',
        'firstAirDate': '2022-02-17',
      },
      'POST /api/v1/request/8/approve': null,
      'GET /api/v1/search': {
        'results': [
          {
            'id': 1399,
            'mediaType': 'tv',
            'name': 'Game of Thrones',
            'firstAirDate': '2011-04-17',
          },
          {'id': 5, 'mediaType': 'person', 'name': 'Someone'},
        ],
      },
      'POST /api/v1/request': null,
    });
    await pump(t, services: [seerr], transport: tr);
    await openDetail(t, 'se1');
    final pending = t.getTopLeft(find.text('Severance (2022)')).dy;
    expect(pending, lessThan(t.getTopLeft(find.text('The Matrix (1999)')).dy));
    expect(find.text('Movie · by sam · Available'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('seerrApprove-8')));
    await settle(t);
    expect(tr.calls('POST', '/api/v1/request/8/approve'), hasLength(1));

    await t.tap(find.byKey(const ValueKey('seerrRequest')));
    await settle(t);
    await t.enterText(
      find.byKey(const ValueKey('seerrQuery')),
      'game of thrones',
    );
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t);
    expect(
      tr.calls('GET', '/api/v1/search').single.url.toString(),
      endsWith('/api/v1/search?query=game%20of%20thrones&page=1'),
    );
    expect(find.text('Someone'), findsNothing);
    await t.tap(find.byKey(const ValueKey('seerrAsk-1399')));
    await settle(t);
    expect(jsonDecode(tr.calls('POST', '/api/v1/request').single.body!), {
      'mediaType': 'tv',
      'mediaId': 1399,
      'seasons': 'all',
    });
    await done(t);
  });

  testWidgets('Plex: streams, libraries with scan, recently added', (t) async {
    final tr = FakeTransport(plexRoutes());
    await pump(t, services: [plex], transport: tr);
    await openDetail(t, 'px1');
    expect(find.text('Severance · Pilot'), findsOneWidget);
    expect(find.text('maya · Living room TV · Direct'), findsOneWidget);
    expect(find.text('812 movies'), findsOneWidget);
    expect(find.text('Scanning…'), findsOneWidget);
    expect(find.text('Arrival'), findsOneWidget);
    expect(
      tr.calls('GET', '/status/sessions').first.headers['X-Plex-Token'],
      'key-px1',
    );
    await t.tap(find.byKey(const ValueKey('plexScan-1')));
    await settle(t);
    expect(tr.calls('GET', '/library/sections/1/refresh'), hasLength(1));
    await done(t);
  });

  testWidgets('Pi-hole: signs in, shows today, pauses for 5 minutes', (
    t,
  ) async {
    final tr = FakeTransport(piholeRoutes());
    await pump(t, services: [pihole], transport: tr);
    await settle(t);
    expect(find.text('12.7%'), findsOneWidget); // Home tile
    await openDetail(t, 'ph1');
    expect(find.text('48k'), findsWidgets);
    expect(find.text('152k'), findsOneWidget);
    expect(find.text('ads.example.com'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('blocker-pause5m')));
    await settle(t);
    final post = tr.calls('POST', '/api/dns/blocking').single;
    expect(jsonDecode(post.body!), {'blocking': false, 'timer': 300});
    expect(find.text('Blocking paused for 5 min'), findsOneWidget);
    await settle(t);
    expect(find.byKey(const ValueKey('blocker-on')), findsOneWidget);
    await done(t);
  });

  testWidgets('AdGuard Home: basic auth, resumes protection', (t) async {
    final tr = FakeTransport({
      'GET /control/status': {
        'protection_enabled': false,
        'protection_disabled_duration': 120000,
        'version': 'v0.107.70',
      },
      'GET /control/stats': {
        'num_dns_queries': 1000,
        'num_blocked_filtering': 90,
        'num_replaced_safebrowsing': 10,
        'top_blocked_domains': [
          {'tracker.example.net': 40},
        ],
        'top_clients': [
          {'192.168.1.5': 300},
        ],
      },
      'POST /control/protection': null,
    });
    await pump(t, services: [adguard], transport: tr);
    await openDetail(t, 'ag1');
    expect(find.textContaining('comes back in 2 min'), findsOneWidget);
    expect(find.text('10.0%'), findsWidgets);
    expect(find.text('tracker.example.net'), findsOneWidget);
    final auth = tr
        .calls('GET', '/control/status')
        .first
        .headers['Authorization'];
    expect(auth, 'Basic ${base64.encode(utf8.encode('admin:key-ag1'))}');
    await t.tap(find.byKey(const ValueKey('blocker-on')));
    await settle(t);
    expect(jsonDecode(tr.calls('POST', '/control/protection').single.body!), {
      'enabled': true,
    });
    await done(t);
  });
}
