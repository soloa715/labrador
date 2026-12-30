import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/design/widgets.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/net/health.dart';

import 'discovery_test.dart' show fakeApp;

void main() {
  test('healthy, with version from the API when a key is given', () async {
    final s = await fakeApp({
      '/ping': (200, '{"status":"OK"}'),
      '/api/v3/system/status': (200, '{"version":"4.0.15"}'),
    });
    addTearDown(() => s.close(force: true));
    final svc = ServiceInstance.create(
      integrationId: 'sonarr',
      name: 'Sonarr',
      addresses: [ServiceAddress('http://127.0.0.1:${s.port}')],
    );
    final noKey = await checkHealth(svc, clients: HttpClient.new);
    expect(noKey.health, Health.healthy);
    expect(noKey.version, isNull);
    final withKey = await checkHealth(
      svc,
      clients: HttpClient.new,
      credential: 'k',
    );
    expect(withKey.version, '4.0.15');
    expect(withKey.address!.url, 'http://127.0.0.1:${s.port}');
  });

  test('basic auth sends the user name with the password', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? sent;
    server.listen((r) {
      sent = r.headers.value('authorization');
      r.response.close();
    });
    final svc = ServiceInstance.create(
      integrationId: 'nextcloud',
      name: 'N',
      addresses: [ServiceAddress('http://127.0.0.1:${server.port}')],
    ).copyWith(options: {'username': 'me'});
    await checkHealth(svc, clients: HttpClient.new, credential: 'pw');
    expect(sent, 'Basic ${base64.encode(utf8.encode('me:pw'))}');
  });

  test('a rejected key is degraded, not down', () async {
    final s = await fakeApp({'/System/Info/Public': (401, '')});
    addTearDown(() => s.close(force: true));
    final svc = ServiceInstance.create(
      integrationId: 'jellyfin',
      name: 'J',
      addresses: [ServiceAddress('http://127.0.0.1:${s.port}')],
    );
    final r = await checkHealth(
      svc,
      clients: HttpClient.new,
      credential: 'bad',
    );
    expect(r.health, Health.degraded);
    expect(r.label, 'Key rejected');
  });

  test(
    'falls through to the next address and reports the one that answered',
    () async {
      final s = await fakeApp({'/': (200, 'hi')});
      addTearDown(() => s.close(force: true));
      final dead = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = dead.port;
      await dead.close();
      final svc = ServiceInstance.create(
        integrationId: 'web',
        name: 'X',
        addresses: [
          ServiceAddress('http://127.0.0.1:$deadPort', kind: AddressKind.lan),
          ServiceAddress(
            'http://127.0.0.1:${s.port}',
            kind: AddressKind.public,
          ),
        ],
      );
      final r = await checkHealth(svc, clients: HttpClient.new);
      expect(r.health, Health.healthy);
      expect(r.address!.kind, AddressKind.public);
    },
  );

  test('down when nothing answers, with the reasons', () async {
    final dead = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = dead.port;
    await dead.close();
    final svc = ServiceInstance.create(
      integrationId: 'web',
      name: 'X',
      addresses: [ServiceAddress('http://127.0.0.1:$port')],
    );
    final r = await checkHealth(svc, clients: HttpClient.new);
    expect(r.health, Health.down);
    expect(r.detail, contains('127.0.0.1:$port'));
  });

  test('server errors are degraded', () async {
    final s = await fakeApp({'/': (502, 'bad gateway')});
    addTearDown(() => s.close(force: true));
    final svc = ServiceInstance.create(
      integrationId: 'web',
      name: 'X',
      addresses: [ServiceAddress('http://127.0.0.1:${s.port}')],
    );
    final r = await checkHealth(svc, clients: HttpClient.new);
    expect(r.health, Health.degraded);
    expect(r.label, 'Error 502');
  });
}
