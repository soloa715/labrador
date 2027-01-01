import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/design/widgets.dart' show DangerButton;
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/integrations/integration.dart';
import 'package:labrador/integrations/komodo/komodo.dart';
import 'package:labrador/integrations/pterodactyl/pterodactyl.dart';
import 'package:labrador/integrations/scryer/scryer.dart';
import 'package:labrador/integrations/synology/synology.dart';
import 'package:labrador/integrations/unifi/unifi.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/state/services.dart' as services;
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'screens_test.dart' show done, openDetail, pump, settle, svc;

// Scryer, Komodo, Beszel, Pterodactyl and Proxmox Backup Server answer here
// as recorded from the real apps (see test/contract). Unraid, OPNsense,
// UniFi, Tailscale and Synology follow their published schema or source and
// were NOT tested against a running system.

const _tall = Size(1200, 3000);

Future<void> open(
  WidgetTester t,
  ServiceInstance s,
  FakeTransport f, {
  MemorySecretStore? secrets,
}) async {
  await pump(t, services: [s], transport: f, size: _tall, secrets: secrets);
  await openDetail(t, s.id);
}

Object? body(ApiRequest r) => jsonDecode(r.body!);

int _secs(Duration ago) =>
    DateTime.now().subtract(ago).millisecondsSinceEpoch ~/ 1000;

void see(String s, [int n = 1]) =>
    expect(find.textContaining(s), findsNWidgets(n), reason: s);

// ---------------------------------------------------------------- Scryer

Object? scryer(ApiRequest r) {
  final q = (body(r)! as Map)['query'] as String;
  // What a key without MANAGE_SYSTEM_SETTINGS gets (0.24).
  if (q.contains('dashboardSummary')) {
    return {
      'data': null,
      'errors': [
        {
          'message':
              'unauthorized: You do not have permission to perform this action',
        },
      ],
    };
  }
  if (q.contains('query Counts')) {
    return {
      'data': {
        'wantedItems': {'totalCount': 3},
        'downloadQueuePage': {'totalCount': 1},
        'titles': {'totalCount': 2},
      },
    };
  }
  if (q.contains('query Queue')) {
    return {
      'data': {
        'downloadQueuePage': {
          'totalCount': 1,
          'items': [
            {
              'clientId': 'c1',
              'downloadClientItemId': 'i1',
              'titleName': 'Big Buck Bunny',
              'clientName': 'weaver',
              'displayState': 'DOWNLOADING',
              'progressPercent': 40,
              'sizeBytes': 1000000,
              'remainingSeconds': 60,
              'supportsPause': true,
              'supportsResume': true,
              'attentionRequired': false,
            },
          ],
        },
      },
    };
  }
  if (q.contains('query Missing')) {
    return {
      'data': {
        'wantedItems': {
          'totalCount': 1,
          'items': [
            {
              'id': 'w1',
              'titleId': 't2',
              'titleName': 'Labrador Test Show',
              'seasonNumber': '1',
              'episodeNumber': '4',
              'episodeId': 'e4',
              'mediaType': 'EPISODE',
              'episode': {'title': 'Pilot Light'},
            },
          ],
        },
      },
    };
  }
  if (q.contains('query Titles')) {
    return {
      'data': {
        'titles': {
          'totalCount': 1,
          'items': [
            {
              'id': 't1',
              'name': 'Sintel',
              'year': 2010,
              'facet': 'MOVIE',
              'monitored': true,
              'sizeBytes': null,
              'episodesOnDisk': null,
              'episodesExpected': null,
            },
          ],
        },
      },
    };
  }
  if (q.contains('query Activity')) {
    return {
      'data': {
        'activityEvents': [
          {
            'message': 'Added Sintel',
            'severity': 'INFO',
            'occurredAt': '2026-12-30T20:00:00Z',
          },
        ],
      },
    };
  }
  if (q.contains('mutation Pause')) {
    return {
      'data': {
        'pauseDownload': {'kind': 'PAUSE'},
      },
    };
  }
  if (q.contains('mutation Best')) {
    return {
      'errors': [
        {'message': 'validation: no auto-eligible release found'},
      ],
      'data': null,
    };
  }
  return {
    'errors': [
      {'message': 'unknown query'},
    ],
  };
}

