import '../integrations/api.dart';
import '../integrations/manifest.dart';
import '../model/service.dart';
import '../net/health.dart' show authHeaders;

/// Header with this device's token, separate from Authorization (which
/// many apps use themselves). The server strips it before relaying.
const labTokenHeader = 'X-Labrador-Token';

class ServerInfo {
  const ServerInfo(
    this.name,
    this.version, {
    required this.needsSetup,
    this.tailnetUrl,
    this.controlUrl,
  });
  final String name, version;

  /// No admin yet: the code to enter is the setup code from its log.
  final bool needsSetup;

  /// The server's address on its tailnet, when it is on one.
  final String? tailnetUrl;

  /// Its Headscale server; null means Tailscale.
  final String? controlUrl;
}

class ServerMember {
  const ServerMember({
    required this.id,
    required this.name,
    required this.role,
    this.lastSeen,
  });
  factory ServerMember.fromJson(Map<String, Object?> j) => ServerMember(
    id: j.str('id'),
    name: j.str('name'),
    role: j.str('role', 'member'),
    lastSeen: j.date('lastSeen'),
  );
  final String id, name, role;
  final DateTime? lastSeen;
}

class ServerInvite {
  const ServerInvite({
    required this.id,
    required this.role,
    required this.uses,
    required this.expires,
    this.code,
  });
  factory ServerInvite.fromJson(Map<String, Object?> j, [String? code]) =>
      ServerInvite(
        id: j.str('id'),
        role: j.str('role', 'member'),
        uses: j.integer('uses'),
        expires: j.date('expires') ?? DateTime.now(),
        code: code,
      );
  final String id, role;
  final int uses;
  final DateTime expires;

  /// Only right after it's made; the server keeps a hash.
  final String? code;
}

/// The Labrador server's API.
class LabServerClient {
  LabServerClient(String url, Transport transport, {String? token})
    : api = ServiceApi(
        base: normalizeServerUrl(url),
        transport: transport,
        headers: {labTokenHeader: ?token},
      );
  final ServiceApi api;

  Future<ServerInfo> info() async {
    final j = (await api.get('/api/info')).asMap;
    if (j.str('app') != 'labrador-server') {
      throw const ApiException(
        0,
        'That address answers, but it isn\'t a Labrador server.',
      );
    }
    final tn = j['tailnet'] is Map ? j.obj('tailnet') : null;
    String? opt(String? v) => (v ?? '').isEmpty ? null : v;
    return ServerInfo(
      j.str('name', 'Home'),
      j.str('version'),
      needsSetup: j.boolean('needsSetup'),
      tailnetUrl: opt(tn?.str('url')),
      controlUrl: opt(tn?.str('controlUrl')),
    );
  }

  /// Claims a new server (setup code) or joins one (invite code).
  Future<(String token, ServerMember me, String name)> enter(
    String code,
    String device, {
    required bool setup,
  }) async {
    final j = (await api.post(
      setup ? '/api/setup' : '/api/join',
      body: {'code': code.trim(), 'device': device},
    )).asMap;
    return (
      j.str('token'),
      ServerMember.fromJson(j.obj('member')),
      j.str('name', 'Home'),
    );
  }

  Future<(ServerMember, String name)> me() async {
    final j = (await api.get('/api/me')).asMap;
    return (ServerMember.fromJson(j.obj('member')), j.str('name', 'Home'));
  }

  Future<void> leave() => api.delete('/api/me');

  /// Has the server send a Wake-on-LAN packet on its own network.
  Future<void> wake(String mac, {String? broadcast, int port = 9}) => api.post(
    '/api/wake',
    body: {'mac': mac, 'broadcast': ?broadcast, 'port': port},
  );

  /// The shared services, marked [ServiceInstance.shared].
  Future<List<ServiceInstance>> services() async => [
    for (final s in (await api.get('/api/services')).asMap.list('services'))
      ServiceInstance.fromJson(s.asMap).copyWith(shared: true),
  ];

  /// Replaces what's shared. [credentials] maps service ids to how the
  /// server signs in to them; services left out keep their old ones.
  Future<void> publish(
    List<ServiceInstance> services,
    Map<String, Map<String, Object?>> credentials,
  ) => api.put(
    '/api/services',
    body: {
      'services': [
        for (final s in services)
          {
            ...s.toJson()
              ..remove('pinned')
              ..remove('shared'),
          },
      ],
      'credentials': credentials,
    },
  );

  Future<List<ServerMember>> members() async => [
    for (final m in (await api.get('/api/members')).asMap.list('members'))
      ServerMember.fromJson(m.asMap),
  ];

  Future<void> setRole(String id, String role) =>
      api.patch('/api/members/$id', body: {'role': role});

  Future<void> removeMember(String id) => api.delete('/api/members/$id');

  Future<List<ServerInvite>> invites() async => [
    for (final i in (await api.get('/api/invites')).asMap.list('invites'))
      ServerInvite.fromJson(i.asMap),
  ];

  Future<ServerInvite> createInvite({
    String role = 'member',
    int uses = 1,
    int hours = 72,
  }) async {
    final j = (await api.post(
      '/api/invites',
      body: {'role': role, 'uses': uses, 'hours': hours},
    )).asMap;
    return ServerInvite.fromJson(j.obj('invite'), j.str('code'));
  }

  Future<void> revokeInvite(String id) => api.delete('/api/invites/$id');
}

/// `nas:8470` → `http://nas:8470`, no trailing slash.
String normalizeServerUrl(String url) {
  var u = url.trim();
  if (!u.contains('://')) u = 'http://$u';
  return u.replaceFirst(RegExp(r'/+$'), '');
}

/// How the server signs in to a service for members, worked out here
/// (where each app's scheme is known) so the server needs no per-app code.
/// Null when the service has no credential to share.
Map<String, Object?>? serverCredentials(
  IntegrationManifest m,
  String? key, {
  String? username,
}) {
  if (m.auth == AuthKind.none || (key ?? '').isEmpty) return null;
  return switch (m.auth) {
    AuthKind.apiKeyQuery => {
      'query': {m.authQuery: key},
    },
    AuthKind.subsonic => {'query': subsonicQuery(username ?? '', key!)},
    AuthKind.login => {
      'login': {
        'path': m.loginPath ?? '/login',
        'fields': {'username': username ?? '', 'password': key},
      },
    },
    AuthKind.jsonLogin => {
      'login': {
        'path': m.loginPath ?? '/api/auth',
        'fields': {'password': key},
        'json': true,
      },
    },
    _ => {'headers': authHeaders(m, key, username: username)},
  };
}
