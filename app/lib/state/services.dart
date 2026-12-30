import 'dart:async';
import 'dart:io' show TlsException;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../design/widgets.dart' show Health, Metric;
import '../integrations/api.dart';
import '../integrations/catalog.dart';
import '../integrations/registry.dart';
import '../model/gate.dart';
import '../model/service.dart';
import '../net/health.dart' show authHeaders;
import '../server/lab_server.dart' show labTokenHeader;
import 'providers.dart';

/// Failed loads aren't retried by Riverpod: the screens refresh on their
/// own schedule and on demand, and say what went wrong meanwhile.
Duration? noRetry(int _, Object _) => null;

/// How integrations reach services. Overridden in tests.
final transportProvider = Provider<Transport>(
  (ref) => HttpTransport(ref.watch(backendProvider).httpClient),
);

/// Requests to the Labrador server (and through it to shared services).
/// When the address in use can't be reached, as when a phone leaves home
/// Wi-Fi for mobile data, the request is tried at the server's other
/// address (its tailnet one) and that address is kept for what follows.
final serverTransportProvider = Provider<Transport>(
  (ref) => ServerFailover(
    ref.watch(transportProvider),
    () => ref.read(configProvider).server,
    (base) => ref.read(configProvider.notifier).setServerRoute(base),
  ),
);

class ServerFailover implements Transport {
  ServerFailover(this.inner, this.link, this.onSwitch);
  final Transport inner;
  final LabServerLink? Function() link;
  final Future<void> Function(String base) onSwitch;

  @override
  Future<ApiResponse> send(ApiRequest r) async {
    try {
      return await inner.send(r);
    } on ApiException catch (e) {
      final l = link();
      if (e.status != 0 || l == null || l.urls.length < 2) rethrow;
      final url = r.url.toString();
      final from = l.urls
          .where((u) => url == u || url.startsWith('$u/'))
          .firstOrNull;
      if (from == null) rethrow;
      for (final other in l.urls.where((u) => u != from)) {
        final moved = ApiRequest(
          r.method,
          Uri.parse(other + url.substring(from.length)),
          headers: r.headers,
          body: r.body,
          trustSelfSigned: r.trustSelfSigned,
          timeout: r.timeout,
          context: r.context,
        );
        try {
          final resp = await inner.send(moved);
          await onSwitch(other);
          return resp;
        } on ApiException catch (e2) {
          if (e2.status == 0) continue;
          // The server answered there (with an error of its own).
          await onSwitch(other);
          rethrow;
        }
      }
      rethrow;
    }
  }
}

