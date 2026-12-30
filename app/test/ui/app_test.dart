import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/app.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/state/providers.dart';
import 'package:labrador/ui/shell.dart';
import 'package:labrador/update/controller.dart';
import 'package:labrador/update/updater.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

Future<ProviderContainer> pumpApp(
  WidgetTester t, {
  AppConfig config = const AppConfig(),
  FakeBackend? backend,
  Map<String, dynamic> health = const {},
  Size size = const Size(400, 860),
  MemorySecretStore? secrets,
  List<Override> extra = const [],
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides:
          overridesFor(
            config: config,
            backend: backend,
            health: health.cast(),
            secrets: secrets,
          ) +
          extra,
      child: const LabradorApp(),
    ),
  );
  await t.pump();
  return ProviderScope.containerOf(t.element(find.byType(LabradorApp)));
}

Future<void> unmount(WidgetTester t) async {
  // Disposes the providers, which stops their timers.
  await t.pumpWidget(const SizedBox());
}

final sonarr = ServiceInstance(
  id: 's1',
  integrationId: 'sonarr',
  name: 'Sonarr',
  addresses: const [ServiceAddress('http://nas:8989')],
);
final jellyfin = ServiceInstance(
  id: 'j1',
  integrationId: 'jellyfin',
  name: 'Jellyfin',
  addresses: const [
    ServiceAddress('http://10.8.0.1:8096', kind: AddressKind.lan),
  ],
);

