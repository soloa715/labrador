// Runs against the real native library, built by the hook for the host.
import 'dart:convert';
import 'dart:io';

import 'package:labrador_core/labrador_core.dart';
import 'package:test/test.dart';

void main() {
  final core = LabradorCore.instance;

  tearDownAll(core.stop);

  test('version', () {
    expect(core.version(), isNotEmpty);
  });

  test('proxy fetches a local server through the core', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      r.response.write('hello from ${r.uri.path}');
      r.response.close();
    });
    addTearDown(server.close);

    final p = core.start();
    expect(p.port, greaterThan(0));
    final client = proxiedHttpClient(p);
    addTearDown(client.close);
    final req = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/dart'),
    );
    final resp = await req.close();
    expect(resp.statusCode, 200);
    expect(await resp.transform(utf8.decoder).join(), 'hello from /dart');
  });

  test('probe reports route and status', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) => r.response.close());
    addTearDown(server.close);
    final r = await core.probe('http://127.0.0.1:${server.port}/');
    expect(r.route, 'direct');
    expect(r.status, 200);
  });

  test('scan finds an open port', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final open = '127.0.0.1:${server.port}';
    expect(await core.scan([open, '127.0.0.1:1']), [open]);
  });

  test('status has proxy and no telemetry', () {
    core.start();
    final s = core.status();
    expect(s.proxy, isNotNull);
    expect(s.telemetryCompiledIn, isFalse);
  });

  test('errors surface as CoreException', () {
    expect(() => core.call('nope'), throwsA(isA<CoreException>()));
    expect(() => core.forward('ftp://x'), throwsA(isA<CoreException>()));
  });
}
