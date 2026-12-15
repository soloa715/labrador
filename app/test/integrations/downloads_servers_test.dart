import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/docker/docker.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'screens_test.dart' show done, openDetail, pump, settle, svc;

final qbit = svc(
  'q1',
  'qbittorrent',
  'qBittorrent',
  'http://nas:8080',
).copyWith(options: {'username': 'admin'});
final sab = svc('n1', 'sabnzbd', 'SABnzbd', 'http://nas:8085');
final docker = svc('d1', 'docker', 'Docker', 'http://nas:2375');
final portainer = svc('pt1', 'portainer', 'Portainer', 'http://nas:9000');
final pve = svc(
  'pve1',
  'proxmox',
  'Proxmox',
  'https://pve:8006',
).copyWith(options: {'username': 'root@pam!labrador'});

/// qBittorrent 5 as recorded: 204 on sign-in with a port-named cookie.
Map<String, Object?> qbitRoutes({bool paused = false}) => {
  'POST /api/v2/auth/login': const ApiResponse(
    204,
    '',
    headers: {'set-cookie': 'QBT_SID_8080=abc123; HttpOnly; path=/'},
  ),
  'GET /api/v2/transfer/info': {
    'dl_info_speed': 5 * 1024 * 1024,
    'up_info_speed': 200 * 1024,
    'dl_rate_limit': 0,
    'connection_status': 'firewalled',
  },
  'GET /api/v2/torrents/info': [
    {
      'hash': 'a' * 40,
      'name': 'debian-13.2.0-amd64-netinst.iso',
      'state': paused ? 'stoppedDL' : 'downloading',
      'progress': 0.42,
      'dlspeed': 5 * 1024 * 1024,
      'eta': 95,
      'size': 700 * 1024 * 1024,
      'category': 'linux',
      'num_seeds': 31,
      'num_leechs': 4,
    },
    {
      'hash': 'b' * 40,
      'name': 'Big Buck Bunny',
      'state': 'stalledUP',
      'progress': 1,
      'size': 300 * 1024 * 1024,
      'category': '',
    },
  ],
  'POST /api/v2/torrents/stop': null,
  'POST /api/v2/torrents/delete': null,
  'POST /api/v2/transfer/setDownloadLimit': null,
};

Map<String, Object?> sabRoutes() => {
  'GET /api': (ApiRequest r) => switch (r.url.queryParameters['mode']) {
    'queue' => {
      'queue': {
        'paused': false,
        'kbpersec': '2048.0',
        'speedlimit': '50',
        'speedlimit_abs': '5242880',
        'slots': [
          {
            'nzo_id': 'SABnzbd_nzo_1',
            'filename': 'Severance.S02E03.1080p.WEB',
            'status': 'Downloading',
            'mb': '2000',
            'mbleft': '500',
            'timeleft': '0:04:10',
            'cat': 'tv',
          },
        ],
      },
    },
    'history' => {
      'history': {
        'slots': [
          {
            'nzo_id': 'SABnzbd_nzo_0',
            'name': 'Old.Movie.2001.1080p',
            'status': 'Failed',
            'bytes': 0,
            'fail_message': 'Out of retention',
          },
        ],
      },
    },
    _ => {'status': true},
  },
};

Map<String, Object?> container(
  String id,
  String name,
  String state, {
  String status = '',
  String project = 'media',
}) => {
  'Id': id,
  'Names': ['/$name'],
  'Image': 'lscr.io/linuxserver/$name:latest',
  'State': state,
  'Status': status,
  'Labels': {'com.docker.compose.project': project},
};

Map<String, Object?> dockerRoutes([String prefix = '']) => {
  'GET $prefix/containers/json': [
    container('c1', 'sonarr', 'running', status: 'Up 3 days (healthy)'),
    container('c2', 'radarr', 'running', status: 'Up 3 days (unhealthy)'),
    container('c3', 'bazarr', 'exited', status: 'Exited (0) 2 hours ago'),
  ],
  'POST $prefix/containers/c1/restart': null,
  'POST $prefix/containers/c3/start': null,
  'GET $prefix/containers/c1/logs': ApiResponse(
    200,
    '',
    bytes: [
      ...[1, 0, 0, 0, 0, 0, 0, 12],
      ...'Sonarr up 1\n'.codeUnits,
      ...[2, 0, 0, 0, 0, 0, 0, 7],
      ...'warn 2\n'.codeUnits,
    ],
  ),
};