// ---------------------------------------------------------------- Komodo

Map<String, Object?> komodoRoutes(Map<String, Object?> update) => {
  'POST /read/ListServers': [
    {
      'id': 'srv',
      'name': 'Local',
      'template': false,
      'info': {
        'state': 'Ok',
        'version': '2.4.0',
        'stats': {
          'cpu_perc': 12.5,
          'mem_used_gb': 3.0,
          'mem_total_gb': 16.0,
          'disk_used_gb': 50.0,
          'disk_total_gb': 200.0,
        },
      },
    },
    {
      'id': 'srv2',
      'name': 'Attic',
      'template': false,
      'info': {'state': 'NotOk', 'stats': null},
    },
  ],
  'POST /read/ListStacks': [
    {
      'id': 'st1',
      'name': 'media',
      'template': false,
      'info': {
        'state': 'running',
        'status': 'running(2)',
        'server_name': 'Local',
        'services': [
          {'service': 'web', 'image': 'nginx', 'update_available': true},
          {'service': 'db', 'image': 'mariadb', 'update_available': false},
        ],
      },
    },
  ],
  'POST /read/ListDeployments': [
    {
      'id': 'dp1',
      'name': 'scratch',
      'template': false,
      'info': {
        'state': 'not_deployed',
        'status': null,
        'image': 'busybox:latest',
        'update_available': false,
        'server_name': 'Local',
      },
    },
  ],
  'POST /read/ListUpdates': {
    'updates': [
      {
        'id': 'u1',
        'operation': 'DeployStack',
        'start_ts': DateTime.now().millisecondsSinceEpoch - 120000,
        'success': false,
        'username': 'admin',
        'target': {'type': 'Stack', 'id': 'st1'},
        'status': 'Complete',
      },
    ],
  },
  'POST /read/GetStackLog': {
    'stage': 'Get stack log',
    'stdout': 'hello from web',
    'stderr': '',
    'success': true,
  },
  'POST /execute/RestartStack': {
    '_id': {r'$oid': 'abc'},
    'status': 'InProgress',
    'success': true,
  },
  'POST /read/GetUpdate': update,
};

// ----------------------------------------------------------- Pterodactyl

Map<String, Object?> _panelServer(String id, String name, String? status) => {
  'object': 'server',
  'attributes': {
    'identifier': id,
    'name': name,
    'node': 'node1',
    'is_node_under_maintenance': false,
    'status': status,
    'limits': {'memory': 2048, 'disk': 0, 'cpu': 0},
  },
};

Map<String, Object?> panelRoutes() => {
  'GET /api/client': {
    'object': 'list',
    'data': [
      _panelServer('aa11', 'Survival', null),
      _panelServer('bb22', 'Creative', null),
      _panelServer('cc33', 'New one', 'installing'),
    ],
    'meta': {
      'pagination': {'total': 3, 'count': 3},
    },
  },
  'GET /api/client/servers/aa11/resources': {
    'object': 'stats',
    'attributes': {
      'current_state': 'running',
      'resources': {
        'memory_bytes': 1073741824,
        'cpu_absolute': 85.0,
        'disk_bytes': 0,
        'uptime': 7200000,
      },
    },
  },
  'GET /api/client/servers/bb22/resources': {
    'object': 'stats',
    'attributes': {
      'current_state': 'offline',
      'resources': {'memory_bytes': 0, 'cpu_absolute': 0, 'uptime': 0},
    },
  },
  'POST /api/client/servers/aa11/power': const ApiResponse(204, ''),
  'POST /api/client/servers/aa11/command': const ApiResponse(204, ''),
  'GET /api/client/servers/aa11/logs': {
    'object': 'server_logs',
    'attributes': {
      'lines': ['\x1B[32mDone (3.2s)!\x1B[0m For help, type "help"'],
    },
  },
};

/// A panel 1: no /logs, only the WebSocket.
class _SocketFake extends FakeTransport implements SocketTransport {
  _SocketFake(super.routes, this.port);
  final int port;
  Map<String, String> sent = const {};

