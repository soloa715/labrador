import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/security/backup.dart';
import 'package:labrador/security/lock.dart';
import 'package:labrador/state/providers.dart';
import 'package:labrador/sync/sync.dart' show WrongPassphrase;
import 'package:labrador/ui/privacy_ui.dart';
import 'package:labrador/ui/shell.dart';
import 'package:material_ui/material_ui.dart';

import '../integrations/screens_test.dart' show done, pump, settle, svc;
import '../support/fakes.dart';

class FakeAuth implements Authenticator {
  FakeAuth({this.answer = true});
  bool answer;
  int asked = 0;
  @override
  Future<bool> available() async => true;
  @override
  Future<bool> authenticate(String reason) async {
    asked++;
    return answer;
  }
}

class FakeFiles implements SetupFiles {
  String? saved;
  String? toOpen;
  @override
  Future<bool> save(String name, String text) async {
    saved = text;
    return true;
  }

  @override
  Future<String?> pick() async => toOpen;
}

void main() {
  final sonarr = svc('s1', 'sonarr', 'Sonarr', 'http://nas:8989');

  test('setup file: round trip, wrong passphrase, not a setup file', () async {
    final secrets = MemorySecretStore();
    await secrets.write(sonarr.secretKey, 'sonarr-key');
    final text = await SetupFile.export(
      AppConfig(services: [sonarr]),
      secrets,
      'correct horse battery',
      iterations: 1000,
    );
    expect(text, isNot(contains('sonarr-key')));
    expect(text, contains('"kind": "labrador-setup"'));
    final setup = await SetupFile.open(text, 'correct horse battery');
    expect((setup['secrets'] as Map)[sonarr.secretKey], 'sonarr-key');
    await expectLater(
      SetupFile.open(text, 'wrong one here'),
      throwsA(isA<WrongPassphrase>()),
    );
    await expectLater(
      SetupFile.open('{"hello": 1}', 'x'),
      throwsA(isA<FormatException>()),
    );
  });

  testWidgets('app lock: turn on, starts locked, unlocks', (t) async {
    final auth = FakeAuth();
    final c = await pump(
      t,
      services: [sonarr],
      transport: FakeTransport(),
      extra: [authenticatorProvider.overrideWithValue(auth)],
    );
    await settle(t);
    expect(find.byKey(const ValueKey('unlock')), findsNothing);
    await t.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('appLock')));
    await t.tap(find.byKey(const ValueKey('appLock')));
    await settle(t);
    expect(c.read(configProvider).appLock, isTrue);
    expect(auth.asked, 1);

    // A failed check keeps it locked.
    auth.answer = false;
    c.read(lockProvider.notifier).lock();
    await settle(t);
    expect(find.byKey(const ValueKey('unlock')), findsOneWidget);
    expect(find.byType(Shell, skipOffstage: true), findsNothing);
    auth.answer = true;
    await t.tap(find.byKey(const ValueKey('unlock')));
    await settle(t);
    expect(find.byKey(const ValueKey('unlock')), findsNothing);
    await done(t);
  });

  testWidgets('import adds the services from a file', (t) async {
    final secrets = MemorySecretStore();
    await secrets.write(sonarr.secretKey, 'sonarr-key');
    final files = FakeFiles()
      ..toOpen = await t.runAsync(
        () => SetupFile.export(
          AppConfig(services: [sonarr]),
          secrets,
          'correct horse battery',
          iterations: 1000,
        ),
      );
    final c = await pump(
      t,
      services: const [],
      transport: FakeTransport(),
      extra: [setupFilesProvider.overrideWithValue(files)],
    );
    await settle(t);
    await t.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('importSetup')));
    await t.tap(find.byKey(const ValueKey('importSetup')));
    await settle(t);
    await t.enterText(
      find.byKey(const ValueKey('filePassphrase')),
      'correct horse battery',
    );
    await t.tap(find.byKey(const ValueKey('filePassphraseOk')));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await settle(t);
    expect(c.read(configProvider).services.map((s) => s.name), ['Sonarr']);
    expect(await c.read(secretsProvider).read(sonarr.secretKey), 'sonarr-key');
    await done(t);
  });
}
