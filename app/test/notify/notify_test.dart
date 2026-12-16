import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/model/lab_event.dart';
import 'package:labrador/model/prefs.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/notify/local.dart';
import 'package:labrador/notify/push.dart';
import 'package:labrador/state/events.dart';
import 'package:labrador/state/providers.dart';
import 'package:material_ui/material_ui.dart';

import '../integrations/screens_test.dart' show pump, settle;
import '../support/fakes.dart';

const home = LabServerLink(
  url: 'http://labrador:8470',
  name: 'Home',
  role: 'admin',
  memberId: 'm1',
);

Map<String, Object?> ev(int id, String kind, String title) => {
  'id': id,
  'time': '2026-12-16T10:0$id:00Z',
  'kind': kind,
  'title': title,
};

class FakePush implements PushChannel {
  final _c = StreamController<PushTarget>.broadcast();
  final calls = <String>[];
  @override
  bool get supported => true;
  @override
  Future<List<String>> distributors() async => ['io.heckel.ntfy'];
  @override
  Future<bool> register([String? distributor]) async {
    calls.add('register $distributor');
    return true;
  }

  @override
  Future<void> unregister() async => calls.add('unregister');
  @override
  Stream<PushTarget> get endpoints => _c.stream;
  void announce(PushTarget t) => _c.add(t);
}

