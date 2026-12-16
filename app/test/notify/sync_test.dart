import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/model/prefs.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/model/wake.dart';
import 'package:labrador/state/providers.dart';
import 'package:labrador/state/sync.dart';
import 'package:labrador/sync/sync.dart';

import '../support/fakes.dart';
import 'notify_test.dart' show home;

/// The server's sync storage, shared by every "device" in a test.
class SyncServer {
  final blobs = <String, (String, DateTime)>{};
  var clock = DateTime.utc(2026, 12, 16, 10);

  Map<String, Object?> get routes => {
    'GET /api/sync': {'salt': 'c2FsdHNhbHRzYWx0'},
  };

  FakeTransport transport() => _SyncTransport(this);
}

class _SyncTransport extends FakeTransport {
  _SyncTransport(this.s) : super(s.routes);
  final SyncServer s;

  @override
  Future<ApiResponse> send(ApiRequest r) async {
    final p = r.url.path;
    if (!p.startsWith('/api/sync/')) return super.send(r);
    requests.add(r);
    final id = p.substring('/api/sync/'.length);
    switch (r.method) {
      case 'GET':
        final b = s.blobs[id];
        if (b == null) return const ApiResponse(404, '{"message":"none"}');
        return ApiResponse(
          200,
          jsonEncode({'data': b.$1, 'updated': b.$2.toIso8601String()}),
        );
      case 'PUT':
        final j = jsonDecode(r.body!) as Map;
        final old = s.blobs[id];
        final base = j['base'] == null
            ? null
            : DateTime.parse(j['base'] as String);
        if (base != null && (old == null || !old.$2.isAtSameMomentAs(base))) {
          return const ApiResponse(409, '{"message":"newer"}');
        }
        s.clock = s.clock.add(const Duration(minutes: 1));
        s.blobs[id] = (j['data'] as String, s.clock);
        return ApiResponse(
          200,
          jsonEncode({'updated': s.clock.toIso8601String()}),
        );
      case 'DELETE':
        s.blobs.remove(id);
        return const ApiResponse(204, '');
    }
    return const ApiResponse(405, '');
  }
}

ServiceInstance svc(String id, String name) => ServiceInstance(
  id: id,
  integrationId: 'sonarr',
  name: name,
  addresses: const [ServiceAddress('http://nas:8989')],
);

Future<(ProviderContainer, MemorySecretStore)> device(
  SyncServer server,
  List<ServiceInstance> services, {
  List<WakeTarget> wake = const [],
}) async {
  final secrets = MemorySecretStore();
  await secrets.write(LabServerLink.tokenKey, 'lbr_t0k');
  for (final s in services) {
    await secrets.write(s.secretKey, 'key-${s.id}');
  }
  final c = ProviderContainer(
    overrides: overridesFor(
      config: AppConfig(
        onboarded: true,
        server: home,
        services: services,
        wakeTargets: wake,
      ),
      transport: server.transport(),
      secrets: secrets,
    ),
  );
  addTearDown(c.dispose);
  return (c, secrets);
}

void main() {
  setUp(() => SyncController.iterations = 1000);

  test('sealed setups open only with the same passphrase', () async {
    final a = await SyncKey.derive(
      'correct horse battery',
      'salt',
      iterations: 1000,
    );
    final b = await SyncKey.derive(
      'correct horse battery',
      'salt',
      iterations: 1000,
    );
    final other = await SyncKey.derive(
      'correct horse battery',
      'other salt',
      iterations: 1000,
    );
    expect(a.id, b.id);
    expect(a.id, hasLength(64));
    expect(other.id, isNot(a.id));
    final sealed = await seal(a, {'hello': 'world'});
    expect(sealed, isNot(contains('world')));
    expect(await open(b, sealed), {'hello': 'world'});
    expect(() => open(other, sealed), throwsA(isA<WrongPassphrase>()));
    expect(SyncKey.fromSaved(a.saved).id, a.id);
  });

  test('two devices end up with each other\'s services and keys', () async {
    final server = SyncServer();
    final (laptop, laptopKeys) = await device(
      server,
      [svc('a1', 'Sonarr')],
      wake: [
        const WakeTarget(id: 'w1', name: 'Gaming PC', mac: 'AA:BB:CC:DD:EE:FF'),
      ],
    );
    final (phone, phoneKeys) = await device(server, [svc('b1', 'Radarr')]);
    await laptopKeys.write('service/a1/gate', '{"headers":{}}');

    await laptop.read(syncProvider.notifier).turnOn('short');
    expect(laptop.read(syncProvider).error, contains('at least'));

    await laptop.read(syncProvider.notifier).turnOn('correct horse battery');
    expect(laptop.read(syncProvider).error, isNull);
    expect(server.blobs, hasLength(1));
    final id = laptop.read(configProvider).sync.id!;
    expect(server.blobs[id]!.$1, isNot(contains('key-a1')));
    expect(await laptopKeys.read(SyncPrefs.keyKey), isNotNull);

    await phone.read(syncProvider.notifier).turnOn('correct horse battery');
    expect(phone.read(syncProvider).message, contains('1 service came'));
    expect(phone.read(configProvider).services.map((s) => s.id), ['b1', 'a1']);
    expect(phone.read(configProvider).wakeTargets.single.name, 'Gaming PC');
    expect(await phoneKeys.read('service/a1/credential'), 'key-a1');
    expect(await phoneKeys.read('service/a1/gate'), '{"headers":{}}');

    // The laptop's next sync brings the phone's.
    await laptop.read(syncProvider.notifier).syncNow();
    expect(laptop.read(configProvider).services.map((s) => s.id), ['a1', 'b1']);
    expect(await laptopKeys.read('service/b1/credential'), 'key-b1');
    // And a copy edited here isn't overwritten by the other device's.
    expect(await laptopKeys.read('service/a1/credential'), 'key-a1');

    await laptop.read(syncProvider.notifier).turnOff(forget: true);
    expect(server.blobs, isEmpty);
    expect(laptop.read(configProvider).sync.on, isFalse);
    expect(await laptopKeys.read(SyncPrefs.keyKey), isNull);
  });

  test(
    'another device syncing in between is merged, not overwritten',
    () async {
      final server = SyncServer();
      final (laptop, _) = await device(server, [svc('a1', 'Sonarr')]);
      final (phone, _) = await device(server, [svc('b1', 'Radarr')]);
      await laptop.read(syncProvider.notifier).turnOn('correct horse battery');
      await phone.read(syncProvider.notifier).turnOn('correct horse battery');
      // The phone synced after the laptop: the laptop reads that newer copy
      // first and merges, so nothing the phone added is lost.
      await laptop
          .read(configProvider.notifier)
          .upsertService(svc('a2', 'Lidarr'));
      await laptop.read(syncProvider.notifier).syncNow();
      expect(laptop.read(syncProvider).error, isNull);
      expect(laptop.read(configProvider).services.map((s) => s.id).toSet(), {
        'a1',
        'a2',
        'b1',
      });
      final setup = await open(
        SyncKey.fromSaved(
          (await laptop.read(secretsProvider).read(SyncPrefs.keyKey))!,
        ),
        server.blobs.values.single.$1,
      );
      expect(
        {for (final s in setup['services'] as List) (s as Map)['id']},
        {'a1', 'a2', 'b1'},
      );
    },
  );
}
