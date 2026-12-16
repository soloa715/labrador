import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/ui/palette.dart';
import 'package:labrador/ui/service_detail.dart';
import 'package:material_ui/material_ui.dart';

import '../integrations/screens_test.dart' show done, pump, settle, svc;
import '../support/fakes.dart';

void main() {
  test('palette ranking: starts beat words beat letters', () {
    expect(
      paletteScore('son', 'Sonarr')! > paletteScore('son', 'Jason')!,
      isTrue,
    );
    expect(paletteScore('dl', 'Downloads'), isNotNull);
    expect(paletteScore('xyz', 'Sonarr'), isNull);
    expect(
      paletteScore('net', 'Go to Network')! >
          paletteScore('net', 'Find services on my network')!,
      isTrue,
    );
  });

  testWidgets('Ctrl K finds a service and Enter opens it', (t) async {
    final sonarr = svc('s1', 'sonarr', 'Sonarr', 'http://nas:8989');
    final radarr = svc('r1', 'radarr', 'Radarr', 'http://nas:7878');
    await pump(t, services: [sonarr, radarr], transport: FakeTransport());
    await settle(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(t);
    expect(find.byKey(const ValueKey('paletteField')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('paletteField')), 'rad');
    await settle(t);
    expect(find.byKey(const ValueKey('palette-Radarr')), findsOneWidget);
    expect(find.byKey(const ValueKey('palette-Sonarr')), findsNothing);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(find.byType(ServiceDetailScreen), findsOneWidget);
    await done(t);
  });

  testWidgets('phone: the search button opens the palette and goes to a tab', (
    t,
  ) async {
    await pump(
      t,
      services: const [],
      transport: FakeTransport(),
      size: const Size(400, 800),
    );
    await settle(t);
    await t.tap(find.byKey(const ValueKey('search')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('paletteField')), 'network');
    await settle(t);
    await t.tap(find.byKey(const ValueKey('palette-Go to Network')));
    await settle(t);
    expect(find.byKey(const ValueKey('paletteField')), findsNothing);
    await done(t);
  });
}