/// Thrown when a service can't be used yet (no address, no key).
class NotReady implements Exception {
  const NotReady(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A service's API at the address that last answered its health check
/// (or its first address), with the key from the keychain.
final serviceApiProvider = FutureProvider.family<ServiceApi, String>((
  ref,
  id,
) async {
  final s = ref.watch(
    configProvider.select(
      (c) => c.services.where((e) => e.id == id).firstOrNull,
    ),
  );
  if (s == null) throw const NotReady('This service was removed.');
  final answered = ref.watch(healthProvider.select((h) => h[id]?.address));
  final address = answered ?? s.addresses.firstOrNull;
  if (address == null) throw const NotReady('This service has no address.');
  final m = manifestFor(s.integrationId);
  if (s.shared) {
    // Through the Labrador server, which adds the key.
    final link = ref.watch(configProvider.select((c) => c.server));
    final token = await ref.watch(secretsProvider).read(LabServerLink.tokenKey);
    if (link == null || token == null) {
      throw const NotReady(
        'This service came from a Labrador server this device left.',
      );
    }
    return ServiceApi(
      base: link.proxyUrl(s.id),
      transport: ref.watch(serverTransportProvider),
      headers: {labTokenHeader: token},
      username: s.options['username'] as String?,
    );
  }
  final key = await ref.watch(secretsProvider).read(s.secretKey);
  final user = s.options['username'] as String?;
  if (m.auth != AuthKind.none && (key ?? '').isEmpty) {
    throw NotReady(
      'Add ${m.name}\'s ${m.secretLabel.toLowerCase()} to see more. ${m.authHint ?? ''}'
          .trim(),
    );
  }
  if (m.usernameLabel != null && (user ?? '').isEmpty) {
    throw NotReady('Add the ${m.usernameLabel!.toLowerCase()} for ${s.name}.');
  }
  final gate = AccessGate.appliesTo(address.url)
      ? await AccessGate.read(ref.watch(secretsProvider), s.id)
      : null;
  if (gate != null && gate.hasCert) {
    try {
      gate.context();
    } on TlsException {
      throw NotReady(
        'The client certificate for ${s.name} can\'t be opened. Check its password, and that the file has the private key too.',
      );
    }
  }
  return apiFor(
    m,
    base: address.url,
    transport: ref.watch(transportProvider),
    key: key,
    username: user,
    trustSelfSigned: s.trustSelfSigned,
    gate: gate,
    device: DeviceToken(
      read: () => ref.read(secretsProvider).read(DeviceToken.keyFor(id)),
      write: (t) => ref.read(secretsProvider).write(DeviceToken.keyFor(id), t),
    ),
  );
}, retry: noRetry);

/// A [ServiceApi] that signs in the way [m]'s app expects.
ServiceApi apiFor(
  IntegrationManifest m, {
  required String base,
  required Transport transport,
  String? key,
  String? username,
  bool trustSelfSigned = false,
  AccessGate? gate,
  DeviceToken? device,
}) => ServiceApi(
  device: device,
  base: base,
  transport: transport,
  headers: {
    ...?gate?.headers,
    ...authHeaders(m, key, username: username),
  },
  context: gate?.context(),
  query: switch (m.auth) {
    AuthKind.apiKeyQuery when key != null => {m.authQuery: key},
    AuthKind.subsonic when key != null => subsonicQuery(username ?? '', key),
    _ => const {},
  },
  trustSelfSigned: trustSelfSigned,
  username: username,
  secret: key,
);

/// Bumped to reload everything a service's screens show.
class RefreshTick extends Notifier<int> {
  RefreshTick(this.id);
  final String id;
  @override
  int build() => 0;
  void bump() => state++;
}

final refreshProvider = NotifierProvider.family<RefreshTick, int, String>(
  RefreshTick.new,
);

/// Declares data for one part of an integration's screens, loaded from the
/// service with [load]. Reloads when the service's address or key changes,
/// on refresh, and every [poll] while something shows it.
FutureProviderFamily<T, String> serviceData<T>(
  Future<T> Function(ServiceApi api) load, {
  Duration? poll,
}) => FutureProvider.autoDispose.family<T, String>((ref, id) async {
  ref.watch(refreshProvider(id));
  if (poll != null) {
    final t = Timer(poll, ref.invalidateSelf);
    ref.onDispose(t.cancel);
  }
  final api = await ref.watch(serviceApiProvider(id).future);
  return load(api);
}, retry: noRetry);

/// L2 numbers for a Home tile, refreshed with each health check.
final dashboardProvider = FutureProvider.autoDispose
    .family<List<Metric>, String>((ref, id) async {
      final r = ref.watch(healthProvider.select((h) => h[id]));
      ref.watch(refreshProvider(id));
      if (r == null || r.health == Health.down) return const [];
      final s = ref
          .read(configProvider)
          .services
          .where((e) => e.id == id)
          .firstOrNull;
      final integration = s == null ? null : integrationFor(s.integrationId);
      if (integration == null) return const [];
      final api = await ref.watch(serviceApiProvider(id).future);
      return integration.dashboard(api);
    }, retry: noRetry);

/// The services that use [integrationIds], in the user's order.
List<ServiceInstance> servicesOf(WidgetRef ref, Set<String> integrationIds) =>
    ref
        .watch(configProvider.select((c) => c.services))
        .where((s) => integrationIds.contains(s.integrationId))
        .toList();

/// Runs a control action against a service: shows what happened in a
/// snack bar and reloads the service's data. Returns whether it worked.
Future<bool> runAction(
  BuildContext context,
  WidgetRef ref,
  String serviceId,
  Future<void> Function(ServiceApi api) action, {
  required String done,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final api = await ref.read(serviceApiProvider(serviceId).future);
    await action(api);
    messenger?.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text('$e')));
    return false;
  } finally {
    if (context.mounted) {
      ref.read(refreshProvider(serviceId).notifier).bump();
    }
  }
}
