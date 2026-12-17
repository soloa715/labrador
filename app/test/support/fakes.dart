import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:labrador/data/config_store.dart';
import 'package:labrador/data/secrets.dart';
import 'package:labrador/design/widgets.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/model/service.dart';
import 'package:labrador/net/backend.dart';
import 'package:labrador/net/health.dart';
import 'package:labrador/notify/local.dart';
import 'package:labrador/notify/push.dart';
import 'package:labrador/state/events.dart';
import 'package:labrador/state/providers.dart';
import 'package:labrador/state/services.dart';
import 'package:labrador_core/labrador_core.dart';

/// A labrador-core stand-in: no native library, no network.
class FakeBackend implements NetBackend {
  Map<String, Object?>? tailnet;
  Map<String, Object?>? wireGuard;
  final calls = <String>[];
  List<String> openPorts = [];

  @override
  ProxyInfo start() =>
      ProxyInfo(host: '127.0.0.1', port: 1, user: 'labrador', token: 't');

  @override
  CoreStatus status() => CoreStatus.fromJson({
    'version': 'fake',
    'tailnet': tailnet,
    'wireguard': wireGuard,
    'runtime': <String, Object?>{},
  });

  @override
  Future<void> tailnetUp({
    String? controlUrl,
    String? authKey,
    required String hostname,
    required String stateDir,
    List<int>? stateKey,
  }) async {
    calls.add('tailnetUp $controlUrl $hostname key=${stateKey?.length}');
    tailnet = {
      'state': 'Running',
      'self': {
        'name': hostname,
        'dnsName': '$hostname.tail.ts.net',
        'ips': ['100.64.0.9'],
        'os': 'linux',
        'online': true,
      },
      'peers': [
        {
          'name': 'nas',
          'dnsName': 'nas.tail.ts.net',
          'ips': ['100.64.0.2'],
          'os': 'linux',
          'online': true,
          'path': 'direct 1.2.3.4:41641',
        },
      ],
    };
  }

  @override
  Future<void> tailnetDown({bool logout = false}) async {
    calls.add('tailnetDown logout=$logout');
    tailnet = null;
  }

  @override
  Future<void> wireGuardUp(String config) async {
    calls.add('wireGuardUp');
    wireGuard = {
      'addresses': ['10.8.0.2/32'],
      'peers': [
        {
          'publicKey': 'AAAAAAAAAAAAAAAA',
          'endpoint': 'home.example.com:51820',
          'allowedIPs': ['10.8.0.0/24'],
          'lastHandshake': DateTime.now().toIso8601String(),
          'rxBytes': 2048,
          'txBytes': 1024,
        },
      ],
    };
  }

  @override
  void wireGuardDown() {
    calls.add('wireGuardDown');
    wireGuard = null;
  }

  @override
  Future<List<String>> scan(List<String> targets) async => [
    for (final t in targets)
      if (openPorts.contains(t)) t,
  ];

  final forwarded = <({String target, Map<String, String> headers})>[];

  @override
  ForwardInfo forward(String target, {Map<String, String> headers = const {}}) {
    forwarded.add((target: target, headers: headers));
    return ForwardInfo(
      target: target,
      url: 'http://127.0.0.1:9/?labrador_token=x',
    );
  }

  @override
  String route(String hostPort) => 'direct';

  @override
  List<String> logs() => const [];

  @override
  HttpClient httpClient({SecurityContext? context}) =>
      HttpClient(context: context);
}

/// Health that never touches the network: results are set by the test.
class FakeHealth extends HealthController {
  FakeHealth([this.initial = const {}]);
  final Map<String, HealthResult> initial;
  @override
  Map<String, HealthResult> build() => initial;
  @override
  void startPolling([Duration every = const Duration(seconds: 30)]) {}
  @override
  Future<void> checkAll() async {}
  @override
  Future<HealthResult?> check(ServiceInstance s) async => state[s.id];
}

/// A service API stand-in: answers from [routes], keyed by
/// `METHOD /path` (query ignored), with JSON bodies. Unknown routes get 404.
class FakeTransport implements Transport {
  FakeTransport([Map<String, Object?>? routes]) : routes = routes ?? {};
  final Map<String, Object?> routes;
  final requests = <ApiRequest>[];

  @override
  Future<ApiResponse> send(ApiRequest r) async {
    requests.add(r);
    final key = '${r.method} ${r.url.path}';
    if (!routes.containsKey(key)) return const ApiResponse(404, '');
    final v = routes[key];
    if (v is ApiResponse) return v;
    if (v is Object? Function(ApiRequest)) {
      final out = v(r);
      if (out is ApiResponse) return out;
      return ApiResponse(200, jsonEncode(out));
    }
    return ApiResponse(200, v == null ? '' : jsonEncode(v));
  }

  /// The requests made to [method] [path].
  List<ApiRequest> calls(String method, String path) => [
    for (final r in requests)
      if (r.method == method && r.url.path == path) r,
  ];
}

List<Override> overridesFor({
  AppConfig config = const AppConfig(),
  FakeBackend? backend,
  Map<String, HealthResult> health = const {},
  SecretStore? secrets,
  FakeTransport? transport,
  LocalNotifications? notifications,
  PushChannel? push,
  bool followEvents = false,
}) => [
  localNotificationsProvider.overrideWithValue(
    notifications ?? RecordingNotifications(),
  ),
  pushChannelProvider.overrideWithValue(push ?? const NoPush()),
  // Widget tests don't long-poll the server unless they ask to.
  if (!followEvents) eventsProvider.overrideWith(QuietEvents.new),
  transportProvider.overrideWithValue(transport ?? FakeTransport()),
  initialConfigProvider.overrideWithValue(config),
  configStoreProvider.overrideWithValue(MemoryConfigStore(config)),
  secretsProvider.overrideWithValue(secrets ?? MemorySecretStore()),
  backendProvider.overrideWithValue(backend ?? FakeBackend()),
  healthProvider.overrideWith(() => FakeHealth(health)),
];

HealthResult healthy(String url, {String? version}) => HealthResult(
  health: Health.healthy,
  address: ServiceAddress(url),
  latency: const Duration(milliseconds: 12),
  version: version,
);

abstract final class HealthResultDown {
  static final result = HealthResult(
    health: Health.down,
    detail: 'http://10.8.0.1:8096: Connection refused',
  );
}

/// The events controller without its loop.
class QuietEvents extends EventsController {
  @override
  void follow() {}

  @override
  Future<void> startPush() async {}
}