void main() {
  testWidgets(
    'first run: Tailscale onboarding joins the tailnet with a keychain key',
    (t) async {
      final backend = FakeBackend();
      final secrets = MemorySecretStore();
      final c = await pumpApp(t, backend: backend, secrets: secrets);
      expect(find.text('Your whole homelab,\none app.'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('getStarted')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('method-tailscale')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('controlUrl')),
        findsNothing,
        reason: 'Tailscale needs no server URL',
      );
      await t.tap(find.byKey(const ValueKey('tailnetConnect')));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(backend.calls.single, startsWith('tailnetUp null labrador-'));
      expect(backend.calls.single, endsWith('key=32'));
      expect(await secrets.read(SecretKeys.tailnetStateKey), isNotNull);
      expect(c.read(configProvider).connection.tailnetEnabled, isTrue);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('connectContinue')));
      await t.pumpAndSettle();
      // Discovery runs against the peer "nas"; nothing is open there.
      expect(find.text('Find services'), findsOneWidget);
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('discoverSkip')));
      await t.pumpAndSettle();
      expect(c.read(configProvider).onboarded, isTrue);
      expect(find.text('No services yet'), findsOneWidget);
      await unmount(t);
    },
  );

  testWidgets('Headscale onboarding passes the control URL', (t) async {
    final backend = FakeBackend();
    await pumpApp(t, backend: backend);
    await t.tap(find.byKey(const ValueKey('getStarted')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('method-headscale')));
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const ValueKey('controlUrl')),
      ' https://hs.example.com ',
    );
    await t.tap(find.byKey(const ValueKey('tailnetConnect')));
    await t.pump();
    expect(
      backend.calls.single,
      startsWith('tailnetUp https://hs.example.com '),
    );
    await unmount(t);
  });

  testWidgets('direct (no tunnel) onboarding goes straight to discovery', (
    t,
  ) async {
    await pumpApp(t);
    await t.tap(find.byKey(const ValueKey('getStarted')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('method-direct')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('discoverHosts')), findsOneWidget);
    await unmount(t);
  });

  testWidgets('phone Home shows tiles, needs-attention and the tab bar', (
    t,
  ) async {
    await pumpApp(
      t,
      config: AppConfig(onboarded: true, services: [sonarr, jellyfin]),
      health: {
        's1': healthy('http://nas:8989', version: '4.0.15'),
        'j1': HealthResultDown.result,
      },
    );
    await t.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(const ValueKey('tile-Sonarr')), findsOneWidget);
    expect(find.text('4.0.15'), findsOneWidget);
    expect(find.byKey(const ValueKey('needsAttention')), findsOneWidget);
    expect(find.text('Down'), findsWidgets);
    expect(find.text('Healthy'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('desktop uses the sidebar; Network shows peers and WireGuard', (
    t,
  ) async {
    final backend = FakeBackend();
    await backend.tailnetUp(hostname: 'labrador-linux', stateDir: '/tmp');
    await backend.wireGuardUp('x');
    await pumpApp(
      t,
      size: const Size(1280, 860),
      backend: backend,
      config: const AppConfig(onboarded: true),
    );
    await t.pump(const Duration(seconds: 2));
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Tailnet + WireGuard'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('nav-network')));
    await t.pumpAndSettle();
    expect(find.text('nas'), findsOneWidget);
    expect(find.text('direct'), findsOneWidget);
    expect(find.text('home.example.com:51820'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('adding a service by hand stores the key in the keychain only', (
    t,
  ) async {
    final secrets = MemorySecretStore();
    final c = await pumpApp(
      t,
      config: const AppConfig(onboarded: true),
      secrets: secrets,
    );
    await t.tap(find.byKey(const ValueKey('addService')));
    await t.pumpAndSettle();
    await t.tap(find.byType(DropdownButtonFormField<String>));
    await t.pumpAndSettle();
    // The list opens at the current choice (the last one); go up to Radarr.
    await t.dragUntilVisible(
      find.text('Radarr'),
      find.byType(ListView).last,
      const Offset(0, 200),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Radarr').last);
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const ValueKey('address-0')),
      '192.168.1.5:7878',
    );
    await t.enterText(
      find.widgetWithText(TextField, 'API key (optional)'),
      'secret-key',
    );
    await t.tap(find.byKey(const ValueKey('saveService')));
    await t.pumpAndSettle();
    final s = c.read(configProvider).services.single;
    expect(s.name, 'Radarr');
    expect(s.addresses.single.url, 'http://192.168.1.5:7878');
    expect(s.addresses.single.kind, AddressKind.lan);
    expect(await secrets.read(s.secretKey), 'secret-key');
    expect(s.toJson().toString(), isNot(contains('secret-key')));
    expect(find.byKey(const ValueKey('tile-Radarr')), findsOneWidget);
    await unmount(t);
  });

  testWidgets('light theme renders Home', (t) async {
    await pumpApp(
      t,
      config: AppConfig(
        onboarded: true,
        theme: ThemePref.light,
        services: [sonarr],
      ),
    );
    await t.pumpAndSettle();
    final ctx = t.element(find.byType(Shell));
    expect(Theme.of(ctx).brightness, Brightness.light);
    await unmount(t);
  });

  testWidgets('a newer release on GitHub shows on Home and in Settings', (
    t,
  ) async {
    final c = await pumpApp(
      t,
      config: const AppConfig(onboarded: true),
      extra: [
        currentVersionProvider.overrideWithValue('0.2.0'),
        updaterProvider.overrideWithValue(_FakeUpdater('0.3.0')),
      ],
    );
    await t.pumpAndSettle();
    expect(c.read(updateProvider).phase, UpdatePhase.available);
    expect(find.byKey(const ValueKey('updateBanner')), findsOneWidget);
    expect(find.text('Labrador 0.3.0 is out.'), findsOneWidget);
    await t.tap(find.byTooltip('Not now'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('updateBanner')), findsNothing);

    await t.tap(find.byKey(const ValueKey('openSettings')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('installUpdate')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('This is Labrador 0.2.0.'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('Settings copies the AI agent setup prompt', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpApp(t, config: const AppConfig(onboarded: true));
    await t.tap(find.byKey(const ValueKey('openSettings')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('agentSetup')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(find.byKey(const ValueKey('agentSetup')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('copyAgentPrompt')));
    await t.pumpAndSettle();
    expect(copied, contains('POST http://127.0.0.1:8470/api/setup'));
    expect(
      find.text('Prompt copied. Paste it into your agent.'),
      findsOneWidget,
    );
    await unmount(t);
  });

  testWidgets('development builds don’t check GitHub by themselves', (t) async {
    final fake = _FakeUpdater('9.9.9');
    final c = await pumpApp(
      t,
      config: const AppConfig(onboarded: true),
      extra: [updaterProvider.overrideWithValue(fake)],
    );
    await t.pumpAndSettle();
    expect(fake.checks, 0);
    expect(c.read(updateProvider).phase, UpdatePhase.idle);
    await unmount(t);
  });
}

class _FakeUpdater extends Updater {
  _FakeUpdater(this.version);
  final String version;
  var checks = 0;

  @override
  Future<AppRelease> latest() async {
    checks++;
    return AppRelease(
      version: version,
      tag: 'v$version',
      page: 'https://github.com/soloa715/labrador/releases/tag/v$version',
      notes: '',
      assets: {'labrador-linux-amd64.deb': Uri.parse('https://example/x')},
    );
  }
}
