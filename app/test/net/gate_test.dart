import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/design/widgets.dart' show Health;
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/model/gate.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/net/health.dart';
import 'package:labrador/state/services.dart' show apiFor;

/// Throwaway certificates made with openssl for each run: a server
/// certificate for localhost and a client certificate, as PEM and as a
/// password-protected PKCS#12 file (OpenSSL 3's default AES encryption).
class Certs {
  Certs(this.dir);
  final Directory dir;
  String path(String f) => '${dir.path}/$f';
  List<int> bytes(String f) => File(path(f)).readAsBytesSync();

  static Future<Certs> make() async {
    final dir = await Directory.systemTemp.createTemp('labrador-gate');
    Future<void> run(List<String> args) async {
      final r = await Process.run('openssl', args, workingDirectory: dir.path);
      if (r.exitCode != 0) {
        throw StateError('openssl ${args.first}: ${r.stderr}');
      }
    }

    for (final (name, cn) in [('server', 'localhost'), ('client', 'phone')]) {
      await run([
        'req',
        '-x509',
        '-newkey',
        'ec',
        '-pkeyopt',
        'ec_paramgen_curve:P-256',
        '-nodes',
        '-days',
        '1',
        '-subj',
        '/CN=$cn',
        if (name == 'server') ...['-addext', 'subjectAltName=DNS:localhost'],
        '-keyout',
        '$name.key',
        '-out',
        '$name.crt',
      ]);
    }
    File('${dir.path}/client.pem').writeAsBytesSync([
      ...File('${dir.path}/client.crt').readAsBytesSync(),
      ...File('${dir.path}/client.key').readAsBytesSync(),
    ]);
    await run([
      'pkcs12',
      '-export',
      '-inkey',
      'client.key',
      '-in',
      'client.crt',
      '-passout',
      'pass:s3cret',
      '-out',
      'client.p12',
    ]);
    return Certs(dir);
  }
}

void main() {
  late Certs certs;
  late HttpServer server;
  late String base;
  final seen = <HttpRequest>[];

  setUpAll(() async {
    certs = await Certs.make();
    final ctx = SecurityContext()
      ..useCertificateChain(certs.path('server.crt'))
      ..usePrivateKey(certs.path('server.key'))
      ..setTrustedCertificates(certs.path('client.crt'))
      ..setClientAuthorities(certs.path('client.crt'));
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      ctx,
      requestClientCertificate: true,
    );
    base = 'https://localhost:${server.port}';
    server.listen((r) async {
      seen.add(r);
      final who = r.certificate?.subject;
      if (who == null) {
        // Like Caddy or Traefik requiring a certificate: the connection
        // is dropped.
        (await r.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      r.response.write(jsonEncode({'client': who}));
      await r.response.close();
    });
  });

  tearDownAll(() async {
    await server.close(force: true);
    await certs.dir.delete(recursive: true);
  });

  ServiceApi api(AccessGate? gate) => apiFor(
    manifestFor('sonarr'),
    base: base,
    transport: HttpTransport(HttpClient.new),
    key: 'k3y',
    trustSelfSigned: true,
    gate: gate,
  );

  test('presents a PEM client certificate and the Access token', () async {
    final gate = AccessGate(
      cfClientId: 'id.access',
      cfClientSecret: 'shh',
      cert: certs.bytes('client.pem'),
    );
    expect(gate.certIsPem, isTrue);
    final j = (await api(gate).get('/api/v3/system/status')) as Map;
    expect(j['client'], contains('CN=phone'));
    final h = seen.last.headers;
    expect(h.value('CF-Access-Client-Id'), 'id.access');
    expect(h.value('CF-Access-Client-Secret'), 'shh');
    expect(h.value('X-Api-Key'), 'k3y');
  });

  test('opens a password-protected .p12', () async {
    final gate = AccessGate(
      cert: certs.bytes('client.p12'),
      certPassword: 's3cret',
    );
    expect(gate.certIsPem, isFalse);
    final j = (await api(gate).get('/x')) as Map;
    expect(j['client'], contains('CN=phone'));
  });

  test('a wrong password says so before connecting', () {
    final gate = AccessGate(
      cert: certs.bytes('client.p12'),
      certPassword: 'nope',
    );
    expect(gate.context, throwsA(isA<TlsException>()));
  });

  test('without a certificate the request is refused', () async {
    await expectLater(api(null).get('/x'), throwsA(isA<ApiException>()));
  });

  test('health checks present it too, and say when it is missing', () async {
    final s = ServiceInstance(
      id: 's1',
      integrationId: 'web',
      name: 'Gated',
      addresses: [ServiceAddress(base, kind: AddressKind.public)],
      trustSelfSigned: true,
    );
    final ok = await checkHealth(
      s,
      clients: HttpClient.new,
      gate: AccessGate(cert: certs.bytes('client.pem')),
    );
    expect(ok.health, Health.healthy);
    final missing = await checkHealth(s, clients: HttpClient.new);
    expect(missing.health, Health.down);
    expect(missing.detail, contains('client certificate'));
  });

  test('kept in the keychain, only for https', () async {
    final secrets = MemorySecretStore();
    final g = AccessGate(
      cfClientId: 'id',
      cfClientSecret: 'secret',
      cert: [1, 2, 3],
      certPassword: 'pw',
      certName: 'phone.p12',
    );
    await AccessGate.write(secrets, 's1', g);
    final back = (await AccessGate.read(secrets, 's1'))!;
    expect(back.headers, g.headers);
    expect(back.cert, [1, 2, 3]);
    expect(back.certName, 'phone.p12');
    expect(back.toServer(), {
      'headers': g.headers,
      'cert': base64Encode([1, 2, 3]),
      'password': 'pw',
    });
    await AccessGate.write(secrets, 's1', const AccessGate());
    expect(await AccessGate.read(secrets, 's1'), isNull);
    expect(AccessGate.appliesTo('https://sonarr.example.com'), isTrue);
    expect(AccessGate.appliesTo('http://nas:8989'), isFalse);
    expect(const AccessGate(cfClientId: 'only-id').isEmpty, isTrue);
  });
}