Map<String, Object?> pveRoutes() => {
  'GET /api2/json/cluster/resources': (ApiRequest r) =>
      r.url.queryParameters['type'] == 'node'
      ? {
          'data': [
            {
              'node': 'pve',
              'status': 'online',
              'cpu': 0.12,
              'maxcpu': 8,
              'mem': 8 * 1024 * 1024 * 1024,
              'maxmem': 32 * 1024 * 1024 * 1024,
              'uptime': 86400 * 4,
            },
          ],
        }
      : {
          'data': [
            {
              'type': 'qemu',
              'vmid': 100,
              'name': 'homeassistant',
              'node': 'pve',
              'status': 'running',
              'cpu': 0.03,
              'maxcpu': 2,
              'mem': 2 * 1024 * 1024 * 1024,
              'maxmem': 4 * 1024 * 1024 * 1024,
              'uptime': 3600,
            },
            {
              'type': 'lxc',
              'vmid': 101,
              'name': 'pihole',
              'node': 'pve',
              'status': 'stopped',
              'maxmem': 512 * 1024 * 1024,
            },
            {
              'type': 'qemu',
              'vmid': 9000,
              'name': 'debian-template',
              'node': 'pve',
              'status': 'stopped',
              'template': 1,
            },
          ],
        },
  'POST /api2/json/nodes/pve/qemu/100/status/reboot': {
    'data': 'UPID:pve:0001:reboot',
  },
  'POST /api2/json/nodes/pve/lxc/101/status/start': {
    'data': 'UPID:pve:0002:start',
  },
};