  @override
  Future<WebSocket> connect(
    Uri url, {
    Map<String, String> headers = const {},
    bool trustSelfSigned = false,
  }) {
    sent = headers;
    return WebSocket.connect('ws://127.0.0.1:$port', headers: headers);
  }
}

// ---------------------------------------------------------------- Unraid

Object? unraid(ApiRequest r) {
  final q = (body(r)! as Map)['query'] as String;
  if (q.contains('mutation')) {
    return {
      'data': {
        'docker': {
          'restart': {'id': 'x:1'},
        },
      },
    };
  }
  if (q.contains('array')) {
    return {
      'data': {
        'array': {
          'state': 'STARTED',
          'capacity': {
            'kilobytes': {'used': '900', 'total': '1000'},
          },
          'parities': [
            {
              'name': 'parity',
              'status': 'DISK_OK',
              'temp': 31,
              'numErrors': 0,
              'fsSize': null,
              'fsUsed': null,
              'type': 'PARITY',
              'isSpinning': true,
            },
          ],
          'disks': [
            {
              'name': 'disk1',
              'status': 'DISK_DSBL',
              'temp': 44,
              'numErrors': 7,
              'fsSize': 1000,
              'fsUsed': 900,
              'type': 'DATA',
              'isSpinning': true,
            },
            {'name': 'disk2', 'status': 'DISK_NP', 'type': 'DATA'},
          ],
          'caches': <Object?>[],
          'parityCheckStatus': {
            'status': 'RUNNING',
            'progress': 42,
            'errors': 0,
            'date': null,
          },
        },
      },
    };
  }
  if (q.contains('notifications')) {
    return {
      'data': {
        'notifications': {
          'overview': {
            'unread': {'alert': 1, 'warning': 2},
          },
        },
      },
    };
  }
  if (q.contains('containers')) {
    return {
      'data': {
        'docker': {
          'containers': [
            {
              'id': 'x:1',
              'names': ['/plex'],
              'image': 'plexinc/pms-docker',
              'state': 'RUNNING',
              'status': 'Up 3 days',
              'isUpdateAvailable': true,
            },
          ],
        },
      },
    };
  }
  return {
    'errors': [
      {'message': 'VMs are not available'},
    ],
    'data': null,
  };
}

