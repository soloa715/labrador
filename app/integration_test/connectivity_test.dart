// End-to-end: the real app, the real native core, a fake lab.
//
// Start `go run -tags ts_omit_logtail ./cmd/labrador-fakelab -env lab.env`
// in core/, then run (see tools/e2e-linux.sh):
//
//   flutter test integration_test -d linux \
//     --dart-define=CONTROL_URL=... --dart-define=WG_CONFIG_B64=...
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:labrador/main.dart';
import 'package:labrador/spike/controller.dart';
import 'package:material_ui/material_ui.dart';

const controlUrl = String.fromEnvironment('CONTROL_URL');
const wgConfigB64 = String.fromEnvironment('WG_CONFIG_B64');
// Keeps the final screen up for a screenshot (tools/e2e-linux.sh).
const holdSeconds = int.fromEnvironment('HOLD_SECONDS');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpUntil(
    WidgetTester t,
    bool Function() done, {
    Duration timeout = const Duration(seconds: 90),
    String Function()? describe,
  }) async {
    final end = DateTime.now().add(timeout);
    while (!done()) {
      if (DateTime.now().isAfter(end)) {
        fail('timed out; ${describe?.call() ?? ''}');
      }
      await t.pump(const Duration(milliseconds: 250));
    }
  }

  testWidgets('tailnet and WireGuard services are reachable from the app', (
    t,
  ) async {
    expect(controlUrl, isNotEmpty, reason: 'pass --dart-define=CONTROL_URL');
    final c = SpikeController();
    await t.pumpWidget(LabradorSpikeApp(controller: c));
    await pumpUntil(t, () => c.status?.proxy != null);

    // Tailnet: join the fake lab's control server (as with Headscale).
    await t.enterText(find.byKey(const ValueKey('controlUrl')), controlUrl);
    await t.tap(find.byKey(const ValueKey('tailnetConnect')));
    await pumpUntil(
      t,
      () =>
          c.status?.tailnet?.running == true &&
          c.status!.tailnet!.peers.isNotEmpty,
    );
    expect(find.text('sonarr'), findsOneWidget);

    Future<void> fetch(String url) async {
      // Typing into a desktop text field occasionally doesn't take in CI,
      // so focus it first and check the text before pressing Fetch.
      final field = find.byKey(const ValueKey('url'));
      for (var i = 0; i < 3; i++) {
        await t.ensureVisible(field);
        await t.tap(field);
        await t.pump();
        await t.enterText(field, url);
        await t.pump();
        if (find
            .descendant(of: field, matching: find.text(url))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      expect(
        find.descendant(of: field, matching: find.text(url)),
        findsOneWidget,
      );
      final before = c.lastFetch;
      final button = find.byKey(const ValueKey('fetch'));
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pump();
      await pumpUntil(
        t,
        () => !c.busy && c.lastFetch != null && !identical(c.lastFetch, before),
        describe: () =>
            'fetching $url; busy=${c.busy} last=${c.lastFetch?.url} error=${c.error} '
            'logs=${c.core.logs().reversed.take(15).join(' | ')}',
      );
      expect(c.lastFetch!.url, url);
    }

    await fetch('http://sonarr:8989/');
    expect(c.lastFetch!.error, isNull, reason: c.lastFetch!.error);
    expect(c.lastFetch!.status, 200);
    expect(c.lastFetch!.route, 'tailnet');
    expect(c.lastProbe!.status, 200);

    // WireGuard: paste the config, reach a service behind it.
    final conf = utf8.decode(base64.decode(wgConfigB64));
    await t.enterText(find.byKey(const ValueKey('wgConf')), conf);
    await t.tap(find.byKey(const ValueKey('wgConnect')));
    await pumpUntil(t, () => c.status?.wireGuard != null);
    await fetch('http://10.99.0.1:8096/');
    expect(c.lastFetch!.error, isNull, reason: c.lastFetch!.error);
    expect(c.lastFetch!.status, 200);
    expect(c.lastFetch!.route, 'wireguard');

    // Both at once: the tailnet still works with WireGuard up.
    await fetch('http://sonarr.tail-lab.ts.net:8989/');
    expect(c.lastFetch!.status, 200);

    // Web tab: the forwarder serves the tailnet service on loopback.
    final fwd = c.forward('http://sonarr:8989');
    expect(fwd.url, startsWith('http://127.0.0.1:'));

    await fetch('http://sonarr:8989/');
    for (var i = 0; i < holdSeconds * 4; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
  });
}