void main() {
  testWidgets('Downloads tab: qBittorrent signs in, pauses, limits, removes', (
    t,
  ) async {
    final tr = FakeTransport(qbitRoutes());
    await pump(t, services: [qbit], transport: tr);
    await t.tap(find.byKey(const ValueKey('nav-downloads')));
    await settle(t);
    final login = tr.calls('POST', '/api/v2/auth/login').first;
    expect(login.body, 'username=admin&password=key-q1');
    expect(
      tr.calls('GET', '/api/v2/torrents/info').last.headers['Cookie'],
      'QBT_SID_8080=abc123',
    );
    expect(find.text('debian-13.2.0-amd64-netinst.iso'), findsOneWidget);
    expect(find.textContaining('42% · 5.0 MB/s'), findsOneWidget);
    expect(find.textContaining('31 seeds'), findsOneWidget);
    expect(find.textContaining('Firewalled'), findsOneWidget);
    expect(find.textContaining('Seeding'), findsOneWidget);

    await t.tap(find.byTooltip('Pause').first);
    await settle(t);
    expect(
      tr.calls('POST', '/api/v2/torrents/stop').single.body,
      'hashes=${'a' * 40}',
    );

    await t.tap(find.byKey(const ValueKey('limit-q1')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('limitField')), '2');
    await t.tap(find.byKey(const ValueKey('limitSave')));
    await settle(t);
    expect(
      tr.calls('POST', '/api/v2/transfer/setDownloadLimit').single.body,
      'limit=${2 * 1024 * 1024}',
    );

    await t.tap(find.byKey(ValueKey('remove-${'b' * 40}')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('removeKeepFiles')));
    await settle(t);
    expect(
      tr.calls('POST', '/api/v2/torrents/delete').single.body,
      'hashes=${'b' * 40}&deleteFiles=false',
    );
    await done(t);
  });

  testWidgets('qBittorrent signs in again when the session expires', (t) async {
    final routes = qbitRoutes();
    final info = routes['GET /api/v2/transfer/info'];
    var calls = 0;
    // The first answer is qBittorrent's for an expired session.
    routes['GET /api/v2/transfer/info'] = (ApiRequest r) =>
        calls++ == 0 ? const ApiResponse(403, 'Forbidden') : info;
    final tr = FakeTransport(routes);
    await pump(t, services: [qbit], transport: tr);
    await openDetail(t, 'q1');
    expect(tr.calls('POST', '/api/v2/auth/login'), hasLength(2));
    expect(find.text('debian-13.2.0-amd64-netinst.iso'), findsOneWidget);
    await done(t);
  });

  testWidgets('SABnzbd: queue, limit and history; key goes in the URL', (
    t,
  ) async {
    final tr = FakeTransport(sabRoutes());
    await pump(t, services: [sab], transport: tr);
    await openDetail(t, 'n1');
    expect(
      tr.requests.first.url.queryParameters,
      containsPair('apikey', 'key-n1'),
    );
    expect(find.text('Severance.S02E03.1080p.WEB'), findsOneWidget);
    expect(find.textContaining('75%'), findsOneWidget);
    expect(find.text('5.0 MB/s'), findsOneWidget);
    expect(find.text('Old.Movie.2001.1080p'), findsOneWidget);
    expect(find.textContaining('Out of retention'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('pauseAll-n1')));
    await settle(t);
    expect(
      tr.requests.where((r) => r.url.queryParameters['mode'] == 'pause'),
      hasLength(1),
    );
    await done(t);
  });

  testWidgets('Servers tab: Docker containers, restart asks first, logs', (
    t,
  ) async {
    final tr = FakeTransport(dockerRoutes());
    await pump(t, services: [docker], transport: tr);
    await t.tap(find.byKey(const ValueKey('nav-servers')));
    await settle(t);
    expect(find.text('Containers'), findsOneWidget);
    expect(find.text('media'), findsOneWidget);
    expect(find.text('Unhealthy'), findsOneWidget);
    expect(find.text('Stopped'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('wlMenu-c1')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wl-restart-c1')));
    await settle(t);
    expect(find.text('Restart sonarr?'), findsOneWidget);
    await t.tap(find.text('Restart').last);
    await settle(t);
    expect(tr.calls('POST', '/containers/c1/restart'), hasLength(1));

    // Starting doesn't ask.
    await t.tap(find.byKey(const ValueKey('wlMenu-c3')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wl-start-c3')));
    await settle(t);
    expect(tr.calls('POST', '/containers/c3/start'), hasLength(1));

    await t.tap(find.byKey(const ValueKey('wlMenu-c1')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wl-logs-c1')));
    await settle(t);
    expect(find.text('Sonarr up 1\nwarn 2\n'), findsOneWidget);
    await done(t);
  });

  testWidgets('Portainer: containers of each environment through its proxy', (
    t,
  ) async {
    final tr = FakeTransport({
      'GET /api/endpoints': [
        {
          'Id': 3,
          'Name': 'nas',
          'Type': 2,
          'Status': 1,
          'Snapshots': [
            {'RunningContainerCount': 2, 'StoppedContainerCount': 1},
          ],
        },
        {'Id': 4, 'Name': 'k8s', 'Type': 5, 'Status': 1, 'Snapshots': []},
      ],
      ...dockerRoutes('/api/endpoints/3/docker'),
    });
    await pump(t, services: [portainer], transport: tr);
    await settle(t);
    final tile = find.byKey(const ValueKey('tile-Portainer'));
    expect(
      find.descendant(of: tile, matching: find.text('Environments')),
      findsOneWidget,
    );
    await openDetail(t, 'pt1');
    expect(tr.requests.first.headers['X-Api-Key'], 'key-pt1');
    expect(find.text('nas · media'), findsOneWidget);
    expect(find.text('sonarr'), findsOneWidget);
    await done(t);
  });

  testWidgets('Proxmox: nodes and guests, token header, reboot asks first', (
    t,
  ) async {
    final tr = FakeTransport(pveRoutes());
    await pump(t, services: [pve], transport: tr);
    await settle(t);
    final tile = find.byKey(const ValueKey('tile-Proxmox'));
    expect(
      find.descendant(of: tile, matching: find.text('1/2')),
      findsOneWidget,
    );
    await openDetail(t, 'pve1');
    expect(
      tr.requests.first.headers['Authorization'],
      'PVEAPIToken=root@pam!labrador=key-pve1',
    );
    expect(find.text('homeassistant'), findsOneWidget);
    expect(find.text('pihole'), findsOneWidget);
    expect(find.text('debian-template'), findsNothing);
    expect(find.textContaining('CPU 12%'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('wlMenu-qemu/100')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wl-reboot-qemu/100')));
    await settle(t);
    await t.tap(find.text('Reboot').last);
    await settle(t);
    expect(
      tr.calls('POST', '/api2/json/nodes/pve/qemu/100/status/reboot'),
      hasLength(1),
    );
    await done(t);
  });

  testWidgets('phone: five tabs, Settings from Home', (t) async {
    await pump(
      t,
      services: [qbit],
      transport: FakeTransport(qbitRoutes()),
      size: const Size(400, 800),
    );
    expect(find.byKey(const ValueKey('nav-settings')), findsNothing);
    await t.tap(find.byKey(const ValueKey('openSettings')));
    await settle(t);
    expect(find.text('Settings'), findsWidgets);
    await done(t);
  });

  test('Docker log frames are joined in order', () {
    expect(
      DockerClient.demux([
        ...[1, 0, 0, 0, 0, 0, 0, 2],
        ...'a\n'.codeUnits,
        ...[2, 0, 0, 0, 0, 0, 0, 2],
        ...'b\n'.codeUnits,
      ]),
      'a\nb\n',
    );
    expect(DockerClient.demux('plain tty log\n'.codeUnits), 'plain tty log\n');
  });
}