void main() {
  group('Scryer', () {
    final s = svc('s', 'scryer', 'Scryer', 'http://nas:8080');

    test('the counts work with a key that has no admin rights', () async {
      final api = services.apiFor(
        manifestFor('scryer'),
        base: 'http://nas:8080',
        transport: FakeTransport({'POST /graphql': scryer}),
        key: 'key-s',
      );
      final m = await ScryerIntegration().dashboard(api);
      expect(
        [for (final x in m) (x.value, x.label)],
        [('3', 'Missing'), ('1', 'In queue'), ('2', 'Titles')],
      );
    });

    testWidgets('queue, missing, titles; pause and best release', (t) async {
      final f = FakeTransport({'POST /graphql': scryer});
      await open(t, s, f);
      see('Big Buck Bunny');
      see('S01E04');
      see('Sintel', 2);
      expect(f.requests.first.headers['Authorization'], 'Bearer key-s');

      await t.tap(find.byTooltip('Pause'));
      await settle(t);
      final pause = f.requests.firstWhere(
        (r) => r.body!.contains('mutation Pause'),
      );
      expect((body(pause)! as Map)['variables'], {
        'input': {'clientId': 'c1', 'downloadClientItemId': 'i1'},
      });
      await done(t);
    });
  });

  group('Komodo', () {
    final s = svc(
      'k',
      'komodo',
      'Komodo',
      'http://nas:9120',
    ).copyWith(options: {'username': 'K-1'});

    testWidgets('servers, stacks, deployments and updates', (t) async {
      final f = FakeTransport(komodoRoutes({'status': 'Complete'}));
      await open(t, s, f);
      see('Attic');
      see('Not answering');
      see('web, db');
      see('update available');
      see('Not deployed');
      see('Deploy stack: media');
      see('Failed');
      final h = f.requests.first.headers;
      expect((h['X-Api-Key'], h['X-Api-Secret']), ('K-1', 'key-k'));

      // Restart asks first.
      await t.tap(find.byKey(const ValueKey('wlMenu-st1')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('wl-restart-st1')));
      await settle(t);
      expect(f.calls('POST', '/execute/RestartStack'), isEmpty);
      await t.tap(find.widgetWithText(DangerButton, 'Restart'));
      await t.pump(const Duration(seconds: 2));
      await settle(t);
      expect(body(f.calls('POST', '/execute/RestartStack').single), {
        'stack': 'st1',
      });
      await done(t);
    });

    test('a failed action says why', () async {
      final api = ServiceApi(
        base: 'http://k',
        transport: FakeTransport(
          komodoRoutes({
            'status': 'Complete',
            'success': false,
            'logs': [
              {'success': true, 'stderr': ''},
              {'success': false, 'stderr': 'pull failed\nno such image\n'},
            ],
          }),
        ),
      );
      await expectLater(
        KomodoClient(api, wait: Duration.zero).act(
          const Workload(
            id: 'st1',
            name: 'media',
            kind: WorkloadKind.stack,
            running: true,
          ),
          WorkloadAction.restart,
        ),
        throwsA(
          isA<ApiException>().having((e) => '$e', 'text', 'no such image'),
        ),
      );
    });
  });

  testWidgets('Beszel: systems, load and alerts', (t) async {
    final f = FakeTransport({
      'GET /api/collections/systems/records': {
        'items': [
          {
            'id': 'a1',
            'name': 'nas',
            'status': 'up',
            'info': {'cpu': 3.4, 'mp': 61.2, 'dp': 91, 'u': 90000, 'dt': 48.5},
          },
          {'id': 'a2', 'name': 'pi', 'status': 'down', 'info': {}},
        ],
      },
      'GET /api/collections/alerts/records': {
        'items': [
          {
            'name': 'Disk',
            'value': 80,
            'triggered': true,
            'system': 'a1',
            'updated': '2026-12-30 10:00:00.000Z',
          },
        ],
      },
      'GET /api/collections/alerts_history/records': {
        'items': [
          {
            'name': 'Status',
            'value': 0,
            'system': 'a2',
            'created': '2026-12-29 10:00:00.000Z',
            'resolved': '2026-12-29 10:05:00.000Z',
          },
        ],
      },
    });
    await open(t, svc('b', 'beszel', 'Beszel', 'http://nas:8090'), f);
    see('nas: Disk above 80%');
    see('pi: Down');
    expect(find.text('91%'), findsWidgets);
    expect(find.text('Down'), findsOneWidget);
    expect(
      f
          .calls('GET', '/api/collections/alerts/records')
          .first
          .url
          .queryParameters['filter'],
      'triggered = true',
    );
    await done(t);
  });

  group('Pterodactyl', () {
    final s = svc('p', 'pterodactyl', 'Panel', 'http://panel');

    testWidgets('servers, restart, console and commands', (t) async {
      final f = FakeTransport(panelRoutes());
      await open(t, s, f);
      see('CPU 85%');
      see('Installing');
      see('Offline');

      await t.tap(find.byKey(const ValueKey('wlMenu-aa11')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('wl-restart-aa11')));
      await settle(t);
      await t.tap(find.widgetWithText(DangerButton, 'Restart'));
      await settle(t);
      expect(body(f.calls('POST', '/api/client/servers/aa11/power').single), {
        'signal': 'restart',
      });

      await t.pump(const Duration(seconds: 5)); // the snack bar goes
      await settle(t);
      await t.tap(find.byKey(const ValueKey('wlMenu-aa11')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('wl-logs-aa11')));
      await settle(t);
      // Colour codes are gone.
      expect(find.text('Done (3.2s)! For help, type "help"'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('consoleInput')), 'say hi');
      await t.tap(find.byKey(const ValueKey('consoleSend')));
      await t.pump(const Duration(seconds: 1));
      await settle(t);
      expect(body(f.calls('POST', '/api/client/servers/aa11/command').single), {
        'command': 'say hi',
      });
      await done(t);
    });

    test('panel 1: the console comes over the WebSocket', () async {
      final got = <Object?>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.transform(WebSocketTransformer()).listen((ws) {
        // Load figures never stop, as with the real node.
        final stats = Timer.periodic(
          const Duration(milliseconds: 100),
          (_) => ws.add(
            jsonEncode({
              'event': 'stats',
              'args': ['{}'],
            }),
          ),
        );
        ws.listen((m) {
          final e = jsonDecode('$m') as Map;
          got.add(e['event']);
          if (e['event'] == 'auth') {
            ws.add(jsonEncode({'event': 'auth success'}));
          } else {
            for (final l in ['one', '\x1B[31mtwo\x1B[0m']) {
              ws.add(
                jsonEncode({
                  'event': 'console output',
                  'args': [l],
                }),
              );
            }
          }
        }, onDone: stats.cancel);
      });
      final claims = base64Url
          .encode(utf8.encode('{"iss":"https://panel.example"}'))
          .replaceAll('=', '');
      final f = _SocketFake({
        'GET /api/client/servers/aa11/websocket': {
          'data': {'token': 'h.$claims.s', 'socket': 'wss://node/ws'},
        },
      }, server.port);
      final c = PterodactylClient(
        ServiceApi(base: 'http://panel', transport: f),
      );
      expect(await c.console('aa11'), 'one\ntwo');
      expect(got, ['auth', 'send logs']);
      expect(f.sent['Origin'], 'https://panel.example');
    });

    test('the panel\'s own words are shown', () async {
      final api = ServiceApi(
        base: 'http://panel',
        transport: FakeTransport({
          'POST /api/client/servers/x/power': const ApiResponse(
            409,
            '{"errors":[{"code":"ServerStateConflictException","status":"409","detail":"This server has not yet completed its installation process."}]}',
          ),
        }),
      );
      await expectLater(
        PterodactylClient(api).power('x', WorkloadAction.start),
        throwsA(
          isA<ApiException>().having(
            (e) => '$e',
            'text',
            contains('not yet completed its installation'),
          ),
        ),
      );
    });
  });

  testWidgets('Proxmox Backup Server: stores, backups, failed jobs', (t) async {
    final s = svc(
      'b',
      'proxmox-backup',
      'PBS',
      'https://pbs:8007',
    ).copyWith(options: {'username': 'root@pam!labrador'});
    final f = FakeTransport({
      'GET /api2/json/status/datastore-usage': {
        'data': [
          {'store': 'main', 'total': 1000, 'used': 850, 'avail': 150},
          {'store': 'usb', 'error': 'datastore is not mounted'},
        ],
      },
      'GET /api2/json/admin/datastore/main/namespace': {
        'data': [
          {'ns': ''},
          {'ns': 'home'},
        ],
      },
      'GET /api2/json/admin/datastore/main/groups': (ApiRequest r) => {
        'data': r.url.queryParameters['ns'] == 'home'
            ? [
                {
                  'backup-type': 'host',
                  'backup-id': 'laptop',
                  'backup-count': 1,
                  'last-backup': _secs(const Duration(hours: 1)),
                },
              ]
            : [
                {
                  'backup-type': 'vm',
                  'backup-id': '100',
                  'backup-count': 2,
                  'last-backup': _secs(const Duration(hours: 2)),
                },
              ],
      },
      'GET /api2/json/nodes/localhost/tasks': {
        'total': 1,
        'data': [
          {
            'worker_type': 'verify',
            'worker_id': 'main',
            'starttime': _secs(const Duration(hours: 3)),
            'endtime': _secs(const Duration(hours: 3)),
            'status': 'verification failed - please check the log for details',
          },
        ],
      },
    });
    await open(t, s, f);
    expect(
      f.requests.last.headers['Authorization'],
      'PBSAPIToken=root@pam!labrador:key-b',
    );
    see('Verify: main');
    see('verification failed');
    expect(find.text('85%'), findsWidgets);
    see('datastore is not mounted');
    see('VM 100');
    see('main/home · 1 backup');
    await done(t);
  });

  group('Unraid (from its schema, not tested live)', () {
    final s = svc('u', 'unraid', 'Tower', 'http://tower');

    testWidgets('array, disks, containers and VMs', (t) async {
      final f = FakeTransport({'POST /graphql': unraid});
      await open(t, s, f);
      expect(f.requests.first.headers['X-Api-Key'], 'key-u');
      see('1 alert, 2 warnings');
      see('Parity check running, 42%');
      see('Disabled');
      see('7 errors');
      expect(find.text('disk2'), findsNothing);
      see('plex', 2);
      see('VMs are not available');

      await t.tap(find.byKey(const ValueKey('wlMenu-x:1')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('wl-restart-x:1')));
      await settle(t);
      await t.tap(find.widgetWithText(DangerButton, 'Restart'));
      await settle(t);
      final m = f.requests.firstWhere((r) => r.body!.contains('mutation'));
      expect(m.body, contains('restart'));
      expect((body(m)! as Map)['variables'], {'id': 'x:1'});
      await done(t);
    });
  });

  testWidgets('OPNsense (from its source, not tested live)', (t) async {
    final s = svc(
      'o',
      'opnsense',
      'Firewall',
      'https://fw',
    ).copyWith(options: {'username': 'key'});
    final f = FakeTransport({
      'GET /api/routes/gateway/status': {
        'items': [
          {
            'name': 'WAN_DHCP',
            'address': '203.0.113.1',
            'status': 'none',
            'status_translated': 'Online',
            'loss': '0.0 %',
            'delay': '8.1 ms',
          },
          {
            'name': 'LTE',
            'address': '~',
            'status': 'down',
            'status_translated': 'Offline',
            'loss': '~',
            'delay': '~',
          },
        ],
        'status': 'ok',
      },
      'GET /api/core/service/search': {
        'total': 2,
        'rowCount': 2,
        'current': 1,
        'rows': [
          {
            'id': 'unbound',
            'locked': 0,
            'running': 1,
            'description': 'Unbound DNS',
            'name': 'unbound',
          },
          {
            'id': 'openvpn/3',
            'locked': 0,
            'running': 0,
            'description': 'OpenVPN server',
            'name': 'openvpn',
          },
        ],
      },
      'GET /api/core/firmware/status': {
        'status': 'update',
        'status_msg': 'There are 3 updates available.',
        'status_reboot': '1',
        'product': {'product_version': '26.7.4'},
      },
      'POST /api/core/service/restart/openvpn/3': {'result': 'ok'},
    });
    await open(t, s, f);
    see('Delay 8.1 ms');
    expect(find.text('Offline'), findsOneWidget);
    see('OPNsense 26.7.4');
    see('3 updates available');
    await t.tap(find.byKey(const ValueKey('opn-restart-openvpn/3')));
    await settle(t);
    expect(f.requests.where((r) => r.method == 'POST'), isEmpty);
    await t.tap(find.widgetWithText(DangerButton, 'Restart'));
    await settle(t);
    expect(
      f.calls('POST', '/api/core/service/restart/openvpn/3'),
      hasLength(1),
    );
    await done(t);
  });

  group('UniFi (from its API\'s own types, not tested with devices)', () {
    Map<String, Object?> routes(String root) => {
      'GET $root/info': {'applicationVersion': '10.6.109'},
      'GET $root/sites': {
        'offset': 0,
        'limit': 200,
        'count': 1,
        'totalCount': 1,
        'data': [
          {'id': 'site', 'internalReference': 'default', 'name': 'Default'},
        ],
      },
      'GET $root/sites/site/devices': {
        'totalCount': 2,
        'data': [
          {
            'id': 'ap',
            'name': 'Hallway',
            'model': 'U7 Pro',
            'state': 'ONLINE',
            'firmwareUpdatable': true,
            'features': ['accessPoint'],
          },
          {
            'id': 'sw',
            'name': 'Closet switch',
            'model': 'USW Lite',
            'state': 'OFFLINE',
            'features': ['switching'],
          },
        ],
      },
      'GET $root/sites/site/devices/ap/statistics/latest': {
        'uptimeSec': 90000,
        'cpuUtilizationPct': 4.2,
        'memoryUtilizationPct': 51.0,
      },
      'GET $root/sites/site/clients': {
        'totalCount': 1,
        'data': [
          {
            'type': 'WIRELESS',
            'id': 'c1',
            'name': 'Phone',
            'ipAddress': '192.0.2.10',
            'connectedAt': '2026-12-30T10:00:00Z',
            'uplinkDeviceId': 'ap',
          },
        ],
      },
      'POST $root/sites/site/devices/ap/actions': const ApiResponse(200, ''),
    };

    testWidgets('devices, clients and restart on a UniFi console', (t) async {
      const root = '/proxy/network/integration/v1';
      final f = FakeTransport(routes(root));
      await open(t, svc('n', 'unifi', 'UniFi', 'https://udm'), f);
      see('U7 Pro · 1 client · update available');
      see('CPU 4%');
      see('on Hallway');
      expect(find.byKey(const ValueKey('unifi-restart-sw')), findsNothing);
      await t.tap(find.byKey(const ValueKey('unifi-restart-ap')));
      await settle(t);
      see('1 client loses its connection');
      await t.tap(find.widgetWithText(DangerButton, 'Restart'));
      await settle(t);
      expect(
        body(f.calls('POST', '$root/sites/site/devices/ap/actions').single),
        {'action': 'RESTART'},
      );
      await done(t);
    });

    test('one installed by hand answers at the root', () async {
      final api = ServiceApi(
        base: 'https://u:8443',
        transport: FakeTransport(routes('/integration/v1')),
      );
      expect((await UnifiClient(api).network()).clients, 1);
    });

    test('a refused key is said to be one', () async {
      // As answered by UniFi Network 10.6.109.
      final api = ServiceApi(
        base: 'https://u:8443',
        transport: FakeTransport({
          'GET /integration/v1/info': const ApiResponse(
            403,
            '{"statusCode":403,"statusName":"FORBIDDEN","code":"api.forbidden","message":"Forbidden"}',
          ),
        }),
      );
      await expectLater(
        UnifiClient(api).network(),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );
    });
  });

  testWidgets('Tailscale (from its Go client, not tested live)', (t) async {
    final s = svc(
      't',
      'tailscale',
      'Tailnet',
      'https://api.tailscale.com',
    ).copyWith(options: {'username': 'kId'});
    String iso(Duration d) => DateTime.now().toUtc().add(d).toIso8601String();
    final f = FakeTransport({
      'POST /api/v2/oauth/token': {
        'access_token': 'tskey-api-x',
        'token_type': 'Bearer',
        'expires_in': 3600,
      },
      'GET /api/v2/tailnet/-/devices': {
        'devices': [
          {
            'name': 'nas.example.ts.net',
            'hostname': 'nas',
            'os': 'linux',
            'addresses': ['100.64.0.1'],
            'connectedToControl': true,
            'expires': iso(const Duration(days: 3)),
            'keyExpiryDisabled': false,
            'authorized': true,
          },
          {
            'name': 'phone.example.ts.net',
            'hostname': 'phone',
            'os': 'android',
            'addresses': ['100.64.0.2'],
            'connectedToControl': false,
            'lastSeen': iso(const Duration(hours: -2)),
            'expires': iso(const Duration(days: -400)),
            'keyExpiryDisabled': true,
            'updateAvailable': true,
          },
        ],
      },
    });
    await open(t, s, f);
    expect(
      Uri.splitQueryString(f.calls('POST', '/api/v2/oauth/token').first.body!),
      {'client_id': 'kId', 'client_secret': 'key-t'},
    );
    expect(
      f.calls('GET', '/api/v2/tailnet/-/devices').last.headers['Authorization'],
      'Bearer tskey-api-x',
    );
    see('Keys running out');
    // Its expiry is switched off, so the phone isn't in that list.
    expect(find.text('phone'), findsOneWidget);
    see('Last seen');
    expect(find.text('Offline'), findsOneWidget);
    await done(t);
  });

  group('Synology (from py-synologydsm-api, not tested live)', () {
    final s = svc(
      'y',
      'synology',
      'DiskStation',
      'http://nas:5000',
    ).copyWith(options: {'username': 'labrador'});
    final storage = {
      'success': true,
      'data': {
        'volumes': [
          {
            'id': 'volume_1',
            'device_type': 'shr_with_1_disk_protect',
            'status': 'normal',
            'size': {'total': '1000000', 'used': '960000'},
          },
        ],
        'disks': [
          {
            'id': 'sda',
            'name': 'Drive 1',
            'vendor': 'WDC     ',
            'model': 'WD80EFAX-68KNBN0        ',
            'size_total': '8001563222016',
            'smart_status': 'normal',
            'status': 'normal',
            'temp': 39,
            'below_remain_life_thr': false,
            'exceed_bad_sector_thr': false,
          },
          {
            'id': 'sdb',
            'name': 'Drive 2',
            'status': 'normal',
            'smart_status': 'normal',
            'temp': 41,
            'exceed_bad_sector_thr': true,
          },
        ],
      },
    };

    testWidgets('volumes and disks, signed in once', (t) async {
      final f = FakeTransport({
        'POST /webapi/entry.cgi': {
          'success': true,
          'data': {'sid': 'S1'},
        },
        'GET /webapi/entry.cgi': storage,
      });
      await open(t, s, f);
      see('Volume 1');
      expect(find.text('96%'), findsWidgets);
      see('WDC WD80EFAX-68KNBN0');
      see('39°');
      see('Too many bad sectors');
      final form = Uri.splitQueryString(
        f.calls('POST', '/webapi/entry.cgi').single.body!,
      );
      expect(form['account'], 'labrador');
      expect(form['passwd'], 'key-y');
      // The password never travels in an address.
      expect(f.requests.any((r) => '${r.url}'.contains('key-y')), isFalse);
      await done(t);
    });

    testWidgets('asks for a one-time code once and remembers it', (t) async {
      final secrets = MemorySecretStore();
      final f = FakeTransport({
        'POST /webapi/entry.cgi': (ApiRequest r) =>
            Uri.splitQueryString(r.body!)['otp_code'] == '123456'
            ? {
                'success': true,
                'data': {'sid': 'S1', 'did': 'device-1'},
              }
            : {
                'success': false,
                'error': {'code': 403},
              },
        'GET /webapi/entry.cgi': storage,
      });
      await open(t, s, f, secrets: secrets);
      see('2-step sign-in');
      // Two cards and the tile asked, DSM was asked once.
      expect(f.calls('POST', '/webapi/entry.cgi'), hasLength(1));
      await t.enterText(find.byKey(const ValueKey('synologyCode')), '123456');
      await t.tap(find.byKey(const ValueKey('synologySignIn')));
      await settle(t);
      see('Volume 1');
      expect(find.text('2-step sign-in'), findsNothing);
      expect(await secrets.read('service/y/device'), 'device-1');
      await done(t);
    });

    test('a wrong password isn\'t tried again and again', () async {
      final f = FakeTransport({
        'POST /webapi/entry.cgi': {
          'success': false,
          'error': {'code': 400},
        },
      });
      final c = SynologyClient(
        ServiceApi(base: 'http://nas', transport: f, username: 'a'),
      );
      for (var i = 0; i < 3; i++) {
        await expectLater(
          c.storage(),
          throwsA(
            isA<ApiException>().having((e) => e.unauthorized, 'auth', true),
          ),
        );
      }
      expect(f.requests, hasLength(1));
    });

    test('a session that ran out is renewed', () async {
      var sid = 0;
      final f = FakeTransport({
        'POST /webapi/entry.cgi': (ApiRequest _) => {
          'success': true,
          'data': {'sid': 'S${++sid}'},
        },
        'GET /webapi/entry.cgi': (ApiRequest r) =>
            r.url.queryParameters['_sid'] == 'S1'
            ? {
                'success': false,
                'error': {'code': 119},
              }
            : storage,
      });
      final c = SynologyClient(ServiceApi(base: 'http://nas', transport: f));
      expect((await c.storage()).disks, hasLength(2));
      expect(sid, 2);
    });
  });
}
