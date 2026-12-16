// The real app and native core against the real apps of the contract lab
// (tools/contract/up.sh), saving a screenshot of each native screen:
//
//   flutter test integration_test/screens_test.dart -d linux \
//     --dart-define=LAB_JSON_B64=$(base64 -w0 ../tools/contract/lab.json) \
//     --dart-define=SHOTS_DIR=$PWD/../docs/phase2
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:labrador/app.dart';
import 'package:labrador/data/config_store.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/integrations/ui.dart' show ItemRow;
import 'package:labrador/model/service.dart';
import 'package:labrador/state/providers.dart';
import 'package:labrador/ui/service_detail.dart';
import 'package:material_ui/material_ui.dart';

const labB64 = String.fromEnvironment('LAB_JSON_B64');
const shotsDir = String.fromEnvironment('SHOTS_DIR');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> wait(WidgetTester t, [int ms = 2500]) async {
    final end = DateTime.now().add(Duration(milliseconds: ms));
    while (DateTime.now().isBefore(end)) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    await wait(t, 600);
    if (shotsDir.isEmpty) return;
    final view = binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final size = view.size;
    final image = await layer.toImage(Offset.zero & size, pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$shotsDir/$name.png').writeAsBytes(png!.buffer.asUint8List());
  }

  testWidgets('native screens against the real apps', (t) async {
    if (labB64.isEmpty) {
      markTestSkipped('pass --dart-define=LAB_JSON_B64');
      return;
    }
    final lab = (jsonDecode(utf8.decode(base64.decode(labB64))) as Map)
        .cast<String, Map>();
    final names = {
      'sonarr': 'Sonarr',
      'radarr': 'Radarr',
      'prowlarr': 'Prowlarr',
      'jellyfin': 'Jellyfin',
      'home-assistant': 'Home Assistant',
      'qbittorrent': 'qBittorrent',
      'sabnzbd': 'SABnzbd',
      'docker': 'Docker',
      'portainer': 'Portainer',
    };
    final services = [
      for (final e in names.entries)
        ServiceInstance(
          id: e.key,
          integrationId: e.key,
          name: e.value,
          addresses: [
            ServiceAddress(lab[e.key]!['url'] as String, kind: AddressKind.lan),
          ],
          options: e.key == 'home-assistant'
              ? {
                  'pinnedEntities': [
                    'light.ceiling_lights',
                    'light.kitchen_lights',
                    'lock.front_door',
                    'cover.garage_door',
                    'scene.bedtime',
                    'climate.hvac',
                  ],
                }
              : {'username': ?lab[e.key]!['username'] as String?},
        ),
    ];
    final secrets = MemorySecretStore();
    for (final s in services) {
      if (lab[s.id]!['key'] case final String key) {
        await secrets.write(s.secretKey, key);
      }
    }
    final config = AppConfig(onboarded: true, services: services);
    final stateDir = await Directory.systemTemp.createTemp('labrador-shots-');
    addTearDown(() => stateDir.delete(recursive: true));

    t.view.physicalSize = const Size(1280, 860);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          secretsProvider.overrideWithValue(secrets),
          configStoreProvider.overrideWithValue(MemoryConfigStore(config)),
          initialConfigProvider.overrideWithValue(config),
          stateDirProvider.overrideWithValue(stateDir.path),
        ],
        child: const LabradorApp(),
      ),
    );
    await wait(t, 4000);
    expect(find.text('Lights on'), findsWidgets);
    await shot(t, 'home-desktop');

    Future<void> detail(String id) async {
      final ctx = t.element(find.byType(Scaffold).first);
      openServiceDetail(ctx, id);
      await wait(t, 3000);
    }

    Future<void> back() async {
      t
          .state<NavigatorState>(find.byType(Navigator).first)
          .popUntil((r) => r.isFirst);
      await wait(t, 800);
    }

    await detail('jellyfin');
    expect(find.text('Library'), findsOneWidget);
    await shot(t, 'jellyfin');
    await back();

    await detail('home-assistant');
    expect(find.text('Ceiling Lights'), findsOneWidget);
    await shot(t, 'home-assistant');
    await t.tap(find.byKey(const ValueKey('haAllEntities')));
    await wait(t);
    await shot(t, 'home-assistant-entities');
    await back();

    await detail('sonarr');
    expect(find.text('Next 7 days'), findsOneWidget);
    await shot(t, 'sonarr');
    await back();

    await detail('prowlarr');
    expect(find.text('Test Usenet'), findsOneWidget);
    await shot(t, 'prowlarr');
    await back();

    await t.tap(find.byKey(const ValueKey('nav-media')));
    await wait(t);
    await t.enterText(find.byKey(const ValueKey('mediaSearch')), 'bunny');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await wait(t, 3000);
    await shot(t, 'media-search');

    await t.tap(find.byKey(const ValueKey('nav-downloads')));
    await wait(t, 4000);
    expect(find.textContaining('Big Buck Bunny'), findsWidgets);
    expect(find.text('Labrador test download'), findsOneWidget);
    await shot(t, 'downloads');

    await t.tap(find.byKey(const ValueKey('nav-servers')));
    await wait(t, 4000);
    expect(find.textContaining('scratch'), findsWidgets);
    await shot(t, 'servers');
    final menu = find.descendant(
      of: find.ancestor(
        of: find.text('labrador-contract-scratch-1'),
        matching: find.byType(ItemRow),
      ),
      matching: find.byType(PopupMenuButton<Object>),
    );
    // The lab now runs more containers, so the row starts below the fold:
    // scroll it in and let a frame lay it out before tapping.
    await t.ensureVisible(menu.first);
    await wait(t, 500);
    await t.tap(menu.first);
    await wait(t, 800);
    await t.tap(find.text('Logs').last);
    await wait(t, 3000);
    expect(find.textContaining('labrador scratch up'), findsOneWidget);
    await shot(t, 'container-logs');
    await back();

    // Phone layout.
    t.view.physicalSize = const Size(412, 900);
    await t.tap(find.byKey(const ValueKey('nav-home')));
    await wait(t);
    await shot(t, 'home-phone');
    await t.tap(find.byKey(const ValueKey('nav-downloads')));
    await wait(t, 3000);
    await shot(t, 'downloads-phone');
    await t.tap(find.byKey(const ValueKey('nav-servers')));
    await wait(t, 3000);
    await shot(t, 'servers-phone');
    await t.pumpWidget(const SizedBox());
  });
}
