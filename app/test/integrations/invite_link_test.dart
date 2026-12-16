import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/server/invite_link.dart';
import 'package:labrador/state/services.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'lab_server_test.dart' show serverRoutes;
import 'screens_test.dart' show done, pump, settle;

/// Answers like [FakeTransport], except that [away] hosts can't be reached
/// (a phone that left home Wi-Fi).
class RoamingTransport extends FakeTransport {
  RoamingTransport(super.routes);
  final away = <String>{};

  @override
  Future<ApiResponse> send(ApiRequest r) {
    if (away.contains(r.url.host)) {
      requests.add(r);
      throw ApiException(0, 'No route to host ${r.url.host}');
    }
    return super.send(r);
  }
}

void main() {
  group('invite link', () {
    const full = InviteLink(
      server: 'http://192.168.1.5:8470',
      code: 'ABCD-EFGH-JKLM',
      tailnet: 'http://100.64.0.7',
      control: 'https://hs.example.com',
      authKey: 'hskey-1',
    );

    test('round-trips through its URI', () {
      final u = full.toUri();
      expect(u.scheme, 'labrador');
      expect(u.host, 'join');
      final back = InviteLink.parse(u)!;
      expect(back.server, full.server);
      expect(back.code, full.code);
      expect(back.tailnet, full.tailnet);
      expect(back.control, full.control);
      expect(back.authKey, full.authKey);
    });

    test('is found inside a pasted message', () {
      final msg =
          'Join my Labrador server: ${full.toUri()}\nOr enter it by hand.';
      expect(InviteLink.find(msg)?.code, 'ABCD-EFGH-JKLM');
      expect(InviteLink.find('http://192.168.1.5:8470'), isNull);
      expect(InviteLink.parse(Uri.parse('labrador://join?server=x')), isNull);
      expect(
        InviteLink.parse(Uri.parse('https://join?server=x&code=y')),
        isNull,
      );
    });

    test('without Tailscale it carries only the server and code', () {
      final u = const InviteLink(server: 'http://nas:8470', code: 'C').toUri();
      expect(u.queryParameters.keys, ['server', 'code']);
    });
  });

  test('the server link puts the address in use first and saves it', () {
    const l = LabServerLink(
      url: 'http://192.168.1.5:8470',
      name: 'Home',
      role: 'member',
      memberId: 'm1',
      tailnetUrl: 'http://100.64.0.7',
    );
    expect(l.base, 'http://192.168.1.5:8470');
    expect(l.urls, ['http://192.168.1.5:8470', 'http://100.64.0.7']);
    final away = l.copyWith(active: () => 'http://100.64.0.7');
    expect(away.base, 'http://100.64.0.7');
    expect(away.urls.first, 'http://100.64.0.7');
    expect(away.proxyUrl('s1'), 'http://100.64.0.7/proxy/s1');
    final back = LabServerLink.fromJson(away.toJson());
    expect(back.tailnetUrl, 'http://100.64.0.7');
    expect(back.base, 'http://100.64.0.7');
    // An address it no longer has is ignored.
    expect(l.copyWith(active: () => 'http://gone').base, l.url);
  });

  group('failover', () {
    const link = LabServerLink(
      url: 'http://192.168.1.5:8470',
      name: 'Home',
      role: 'member',
      memberId: 'm1',
      tailnetUrl: 'http://100.64.0.7',
    );

    test('an unreachable home address moves requests to the tailnet', () async {
      final inner = RoamingTransport({
        'GET /proxy/s1/ping': {'ok': true},
      })..away.add('192.168.1.5');
      var current = link;
      final f = ServerFailover(inner, () => current, (b) async {
        current = current.copyWith(active: () => b);
      });
      final r = await f.send(
        ApiRequest('GET', Uri.parse('http://192.168.1.5:8470/proxy/s1/ping')),
      );
      expect(r.status, 200);
      expect(current.base, 'http://100.64.0.7');
      expect(
        inner.requests.last.url.toString(),
        'http://100.64.0.7/proxy/s1/ping',
      );

      // Back home, the tailnet address is the one that fails over.
      inner.away
        ..clear()
        ..add('100.64.0.7');
      await f.send(
        ApiRequest('GET', Uri.parse('http://100.64.0.7/proxy/s1/ping')),
      );
      expect(current.base, 'http://192.168.1.5:8470');
    });

    test('an answer with an error is not a reason to move', () async {
      final inner = RoamingTransport({});
      var moved = false;
      final f = ServerFailover(inner, () => link, (_) async => moved = true);
      final r = await f.send(
        ApiRequest('GET', Uri.parse('http://192.168.1.5:8470/proxy/s1/x')),
      );
      expect(r.status, 404);
      expect(moved, isFalse);
    });

    test('other hosts are left alone', () async {
      final inner = RoamingTransport({})..away.add('nas');
      final f = ServerFailover(inner, () => link, (_) async {});
      await expectLater(
        f.send(ApiRequest('GET', Uri.parse('http://nas:8989/api'))),
        throwsA(isA<ApiException>()),
      );
      expect(inner.requests, hasLength(1));
    });
  });

  testWidgets(
    'joining from mobile data with a Tailscale invite: signs in, joins over the tailnet',
    (t) async {
      final tr = RoamingTransport({
        ...serverRoutes(),
        'GET /api/info': {
          'app': 'labrador-server',
          'name': 'Home',
          'version': '0.3.0',
          'needsSetup': false,
          'tailnet': {'url': 'http://100.64.0.7'},
        },
      })..away.add('192.168.1.5');
      final backend = FakeBackend();
      await pump(t, services: [], transport: tr, backend: backend);
      await t.tap(find.byKey(const ValueKey('nav-settings')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('joinServer')));
      await settle(t);
      const invite = InviteLink(
        server: 'http://192.168.1.5:8470',
        code: 'GOOD-CODE-1234',
        tailnet: 'http://100.64.0.7',
      );
      await t.enterText(
        find.byKey(const ValueKey('serverUrl')),
        'Join my Labrador server: $invite',
      );
      await settle(t);
      expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('serverCode')))
            .controller!
            .text,
        'GOOD-CODE-1234',
      );
      expect(find.byKey(const ValueKey('joinTailnet')), findsOneWidget);
      expect(find.text('Connect with Tailscale too'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('serverJoin')));
      await settle(t);

      expect(
        backend.calls.where((c) => c.startsWith('tailnetUp null')),
        hasLength(1),
      );
      final join = tr.calls('POST', '/api/join').last;
      expect(join.url.toString(), 'http://100.64.0.7/api/join');
      expect(find.textContaining('Member · 1 shared service'), findsOneWidget);
      await done(t);
    },
  );

  testWidgets('an admin invites with Tailscale included, or not', (t) async {
    final tr = RoamingTransport({
      ...serverRoutes(role: 'admin'),
      'GET /api/info': {
        'app': 'labrador-server',
        'name': 'Home',
        'version': '0.3.0',
        'needsSetup': false,
        'tailnet': {'url': 'http://100.64.0.7'},
      },
      'POST /api/invites': {
        'invite': {
          'id': 'i1',
          'role': 'member',
          'uses': 1,
          'expires': '2030-01-01T00:00:00Z',
        },
        'code': 'NEW1-NEW2-NEW3',
      },
    });
    await pump(t, services: [], transport: tr);
    await t.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('joinServer')));
    await settle(t);
    await t.enterText(
      find.byKey(const ValueKey('serverUrl')),
      '192.168.1.5:8470',
    );
    await t.enterText(
      find.byKey(const ValueKey('serverCode')),
      'GOOD-CODE-1234',
    );
    await t.tap(find.byKey(const ValueKey('serverJoin')));
    await settle(t);

    await t.tap(find.byKey(const ValueKey('inviteMember')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('inviteRole-member')));
    await settle(t);
    String shown() => t
        .widget<SelectableText>(find.byKey(const ValueKey('inviteLink')))
        .data!;
    var l = InviteLink.find(shown())!;
    expect(l.server, 'http://192.168.1.5:8470');
    expect(l.code, 'NEW1-NEW2-NEW3');
    expect(l.tailnet, 'http://100.64.0.7');
    expect(find.text('Include Tailscale'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('inviteTailnet')));
    await settle(t);
    l = InviteLink.find(shown())!;
    expect(l.tailnet, isNull);
    await t.tap(find.text('Done'));
    await done(t);
  });
}
