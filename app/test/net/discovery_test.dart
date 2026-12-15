import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/net/discovery.dart';
import 'package:labrador_core/labrador_core.dart';

/// A local HTTP server answering like a given app.
Future<HttpServer> fakeApp(
  Map<String, (int, String)> routes, {
  Map<String, String> headers = const {},
}) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((r) {
    final hit = routes[r.uri.path] ?? (404, 'not found');
    r.response.statusCode = hit.$1;
    headers.forEach(r.response.headers.set);
    r.response.write(hit.$2);
    r.response.close();
  });
  return s;
}

Future<List<String>> tcpScan(List<String> targets) async {
  final open = <String>[];
  for (final t in targets) {
    final i = t.lastIndexOf(':');
    try {
      final s = await Socket.connect(
        t.substring(0, i),
        int.parse(t.substring(i + 1)),
        timeout: const Duration(milliseconds: 300),
      );
      s.destroy();
      open.add(t);
    } catch (_) {}
  }
  return open;
}

void main() {
  final d = Discovery(scan: tcpScan, clients: HttpClient.new);

  test('identifies apps by page title and API path', () async {
    final sonarr = await fakeApp({
      '/': (200, '<html><head><title>Sonarr</title></head></html>'),
    });
    final jellyfin = await fakeApp({
      '/System/Info/Public': (
        200,
        '{"ProductName":"Jellyfin Server","Version":"10.11.0"}',
      ),
    });
    final seerr = await fakeApp({
      '/api/v1/status': (200, '{"version":"2.7.0","commitTag":"v2.7.0"}'),
    });
    final other = await fakeApp({
      '/': (200, '<title>My Recipes &amp; Notes</title>'),
    });
    final dashboard = await fakeApp({
      '/': (200, '<title>Homepage</title><a>Sonarr</a><a>Radarr</a>'),
    });
    addTearDown(() {
      for (final s in [sonarr, jellyfin, seerr, other, dashboard]) {
        s.close(force: true);
      }
    });

    // Ports here are random, so the by-port fingerprints don't apply:
    // only page titles can match.
    expect((await d.identify('127.0.0.1', sonarr.port))!.manifest.id, 'sonarr');
    final o = (await d.identify('127.0.0.1', other.port))!;
    expect(o.manifest.id, 'web');
    expect(o.suggestedName, 'My Recipes & Notes');
    expect(
      (await d.identify('127.0.0.1', dashboard.port))!.manifest.id,
      'web',
      reason: 'a dashboard mentioning Sonarr is not Sonarr',
    );
    // Jellyfin and Seerr are recognised by API path, which needs the port.
    expect((await d.identify('127.0.0.1', jellyfin.port))!.manifest.id, 'web');
    expect((await d.identify('127.0.0.1', seerr.port))!.manifest.id, 'web');
  });

  test(
    'run scans hosts, identifies, skips known and sorts known apps first',
    () async {
      final a = await fakeApp({'/': (200, '<title>Zeta tool</title>')});
      final b = await fakeApp({'/': (200, '<title>Radarr</title>')});
      final c = await fakeApp({'/': (200, '<title>Prowlarr</title>')});
      addTearDown(() async {
        for (final s in [a, b, c]) {
          await s.close(force: true);
        }
      });
      final ports = {a.port, b.port, c.port};
      final disc = Discovery(
        scan: (targets) => tcpScan([for (final p in ports) '127.0.0.1:$p']),
        clients: HttpClient.new,
      );
      final progress = <String>[];
      final found = await disc.run(
        ['127.0.0.1'],
        onProgress: progress.add,
        skipUrls: {'http://127.0.0.1:${c.port}'},
      );
      expect(found.map((f) => f.suggestedName), ['Radarr', 'Zeta tool']);
      expect(progress.first, contains('1 machine'));
      expect(progress.last, contains('3 open ports'));
    },
  );

  test('a non-HTTP port is not a service', () async {
    final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    raw.listen((s) => s.destroy());
    addTearDown(raw.close);
    expect(await d.identify('127.0.0.1', raw.port), isNull);
  });

  test('hosts come from tailnet peers (online first), WireGuard routes and the user', () {
    final hosts = discoveryHosts(
      tailnetPeers: [
        Peer(
          name: 'nas',
          dnsName: 'nas.t.ts.net',
          ips: ['100.64.0.2'],
          os: 'linux',
          online: true,
        ),
        Peer(
          name: 'old',
          dnsName: 'old.t.ts.net',
          ips: ['100.64.0.3'],
          os: 'linux',
          online: false,
        ),
        Peer(
          name: 'pixel',
          dnsName: 'pixel.t.ts.net',
          ips: ['100.64.0.4'],
          os: 'android',
          online: true,
        ),
      ],
      wireGuard: WireGuardStatus.fromJson({
        'addresses': ['10.8.0.2/32'],
        'peers': [
          {
            'publicKey': 'k',
            'allowedIPs': ['10.8.0.0/24', '192.168.1.20/32', '0.0.0.0/0'],
          },
        ],
      }),
      extra: ['192.168.1.5', ' ', 'nas'],
    );
    expect(hosts, ['nas', 'old', '10.8.0.1', '192.168.1.20', '192.168.1.5']);
  });

  test('services found through a tunnel keep the tunnel kind', () {
    final d = Discovered(
      manifest: catalog.first,
      url: 'http://10.99.0.1:8096',
      host: '10.99.0.1',
      port: 8096,
    );
    expect(serviceFrom(d).addresses.single.kind, AddressKind.lan);
    expect(
      serviceFrom(d, tunnelHosts: {'10.99.0.1'}).addresses.single.kind,
      AddressKind.tunnel,
    );
  });
}
