import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/server/lab_server.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'screens_test.dart' show done, openDetail, pump, settle, svc;

/// A Labrador server as the Go tests pin it down.
Map<String, Object?> serverRoutes({String role = 'member'}) => {
  'GET /api/info': {
    'app': 'labrador-server',
    'name': 'Home',
    'version': '0.1.0',
    'needsSetup': false,
  },
  'POST /api/join': (ApiRequest r) =>
      jsonDecode(r.body!)['code'] == 'GOOD-CODE-1234'
      ? {
          'token': 'lbr_t0k',
          'name': 'Home',
          'member': {'id': 'm2', 'name': 'Phone', 'role': role},
        }
      : const ApiResponse(
          403,
          '{"message":"That invite code isn\'t valid, or it has been used or has expired. Ask for a new one."}',
        ),
  'GET /api/me': {
    'name': 'Home',
    'member': {'id': 'm2', 'name': 'Phone', 'role': role},
  },
  'GET /api/services': {
    'services': [
      {
        'id': 's1',
        'integration': 'sonarr',
        'name': 'Sonarr',
        'addresses': [
          {'url': 'http://nas:8989', 'kind': 'lan'},
        ],
        'hasCredentials': true,
      },
    ],
  },
  'PUT /api/services': {'services': []},
  'GET /proxy/s1/api/v3/queue': {'totalRecords': 0, 'records': []},
  'GET /proxy/s1/api/v3/health': [],
  'GET /proxy/s1/api/v3/wanted/missing': {'totalRecords': 3, 'records': []},
  'GET /proxy/s1/api/v3/calendar': [],
  'GET /proxy/s1/api/v3/series': [],
  'GET /proxy/s1/api/v3/system/status': {'version': '4.0.1'},
  'GET /proxy/s1/ping': {'status': 'OK'},
};

void main() {
  testWidgets('join with an invite: shared services work through the server', (
    t,
  ) async {
    final tr = FakeTransport(serverRoutes());
    final backend = FakeBackend();
    await pump(t, services: [], transport: tr, backend: backend);
    await t.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('joinServer')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('serverUrl')), 'labrador:8470');
    await t.enterText(find.byKey(const ValueKey('serverCode')), 'bad');
    await t.tap(find.byKey(const ValueKey('serverJoin')));
    await settle(t);
    expect(find.textContaining('Ask for a new one'), findsOneWidget);

    await t.enterText(
      find.byKey(const ValueKey('serverCode')),
      'GOOD-CODE-1234',
    );
    await t.tap(find.byKey(const ValueKey('serverJoin')));
    await settle(t);
    expect(find.text('Home'), findsWidgets);
    expect(find.textContaining('Member · 1 shared service'), findsOneWidget);
    final join = tr.calls('POST', '/api/join').last;
    expect(join.url.toString(), 'http://labrador:8470/api/join');

    // Its screens load through the server, which adds the key.
    await t.tap(find.byKey(const ValueKey('nav-home')));
    await settle(t);
    expect(find.byKey(const ValueKey('tile-Sonarr')), findsOneWidget);
    await openDetail(t, 's1');
    final q = tr.calls('GET', '/proxy/s1/api/v3/queue');
    expect(q, isNotEmpty);
    expect(q.first.url.host, 'labrador');
    expect(q.first.headers[labTokenHeader], 'lbr_t0k');
    expect(q.first.headers.containsKey('X-Api-Key'), isFalse);
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('sharedNote')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.byKey(const ValueKey('sharedNote')), findsOneWidget);
    expect(find.byTooltip('Edit'), findsNothing);
    expect(find.text('Remove service'), findsNothing);

    // Its web UI opens through the server's relay with the device token,
    // which the web view can't send itself.
    await t.ensureVisible(find.byKey(const ValueKey('openWebUi')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('openWebUi')));
    await settle(t);
    final fwd = backend.forwarded.last;
    expect(fwd.target, 'http://labrador:8470/proxy/s1');
    expect(fwd.headers, {labTokenHeader: 'lbr_t0k'});
    await done(t);
  });

  testWidgets('admin shares services: keys go to the server only', (t) async {
    final tr = FakeTransport(serverRoutes(role: 'admin'));
    final radarr = svc('r1', 'radarr', 'Radarr', 'http://nas:7878');
    final qbit = svc(
      'q1',
      'qbittorrent',
      'qBittorrent',
      'http://nas:8080',
    ).copyWith(options: {'username': 'admin'});
    await pump(t, services: [radarr, qbit], transport: tr);
    await t.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('joinServer')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('serverUrl')), 'labrador');
    await t.enterText(
      find.byKey(const ValueKey('serverCode')),
      'GOOD-CODE-1234',
    );
    await t.tap(find.byKey(const ValueKey('serverJoin')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('shareServices')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('shareSave')));
    await settle(t);
    final put = jsonDecode(tr.calls('PUT', '/api/services').single.body!);
    expect((put['services'] as List).map((s) => (s as Map)['id']), [
      'r1',
      'q1',
    ]);
    expect(put['credentials'], {
      'r1': {
        'headers': {'X-Api-Key': 'key-r1'},
      },
      'q1': {
        'login': {
          'path': '/api/v2/auth/login',
          'fields': {'username': 'admin', 'password': 'key-q1'},
        },
      },
    });
    await done(t);
  });

  test('credentials for each sign-in scheme', () {
    expect(serverCredentials(manifestFor('sabnzbd'), 'k'), {
      'query': {'apikey': 'k'},
    });
    expect(serverCredentials(manifestFor('docker'), 'k'), isNull);
    expect(serverCredentials(manifestFor('sonarr'), ''), isNull);
    expect(
      serverCredentials(
        manifestFor('proxmox'),
        's3cret',
        username: 'root@pam!lab',
      ),
      {
        'headers': {'Authorization': 'PVEAPIToken=root@pam!lab=s3cret'},
      },
    );
    expect(normalizeServerUrl('nas:8470/'), 'http://nas:8470');
    expect(
      const LabServerLink(
        url: 'http://nas:8470',
        name: 'Home',
        role: 'admin',
        memberId: 'm1',
      ).proxyUrl('s1'),
      'http://nas:8470/proxy/s1',
    );
  });

  test('a shared service and the server link survive a save', () {
    final cfg = AppConfig(
      server: const LabServerLink(
        url: 'http://nas:8470',
        name: 'Home',
        role: 'viewer',
        memberId: 'm9',
      ),
      services: [
        svc('s1', 'sonarr', 'Sonarr', 'http://nas:8989').copyWith(shared: true),
      ],
    );
    final back = AppConfig.fromJson(jsonDecode(jsonEncode(cfg.toJson())));
    expect(back.server!.role, 'viewer');
    expect(back.services.single.shared, isTrue);
  });
}
