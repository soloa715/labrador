// End-to-end: the real app, the real native core, a fake lab.
//
// Start `go run -tags ts_omit_logtail ./cmd/labrador-fakelab -env lab.env`
// in core/, then run (see tools/e2e-linux.sh):
//
//   flutter test integration_test -d linux \
//     --dart-define=CONTROL_URL=... --dart-define=WG_CONFIG_B64=...
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:labrador/app.dart';
import 'package:labrador/data/config_store.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/design/widgets.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/state/providers.dart';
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

  // Typing into a desktop text field occasionally doesn't take in CI, so
  // focus it first and check the text landed.
  Future<void> type(WidgetTester t, Key key, String text) async {
    final field = find.byKey(key);
    for (var i = 0; i < 3; i++) {
      await t.ensureVisible(field);
      await t.tap(field);
      await t.pump();
      await t.enterText(field, text);
      await t.pump();
      final ctl = t.widget<TextField>(field).controller;
      if (ctl?.text == text) return;
    }
    fail('text did not land in $key');
  }

  Future<void> tap(WidgetTester t, Key key) async {
    await t.ensureVisible(find.byKey(key));
    await t.pump();
    await t.tap(find.byKey(key));
    await t.pump();
  }

  String progress(WidgetTester t) {
    final f = find.byKey(const ValueKey('discoverProgress'));
    return f.evaluate().isEmpty
        ? '(no progress)'
        : t.widget<Text>(f).data ?? '';
  }

  testWidgets(
    'onboard by Headscale, discover and watch services over tailnet and WireGuard',
    (t) async {
      expect(controlUrl, isNotEmpty, reason: 'pass --dart-define=CONTROL_URL');
      final stateDir = await Directory.systemTemp.createTemp('labrador-e2e-');
      addTearDown(() => stateDir.delete(recursive: true));
      final store = MemoryConfigStore();

      await t.pumpWidget(
        ProviderScope(
          overrides: [
            configStoreProvider.overrideWithValue(store),
            secretsProvider.overrideWithValue(MemorySecretStore()),
            stateDirProvider.overrideWithValue(stateDir.path),
          ],
          child: const LabradorApp(),
        ),
      );
      final c = ProviderScope.containerOf(t.element(find.byType(LabradorApp)));
      String logs() =>
          c.read(backendProvider).logs().reversed.take(15).join(' | ');
      await pumpUntil(t, () => c.read(networkProvider).status?.proxy != null);

      // Onboarding: join the fake lab's control server as with Headscale.
      await tap(t, const ValueKey('getStarted'));
      await t.pumpAndSettle();
      await tap(t, const ValueKey('method-headscale'));
      await t.pumpAndSettle();
      await type(t, const ValueKey('controlUrl'), controlUrl);
      await tap(t, const ValueKey('tailnetConnect'));
      await pumpUntil(
        t,
        () =>
            c.read(networkProvider).tailnetRunning &&
            c.read(networkProvider).tailnet!.peers.isNotEmpty,
        describe: () =>
            'tailnet ${c.read(networkProvider).tailnet?.state} error=${c.read(networkProvider).error} logs=${logs()}',
      );
      // The node's keys are on disk only in encrypted form.
      expect(File('${stateDir.path}/labrador-node.state').existsSync(), isTrue);
      expect(File('${stateDir.path}/tailscaled.state').existsSync(), isFalse);

      await tap(t, const ValueKey('connectContinue'));
      await t.pump(const Duration(milliseconds: 300));

      // Discovery finds the Sonarr look-alike on the tailnet peer "sonarr".
      const sonarrKey = ValueKey('found-http://sonarr:8989');
      await pumpUntil(
        t,
        () => find.byKey(sonarrKey).evaluate().isNotEmpty,
        describe: () =>
            'discovery: ${progress(t)} peers=${c.read(networkProvider).tailnet?.peers.map((p) => '${p.name}/${p.os}/${p.online}')} logs=${logs()}',
      );
      expect(
        find.descendant(
          of: find.byKey(sonarrKey),
          matching: find.text('Sonarr'),
        ),
        findsOneWidget,
      );
      await tap(t, const ValueKey('discoverAdd'));
      await pumpUntil(
        t,
        () => find.byKey(const ValueKey('tile-Sonarr')).evaluate().isNotEmpty,
      );
      expect(c.read(configProvider).onboarded, isTrue);
      expect(
        store.config.services.single.addresses.single.url,
        'http://sonarr:8989',
      );

      // Health check over the tailnet.
      String? health(String name) {
        final s = c
            .read(configProvider)
            .services
            .where((s) => s.name == name)
            .firstOrNull;
        return s == null ? null : c.read(healthProvider)[s.id]?.health.name;
      }

      await pumpUntil(
        t,
        () => health('Sonarr') == Health.healthy.name,
        describe: () => 'sonarr health ${health('Sonarr')}',
      );

      // WireGuard from the Network tab.
      await tap(t, const ValueKey('nav-network'));
      await t.pumpAndSettle();
      final conf = utf8.decode(base64.decode(wgConfigB64));
      await t.ensureVisible(find.byKey(const ValueKey('wgConf')));
      await t.enterText(find.byKey(const ValueKey('wgConf')), conf);
      await tap(t, const ValueKey('wgConnect'));
      await pumpUntil(
        t,
        () => c.read(networkProvider).wireGuard != null,
        describe: () => 'wg error=${c.read(networkProvider).error}',
      );

      // Discover again from Home: Jellyfin behind WireGuard; Sonarr is skipped
      // because it's already added.
      await tap(t, const ValueKey('nav-home'));
      await t.pumpAndSettle();
      await tap(t, const ValueKey('discover'));
      const jfKey = ValueKey('found-http://10.99.0.1:8096');
      await pumpUntil(
        t,
        () => find.byKey(jfKey).evaluate().isNotEmpty,
        describe: () =>
            'discovery over WireGuard: ${progress(t)} logs=${logs()}',
      );
      expect(find.byKey(sonarrKey), findsNothing);
      expect(
        find.descendant(of: find.byKey(jfKey), matching: find.text('Jellyfin')),
        findsOneWidget,
      );
      await tap(t, const ValueKey('discoverAdd'));
      await pumpUntil(
        t,
        () => find.byKey(const ValueKey('tile-Jellyfin')).evaluate().isNotEmpty,
      );
      await pumpUntil(
        t,
        () => health('Jellyfin') == Health.healthy.name,
        describe: () => 'jellyfin health ${health('Jellyfin')}',
      );
      final jf = c
          .read(configProvider)
          .services
          .firstWhere((s) => s.name == 'Jellyfin');
      expect(c.read(healthProvider)[jf.id]!.version, '10.11.0');
      expect(
        jf.addresses.single.kind,
        AddressKind.tunnel,
        reason: 'found through WireGuard',
      );
      // Both tunnels at once: Sonarr is still healthy.
      await c.read(healthProvider.notifier).checkAll();
      expect(health('Sonarr'), Health.healthy.name);

      // L0 web UI: the core serves the service on loopback for a web view.
      final fwd = c.read(backendProvider).forward('http://sonarr:8989');
      expect(fwd.url, startsWith('http://127.0.0.1:'));

      await t.pumpAndSettle();
      for (var i = 0; i < holdSeconds * 4; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
    },
  );
}
