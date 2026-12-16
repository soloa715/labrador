import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/app.dart';
import 'package:material_ui/material_ui.dart';

import '../integrations/screens_test.dart'
    show arrRoutes, done, pump, settle, svc;
import '../support/fakes.dart';

final services = [
  svc('s1', 'sonarr', 'Sonarr', 'http://nas:8989'),
  svc('r1', 'radarr', 'Radarr', 'http://nas:7878'),
];

Future<void> meetsGuidelines(WidgetTester t) async {
  final handle = t.ensureSemantics();
  await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(t, meetsGuideline(androidTapTargetGuideline));
  await expectLater(t, meetsGuideline(textContrastGuideline));
  handle.dispose();
}

void main() {
  for (final (name, size) in [
    ('phone', const Size(400, 860)),
    ('desktop', const Size(1280, 900)),
  ]) {
    testWidgets('$name: tabs meet tap-target, label and contrast guidelines', (
      t,
    ) async {
      await pump(
        t,
        services: services,
        transport: FakeTransport(arrRoutes()),
        size: size,
      );
      await settle(t);
      for (final tab in [
        'nav-home',
        'nav-media',
        'nav-downloads',
        'nav-servers',
        'nav-network',
        if (size.width > 840) 'nav-settings',
      ]) {
        await t.tap(find.byKey(ValueKey(tab)));
        await settle(t);
        await meetsGuidelines(t);
      }
      await done(t);
    });

    testWidgets('$name: lays out right to left without overflow', (t) async {
      await pump(
        t,
        services: services,
        transport: FakeTransport(arrRoutes()),
        size: size,
        extra: [textDirectionProvider.overrideWithValue(TextDirection.rtl)],
      );
      await settle(t);
      for (final tab in [
        'nav-home',
        'nav-media',
        'nav-downloads',
        'nav-servers',
        'nav-network',
      ]) {
        await t.tap(find.byKey(ValueKey(tab)));
        await settle(t);
        expect(t.takeException(), isNull, reason: '$tab in RTL');
      }
      expect(
        Directionality.of(t.element(find.byKey(const ValueKey('nav-home')))),
        TextDirection.rtl,
      );
      await done(t);
    });
  }
}
