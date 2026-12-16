import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/model/wake.dart';
import 'package:labrador/net/wake.dart';
import 'package:labrador/state/providers.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'more_apps_test.dart' show pihole, piholeRoutes;
import 'screens_test.dart' show done, pump, settle;

Future<void> openNetwork(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('nav-network')));
  await settle(t);
}

void main() {
  group('Wake-on-LAN', () {
    test('reads MAC addresses however they are written', () {
      for (final m in [
        '00:11:22:AA:BB:CC',
        '00-11-22-aa-bb-cc',
        '0011.22aa.bbcc',
        '001122AABBCC',
        ' 00 11 22 aa bb cc ',
      ]) {
        expect(normalizeMac(m), '00:11:22:aa:bb:cc', reason: m);
      }
      for (final m in ['', '00:11:22:aa:bb', '00:11:22:aa:bb:cg', 'nas']) {
        expect(normalizeMac(m), isNull, reason: m);
      }
      expect(isIpv4('192.168.1.255'), isTrue);
      expect(isIpv4('255.255.255.255'), isTrue);
      expect(isIpv4('192.168.1.256'), isFalse);
      expect(isIpv4('lab.local'), isFalse);
      expect(isIpv4('01.2.3.4'), isFalse);
    });

    test('magic packet is six 0xFF then the MAC sixteen times', () {
      final p = magicPacket('00:11:22:aa:bb:cc');
      expect(p, hasLength(102));
      expect(p.sublist(0, 6), List.filled(6, 0xff));
      for (var i = 0; i < 16; i++) {
        expect(p.sublist(6 + i * 6, 12 + i * 6), [
          0,
          0x11,
          0x22,
          0xaa,
          0xbb,
          0xcc,
        ]);
      }
      expect(() => magicPacket('nope'), throwsFormatException);
    });

    test('sends the packet over UDP', () async {
      final pc = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(pc.close);
      final got = Completer<Datagram>();
      pc.listen((e) {
        final d = e == RawSocketEvent.read ? pc.receive() : null;
        if (d != null && !got.isCompleted) got.complete(d);
      });
      await sendLocalWake('00:11:22:aa:bb:cc', '127.0.0.1', pc.port);
      final d = await got.future.timeout(const Duration(seconds: 3));
      expect(d.data, magicPacket('00:11:22:aa:bb:cc'));
    });

    test('devices to wake are saved with the config', () {
      final c = AppConfig(
        wakeTargets: [
          const WakeTarget(
            id: 'w1',
            name: 'Gaming PC',
            mac: '00:11:22:aa:bb:cc',
          ),
          const WakeTarget(
            id: 'w2',
            name: 'NAS',
            mac: '00:11:22:aa:bb:cd',
            broadcast: '192.168.1.255',
            port: 7,
            viaServer: false,
          ),
        ],
      );
      final j = jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>;
      expect((j['wake'] as List).first, {
        'id': 'w1',
        'name': 'Gaming PC',
        'mac': '00:11:22:aa:bb:cc',
      });
      final back = AppConfig.fromJson(j).wakeTargets;
      expect(back.map((w) => w.name), ['Gaming PC', 'NAS']);
      expect(back[1].broadcast, '192.168.1.255');
      expect(back[1].port, 7);
      expect(back[1].viaServer, isFalse);
      expect(AppConfig.fromJson(const {}).wakeTargets, isEmpty);
    });

    testWidgets('add a PC, then wake it from this device', (t) async {
      final sent = <(String, String, int)>[];
      await pump(
        t,
        services: const [],
        transport: FakeTransport(),
        extra: [
          localWakeProvider.overrideWithValue(
            (mac, b, port) async => sent.add((mac, b, port)),
          ),
        ],
      );
      await openNetwork(t);
      expect(
        find.textContaining('Add Pi-hole or AdGuard Home'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const ValueKey('wakeAdd')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('wakeName')), 'Gaming PC');
      await t.enterText(find.byKey(const ValueKey('wakeMac')), 'nope');
      await t.tap(find.byKey(const ValueKey('wakeSave')));
      await settle(t);
      expect(find.byKey(const ValueKey('wakeError')), findsOneWidget);
      await t.enterText(
        find.byKey(const ValueKey('wakeMac')),
        '00-11-22-AA-BB-CC',
      );
      await t.enterText(
        find.byKey(const ValueKey('wakeBroadcast')),
        '192.168.1.255',
      );
      await t.tap(find.byKey(const ValueKey('wakeSave')));
      await settle(t);
      expect(find.text('Gaming PC'), findsOneWidget);
      expect(find.text('00:11:22:aa:bb:cc · from this device'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'Wake'));
      await settle(t);
      expect(sent, [('00:11:22:aa:bb:cc', '192.168.1.255', 9)]);
      expect(
        find.textContaining('Sent Gaming PC a wake packet'),
        findsOneWidget,
      );
      await done(t);
    });

    testWidgets('linked to a Labrador server, the server sends it', (t) async {
      final sent = <(String, String, int)>[];
      final tr = FakeTransport({'POST /api/wake': null});
      final secrets = MemorySecretStore();
      await secrets.write(LabServerLink.tokenKey, 'tok1');
      final c = await pump(
        t,
        services: const [],
        transport: tr,
        config: const AppConfig(
          onboarded: true,
          server: LabServerLink(
            url: 'http://nas:8470',
            name: 'Home',
            role: 'member',
            memberId: 'm1',
          ),
          wakeTargets: [
            WakeTarget(id: 'w1', name: 'NAS', mac: '00:11:22:aa:bb:cc'),
          ],
        ),
        secrets: secrets,
        extra: [
          localWakeProvider.overrideWithValue(
            (mac, b, port) async => sent.add((mac, b, port)),
          ),
        ],
      );
      await openNetwork(t);
      expect(
        find.text('00:11:22:aa:bb:cc · from the Labrador server'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const ValueKey('wake-w1')));
      await settle(t);
      final call = tr.calls('POST', '/api/wake').single;
      expect(call.url.toString(), 'http://nas:8470/api/wake');
      expect(call.headers['X-Labrador-Token'], 'tok1');
      expect(jsonDecode(call.body!), {
        'mac': '00:11:22:aa:bb:cc',
        'broadcast': '255.255.255.255',
        'port': 9,
      });
      expect(sent, isEmpty);
      expect(
        find.textContaining('The Labrador server sent NAS a wake packet'),
        findsOneWidget,
      );

      // Turned off for this device: sent locally instead.
      await t.tap(find.text('NAS'));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('wakeViaServer')));
      await t.tap(find.byKey(const ValueKey('wakeSave')));
      await settle(t);
      expect(c.read(configProvider).wakeTargets.single.viaServer, isFalse);
      await t.tap(find.byKey(const ValueKey('wake-w1')));
      await settle(t);
      expect(sent, hasLength(1));

      // And removed.
      await t.tap(find.text('NAS'));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('wakeRemove')));
      await settle(t);
      expect(c.read(configProvider).wakeTargets, isEmpty);
      await done(t);
    });
  });

  testWidgets('DNS blocking: pause Pi-hole for an hour from Network', (
    t,
  ) async {
    final tr = FakeTransport(piholeRoutes());
    await pump(t, services: [pihole], transport: tr);
    await openNetwork(t);
    expect(
      find.textContaining('Blocking · 48k queries · 12.7% blocked'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const ValueKey('dnsSwitch-ph1')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('dnsPause-1h')));
    await settle(t);
    final post = tr.calls('POST', '/api/dns/blocking').single;
    expect(jsonDecode(post.body!), {'blocking': false, 'timer': 3600});
    expect(find.text('Pi-hole: blocking paused for 1 h'), findsOneWidget);
    await settle(t);
    expect(find.textContaining('Paused · back on in'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('dnsSwitch-ph1')));
    await settle(t);
    expect(jsonDecode(tr.calls('POST', '/api/dns/blocking').last.body!), {
      'blocking': true,
      'timer': null,
    });
    await done(t);
  });
}
