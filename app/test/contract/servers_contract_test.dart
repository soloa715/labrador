/// Contract tests for the server screens: Scryer, Beszel, Komodo and
/// Proxmox Backup Server from tools/contract/up_servers.py. Pterodactyl
/// needs a panel and a node set up by hand, so CI skips it; add
/// `"pterodactyl": {"url", "key"}` to lab.json to run it.
@Tags(['contract'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/beszel/beszel.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/integrations/integration.dart';
import 'package:labrador/integrations/komodo/komodo.dart';
import 'package:labrador/integrations/proxmox_backup/proxmox_backup.dart';
import 'package:labrador/integrations/pterodactyl/pterodactyl.dart';
import 'package:labrador/integrations/scryer/scryer.dart';
import 'package:labrador/state/services.dart' as services;

Map<String, Object?> _loadLab() {
  final f = File(
    Platform.environment['LABRADOR_CONTRACT_LAB'] ??
        '../tools/contract/lab.json',
  );
  return f.existsSync()
      ? (jsonDecode(f.readAsStringSync()) as Map).cast()
      : const {};
}

final lab = _loadLab();

String? skip(String id) => lab.containsKey(id)
    ? null
    : '$id is not in the contract lab (tools/contract/up.sh)';

ServiceApi apiFor(String id, {String? key}) {
  final s = lab[id]! as Map;
  return services.apiFor(
    manifestFor(id),
    base: s['url'] as String,
    transport: HttpTransport(HttpClient.new),
    key: key ?? s['key'] as String?,
    username: s['username'] as String?,
    trustSelfSigned: true,
  );
}

Future<T> until<T>(
  Future<T> Function() read,
  bool Function(T) ok, {
  int seconds = 40,
}) async {
  for (var i = 0; ; i++) {
    final v = await read();
    if (ok(v) || i >= seconds) return v;
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

Matcher rejected() =>
    throwsA(isA<ApiException>().having((e) => e.unauthorized, 'auth', true));

void main() {
  test('every app is recognised and healthy where the app looks', () async {
    for (final id in lab.keys.where(
      (k) => const {
        'scryer',
        'beszel',
        'komodo',
        'proxmox-backup',
        'pterodactyl',
      }.contains(k),
    )) {
      final m = manifestFor(id);
      final api = apiFor(id);
      final page = await api.send('GET', m.fingerprints.first.path);
      final title = RegExp(
        '<title>(.*?)</title>',
        dotAll: true,
      ).firstMatch(page.body)?[1];
      expect(title, contains(m.fingerprints.first.contains), reason: id);
      final health = await api.send('GET', m.healthPath);
      expect(health.status, 200, reason: id);
      if (m.healthPath != '/') {
        expect(health.body, isNot(contains('<html')), reason: id);
      }
    }
  }, skip: lab.isEmpty ? 'contract lab is not running' : null);

  group('Scryer', skip: skip('scryer'), () {
    test('queue, missing, titles, activity and subtitles', () async {
      final c = ScryerClient(apiFor('scryer'));
      expect((await c.queue()).items, isEmpty);
      await c.missing();
      await c.activity();
      final counts = await c.counts();
      final titles = (await c.titles('')).items;
      expect(counts.titles, titles.length);
      expect(titles.map((t) => t.name), contains('Labrador Test Show'));
      expect((await c.titles('no such title')).items, isEmpty);
      expect(await c.subtitles(titles.first.id), isEmpty);
    });

    test('a wrong key is refused', () {
      expect(ScryerClient(apiFor('scryer', key: 'x')).queue(), rejected());
    });
  });

  group('Beszel', skip: skip('beszel'), () {
    test('systems with load, and alerts', () async {
      final api = apiFor('beszel');
      final c = BeszelClient(api);
      final s = (await until(
        c.systems,
        (l) => l.any((s) => s.memory > 0),
      )).single;
      expect(s.status, 'up');
      expect(s.memory, inExclusiveRange(0, 100));
      expect(s.disk, inExclusiveRange(0, 100));
      final a = await c.alerts();
      expect(a.now, isEmpty);
      expect(await BeszelIntegration().dashboard(api), hasLength(3));
    });

    test('a wrong key is refused', () {
      expect(BeszelClient(apiFor('beszel', key: 'x')).systems(), rejected());
    });
  });

  group('Komodo', skip: skip('komodo'), () {
    test('servers, and a deployment through deploy, stop and start', () async {
      final k = KomodoIntegration();
      final api = apiFor('komodo');
      Future<Workload> one() async =>
          (await k.workloads(api))
              .firstWhere((w) => w.name == 'labrador-lab-one');
      final server = (await k.workloads(api))
          .firstWhere((w) => w.kind == WorkloadKind.node);
      expect(server.running, isTrue);
      expect(server.memoryMax, greaterThan(1 << 30));

      await k.act(api, await one(), WorkloadAction.redeploy);
      var w = await until(one, (w) => w.running);
      expect(w.running, isTrue);
      expect(await k.logs(api, w), contains('hello labrador'));
      await k.act(api, w, WorkloadAction.stop);
      w = await until(one, (w) => !w.running);
      expect(w.running, isFalse);
      expect(w.actions, contains(WorkloadAction.start));
      await k.act(api, w, WorkloadAction.start);
      expect((await until(one, (w) => w.running)).running, isTrue);

      final updates = await KomodoClient(api).updates({w.id: w.name});
      expect(updates.first.target, 'labrador-lab-one');
      expect(updates.first.what, 'Start deployment');
      expect(updates.first.success, isTrue);
      expect(await k.dashboard(api), isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a wrong key is refused', () {
      expect(
        KomodoClient(apiFor('komodo', key: 'S-x')).servers(),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('Proxmox Backup Server', skip: skip('proxmox-backup'), () {
    test('datastores, last backups and failed jobs', () async {
      final api = apiFor('proxmox-backup');
      final c = ProxmoxBackupClient(api);
      final d = (await c.datastores()).single;
      expect(d.name, 'main');
      expect(d.fraction, inExclusiveRange(0, 1));
      final b = await c.backups();
      expect(b.map((b) => b.title), containsAll(['VM 100', 'webserver']));
      expect(b.first.last.toUtc().year, 2026);
      final f = await c.failed();
      expect(f.first.title, 'Verify: main');
      expect(f.first.status, contains('verification failed'));
      expect(await ProxmoxBackupIntegration().dashboard(api), hasLength(2));
    });

    test('a wrong secret is refused', () {
      expect(
        ProxmoxBackupClient(apiFor('proxmox-backup', key: 'x')).datastores(),
        rejected(),
      );
    });
  });

  group('Pterodactyl', skip: skip('pterodactyl'), () {
    test('a server through power, commands and both consoles', () async {
      final p = PterodactylIntegration();
      final api = apiFor('pterodactyl');
      Future<Workload> one() async => (await p.workloads(api)).first;
      var w = await one();
      if (!w.running) await p.act(api, w, WorkloadAction.start);
      // The panel keeps a server's state for 20 seconds.
      w = await until(one, (w) => w.running, seconds: 25);
      expect(w.running, isTrue);
      expect(w.memoryMax, greaterThan(0));
      // The node needs a moment before a new container takes input.
      Future<String> ask() async {
        try {
          await PterodactylClient(api)
              .command(w.id, r'echo labrador-$((40+2))');
          await Future<void>.delayed(const Duration(milliseconds: 500));
          return (await p.logs(api, w))!;
        } on ApiException catch (e) {
          return '$e';
        }
      }

      expect(
        await until(ask, (t) => t.contains('labrador-42'), seconds: 15),
        contains('labrador-42'),
      );
      // The same over the WebSocket, as with panel 1.
      api.session['noLogs'] = 'yes';
      expect(await p.logs(api, w), contains('labrador-42'));
      expect(await p.dashboard(api), hasLength(2));
      await p.act(api, w, WorkloadAction.restart);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a wrong key is refused', () {
      expect(
        PterodactylClient(apiFor('pterodactyl', key: 'x')).servers(),
        rejected(),
      );
    });
  });
}
