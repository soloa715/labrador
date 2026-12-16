import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/model/gate.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/state/services.dart';
import 'package:labrador/ui/service_editor.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'screens_test.dart' show arrRoutes, done, pump, settle, svc;

void main() {
  testWidgets(
    'a Cloudflare Access token is saved in the keychain and sent over https only',
    (t) async {
      final s = svc('s1', 'sonarr', 'Sonarr', 'https://sonarr.example.com')
          .copyWith(
            addresses: [
              const ServiceAddress(
                'https://sonarr.example.com',
                kind: AddressKind.public,
              ),
            ],
          );
      final secrets = MemorySecretStore();
      final tr = FakeTransport(arrRoutes());
      final c = await pump(
        t,
        services: [s],
        transport: tr,
        secrets: secrets,
        size: const Size(1200, 2400),
        extra: [
          pickCertFileProvider.overrideWithValue(
            () async => ('broken.p12', [1, 2, 3]),
          ),
        ],
      );
      final ctx = t.element(find.byType(Scaffold).first);
      openServiceEditor(ctx, existing: s);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('gateSection')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('cfClientId')), 'id.access');
      await t.tap(find.byKey(const ValueKey('saveService')));
      await settle(t);
      expect(
        find.textContaining('client secret that goes with'),
        findsOneWidget,
      );
      await t.enterText(find.byKey(const ValueKey('cfClientSecret')), 'shh');

      // A file that isn't a certificate is refused.
      await t.ensureVisible(find.byKey(const ValueKey('certPick')));
      await t.tap(find.byKey(const ValueKey('certPick')));
      await settle(t);
      expect(find.text('Client certificate: broken.p12'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('saveService')));
      await settle(t);
      expect(find.textContaining('can\'t be opened'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('certRemove')));
      await t.tap(find.byKey(const ValueKey('certRemove')));
      await settle(t);

      await t.tap(find.byKey(const ValueKey('saveService')));
      await settle(t);
      final g = (await AccessGate.read(secrets, 's1'))!;
      expect(g.headers, {
        'CF-Access-Client-Id': 'id.access',
        'CF-Access-Client-Secret': 'shh',
      });
      expect(g.hasCert, isFalse);

      final api = await c.read(serviceApiProvider('s1').future);
      await api.get('/api/v3/health');
      final h = tr.calls('GET', '/api/v3/health').last.headers;
      expect(h['CF-Access-Client-Id'], 'id.access');
      expect(h['CF-Access-Client-Secret'], 'shh');
      expect(h['X-Api-Key'], 'key-s1');
      await done(t);
    },
  );

  test('not sent to an http address', () async {
    final secrets = MemorySecretStore();
    await AccessGate.write(
      secrets,
      's1',
      const AccessGate(cfClientId: 'id', cfClientSecret: 'shh'),
    );
    expect(AccessGate.appliesTo('http://nas:8989'), isFalse);
  });
}
