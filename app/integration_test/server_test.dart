// The real app joining a fresh labrador-server of the contract lab as its
// admin, sharing the lab and making an invite, with screenshots:
//
//   flutter test integration_test/server_test.dart -d linux \
//     --dart-define=LAB_JSON_B64=$(base64 -w0 ../tools/contract/lab.json) \
//     --dart-define=SHOTS_DIR=$PWD/../docs/server
//
// Skipped when the server already has an admin (CI's contract tests claim
// it first).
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
import 'package:labrador/model/service.dart';
import 'package:labrador/state/providers.dart';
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
    final image = await layer.toImage(Offset.zero & view.size, pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(shotsDir).create(recursive: true);
    await File('$shotsDir/$name.png').writeAsBytes(png!.buffer.asUint8List());
  }

  testWidgets('admin claims the server, shares the lab, invites', (t) async {
    if (labB64.isEmpty) {
      markTestSkipped('pass --dart-define=LAB_JSON_B64');
      return;
    }
    final lab = (jsonDecode(utf8.decode(base64.decode(labB64))) as Map)
        .cast<String, Map>();
    final server = lab['labrador-server'];
    if (server == null) {
      markTestSkipped('no labrador-server in the lab');
      return;
    }
    final info = await HttpClient()
        .getUrl(Uri.parse('${server['url']}/api/info'))
        .then((r) => r.close())
        .then((r) => r.transform(utf8.decoder).join());
    if (!info.contains('"needsSetup":true')) {
      markTestSkipped('the lab server already has an admin');
      return;
    }
    final names = {
      'sonarr': 'Sonarr',
      'jellyfin': 'Jellyfin',
      'home-assistant': 'Home Assistant',
      'qbittorrent': 'qBittorrent',
      'docker': 'Docker',
    };
    final services = [
      for (final e in names.entries)
        ServiceInstance(
          id: e.key,
          integrationId: e.key,
          name: e.value,
          addresses: [ServiceAddress(lab[e.key]!['url'] as String)],
          options: {'username': ?lab[e.key]!['username'] as String?},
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
    await wait(t, 3000);
    await t.tap(find.byKey(const ValueKey('nav-settings')));
    await wait(t);
    await shot(t, 'settings-no-server');

    await t.tap(find.byKey(const ValueKey('joinServer')));
    await wait(t, 800);
    await t.enterText(
      find.byKey(const ValueKey('serverUrl')),
      server['url'] as String,
    );
    await t.enterText(
      find.byKey(const ValueKey('serverCode')),
      server['setupCode'] as String,
    );
    await shot(t, 'join-dialog');
    await t.tap(find.byKey(const ValueKey('serverJoin')));
    await wait(t, 3000);
    expect(find.textContaining('Admin'), findsWidgets);

    await t.tap(find.byKey(const ValueKey('shareServices')));
    await wait(t);
    await shot(t, 'share-services');
    await t.tap(find.byKey(const ValueKey('shareSave')));
    await wait(t, 3000);
    // Five shared, plus the server's own Docker (its socket is mounted).
    expect(find.textContaining('6 shared services'), findsOneWidget);
    await shot(t, 'settings-admin');

    await t.tap(find.byKey(const ValueKey('inviteMember')));
    await wait(t, 800);
    await t.tap(find.byKey(const ValueKey('inviteRole-member')));
    await wait(t, 2000);
    expect(find.byKey(const ValueKey('inviteCode')), findsOneWidget);
    await shot(t, 'invite-code');
    await t.tap(find.text('Done'));
    await wait(t, 800);

    await t.tap(find.byKey(const ValueKey('serverMembers')));
    await wait(t, 2000);
    await shot(t, 'members');
    await t.pumpWidget(const SizedBox());
  });
}