Future<ProviderContainer> container(
  FakeTransport tr, {
  AppConfig config = const AppConfig(onboarded: true, server: home),
  LocalNotifications? notify,
  PushChannel? push,
}) async {
  final secrets = MemorySecretStore();
  await secrets.write(LabServerLink.tokenKey, 'lbr_t0k');
  final c = ProviderContainer(
    overrides: overridesFor(
      config: config,
      transport: tr,
      secrets: secrets,
      notifications: notify,
      push: push,
      followEvents: true,
    ),
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> until(bool Function() ok) async {
  for (var i = 0; i < 200 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ok(), isTrue);
}

void main() {
  test('follows the feed: old events listed, new ones notified', () async {
    final hold = Completer<Object?>();
    var polls = 0;
    final tr = FakeTransport({
      'GET /api/events': (ApiRequest r) {
        final after = r.url.queryParameters['after'];
        if (after == null) {
          return {
            'events': [ev(1, 'up', 'Plex is back')],
            'last': 1,
          };
        }
        polls++;
        expect(r.url.queryParameters['wait'], '50');
        expect(r.timeout, greaterThan(const Duration(seconds: 50)));
        if (after == '1') {
          return {
            'events': [
              ev(2, 'down', 'Sonarr is down'),
              ev(3, 'imported', 'Severance S02E03 is ready'),
            ],
            'last': 3,
          };
        }
        return hold.future;
      },
    });
    final notify = RecordingNotifications();
    final c = await container(
      tr,
      notify: notify,
      config: const AppConfig(
        onboarded: true,
        server: home,
        notify: NotifyPrefs(kinds: {EventKind.down}),
      ),
    );
    c.read(eventsProvider.notifier).follow();
    await until(() => polls >= 2);
    final s = c.read(eventsProvider);
    expect(s.recent.map((e) => e.id), [3, 2, 1]);
    // Only the kinds this device wants, and never what was there before.
    expect(notify.shown.map((e) => e.title), ['Sonarr is down']);
    expect(
      tr.calls('GET', '/api/events').first.headers['X-Labrador-Token'],
      'lbr_t0k',
    );
  });

  test('push: the endpoint and its keys go to the server', () async {
    final tr = FakeTransport({'PUT /api/push': null, 'DELETE /api/push': null});
    final push = FakePush();
    final c = await container(tr, push: push);
    final ctl = c.read(eventsProvider.notifier);
    expect(await ctl.enablePush('io.heckel.ntfy'), isTrue);
    expect(push.calls, ['register io.heckel.ntfy']);
    push.announce(
      const PushTarget('https://ntfy.sh/upAbc?up=1', p256dh: 'BPk', auth: 'au'),
    );
    await until(() => c.read(configProvider).notify.pushUrl != null);
    final body = jsonDecode(tr.calls('PUT', '/api/push').single.body!) as Map;
    expect(body['url'], 'https://ntfy.sh/upAbc?up=1');
    expect(body['p256dh'], 'BPk');
    expect(body['auth'], 'au');
    expect(body['kinds'], hasLength(EventKind.choosable.length));

    await ctl.disablePush();
    expect(push.calls.last, 'unregister');
    expect(
      tr.calls('DELETE', '/api/push').single.url.queryParameters['url'],
      'https://ntfy.sh/upAbc?up=1',
    );
    expect(c.read(configProvider).notify.pushUrl, isNull);
  });

  test('a pushed message is the server\'s event as JSON', () {
    final e = eventFromPush(
      utf8.encode(jsonEncode(ev(7, 'failed', 'Download failed: x'))),
    );
    expect(e!.id, 7);
    expect(e.kind, EventKind.failed);
    expect(eventFromPush(utf8.encode('not json')), isNull);
  });

  test('notification settings survive a save', () {
    const cfg = AppConfig(
      notify: NotifyPrefs(
        enabled: false,
        kinds: {EventKind.up},
        pushUrl: 'https://ntfy.sh/up1',
      ),
      sync: SyncPrefs(id: 'abc'),
    );
    final back = AppConfig.fromJson(
      jsonDecode(jsonEncode(cfg.toJson())) as Map<String, Object?>,
    );
    expect(back.notify.enabled, isFalse);
    expect(back.notify.kinds, {EventKind.up});
    expect(back.notify.pushUrl, 'https://ntfy.sh/up1');
    expect(back.notify.wants(EventKind.test), isFalse);
    expect(back.sync.id, 'abc');
    expect(const NotifyPrefs().wants(EventKind.imported), isTrue);
  });

  testWidgets('Settings: test button, and an admin adds an ntfy topic', (
    t,
  ) async {
    final tr = FakeTransport({
      'GET /api/me': {
        'name': 'Home',
        'member': {'id': 'm1', 'name': 'Laptop', 'role': 'admin'},
      },
      'GET /api/services': {'services': []},
      'POST /api/notify/test': {
        'event': ev(9, 'test', 'Test'),
        'problems': null,
      },
      'GET /api/notifiers': {'notifiers': [], 'kinds': []},
      'PUT /api/notifiers': {'notifiers': []},
    });
    await pump(
      t,
      services: [],
      transport: tr,
      size: const Size(1200, 2400),
      config: const AppConfig(onboarded: true, server: home),
    );
    await t.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(t);
    expect(find.byKey(const ValueKey('notificationsCard')), findsOneWidget);
    expect(find.byKey(const ValueKey('syncCard')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('notifyTest')));
    await settle(t);
    expect(find.textContaining('Test sent'), findsOneWidget);
    expect(tr.calls('POST', '/api/notify/test'), hasLength(1));

    await t.tap(find.byKey(const ValueKey('serverNotifiers')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('addNotifier')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('notifierUrl')), 'not a url');
    await t.tap(find.byKey(const ValueKey('notifierSave')));
    await settle(t);
    expect(find.textContaining('http or https'), findsOneWidget);
    await t.enterText(
      find.byKey(const ValueKey('notifierUrl')),
      'https://ntfy.sh/my-lab',
    );
    await t.tap(find.text('Service back up').last);
    await t.tap(find.byKey(const ValueKey('notifierSave')));
    await settle(t);
    final body =
        jsonDecode(tr.calls('PUT', '/api/notifiers').single.body!) as Map;
    final n = (body['notifiers'] as List).single as Map;
    expect(n['type'], 'ntfy');
    expect(n['url'], 'https://ntfy.sh/my-lab');
    expect(n['kinds'], isNot(contains('up')));
    expect(n['kinds'], hasLength(EventKind.choosable.length - 1));
    expect(find.byKey(const ValueKey('notifier-0')), findsOneWidget);
  });
}
