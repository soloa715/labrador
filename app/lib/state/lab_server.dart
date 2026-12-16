import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../integrations/api.dart';
import '../integrations/catalog.dart';
import '../model/gate.dart';
import '../model/service.dart';
import '../server/lab_server.dart';
import 'events.dart' show pushChannelProvider;
import 'providers.dart';
import 'services.dart';

/// What the app last heard from its Labrador server.
class LabServerStatus {
  const LabServerStatus({
    this.syncing = false,
    this.error,
    this.lastSync,
    this.onServer,
  });
  final bool syncing;

  /// How many services the server shares (an admin's own count too,
  /// though this device keeps its originals instead of the copies).
  final int? onServer;
  final String? error;
  final DateTime? lastSync;
}

/// Joins, syncs with, shares to and leaves a Labrador server.
class LabServerController extends Notifier<LabServerStatus> {
  @override
  LabServerStatus build() => const LabServerStatus();

  Future<LabServerClient?> client() async {
    final link = ref.read(configProvider).server;
    if (link == null) return null;
    final token = await ref.read(secretsProvider).read(LabServerLink.tokenKey);
    return LabServerClient(
      link.base,
      ref.read(serverTransportProvider),
      token: token,
    );
  }

  /// Checks the address, then claims the server with its setup code or
  /// joins it with an invite code, and loads what it shares. With
  /// [tailnetUrl] (from an invite link) the server is also reached over
  /// the tailnet, which is tried when [url] doesn't answer.
  Future<LabServerLink> connect(
    String url,
    String code, {
    String? device,
    String? tailnetUrl,
  }) async {
    final transport = ref.read(transportProvider);
    final urls = [
      normalizeServerUrl(url),
      if (tailnetUrl != null) normalizeServerUrl(tailnetUrl),
    ];
    late LabServerClient c;
    late ServerInfo info;
    Object? firstError;
    for (final u in urls) {
      try {
        c = LabServerClient(u, transport);
        info = await c.info();
        firstError = null;
        break;
      } on ApiException catch (e) {
        // Not reached: try the next address. Anything else is an answer.
        if (e.status != 0) rethrow;
        firstError ??= e;
      }
    }
    if (firstError != null) throw firstError;
    final (token, me, name) = await c.enter(
      code,
      device ?? _deviceName(),
      setup: info.needsSetup,
    );
    await ref.read(secretsProvider).write(LabServerLink.tokenKey, token);
    final link = LabServerLink(
      url: urls.first,
      name: name,
      role: me.role,
      memberId: me.id,
      tailnetUrl: urls.length > 1 ? urls.last : null,
      active: c.api.base == urls.first ? null : c.api.base,
    );
    await ref.read(configProvider.notifier).setServer(link);
    await sync();
    return link;
  }

  /// Reloads the shared services and this device's role.
  Future<void> sync() async {
    final c = await client();
    final link = ref.read(configProvider).server;
    if (c == null || link == null) return;
    state = LabServerStatus(
      syncing: true,
      lastSync: state.lastSync,
      onServer: state.onServer,
    );
    try {
      final ((me, name), shared) = await both(c.me(), c.services());
      // Re-read: the requests may have moved to another address.
      final now = ref.read(configProvider).server ?? link;
      await ref
          .read(configProvider.notifier)
          .setServer(
            now.copyWith(name: name, role: me.role),
            shared: shared,
          );
      state = LabServerStatus(
        lastSync: DateTime.now(),
        onServer: shared.length,
      );
      ref.read(healthProvider.notifier).checkAll();
    } catch (e) {
      state = LabServerStatus(
        error: e is ApiException && e.unauthorized
            ? 'This device was removed from ${link.name}. Leave the server, then join again with a new invite.'
            : '$e',
        lastSync: state.lastSync,
        onServer: state.onServer,
      );
    }
  }

  /// Shares [services] (this device's own) with everyone on the server,
  /// with their keys. Replaces what was shared before.
  Future<void> share(List<ServiceInstance> services) async {
    final c = await client();
    if (c == null) return;
    final secrets = ref.read(secretsProvider);
    final creds = <String, Map<String, Object?>>{};
    for (final s in services) {
      final gate = await AccessGate.read(secrets, s.id);
      final cred = {
        ...?serverCredentials(
          manifestFor(s.integrationId),
          await secrets.read(s.secretKey),
          username: s.options['username'] as String?,
        ),
        if (gate != null) 'gate': gate.toServer(),
      };
      if (cred.isNotEmpty) creds[s.id] = cred;
    }
    await c.publish(services, creds);
    await sync();
  }

  /// Leaves the server and drops what it shared.
  Future<void> leave() async {
    final c = await client();
    try {
      await c?.leave();
    } catch (_) {
      // Removed already, or unreachable: forget it here anyway.
    }
    await ref.read(secretsProvider).write(LabServerLink.tokenKey, null);
    if (ref.read(configProvider).notify.pushUrl != null) {
      await ref.read(pushChannelProvider).unregister();
      await ref
          .read(configProvider.notifier)
          .setNotify(
            ref.read(configProvider).notify.copyWith(pushUrl: () => null),
          );
    }
    await ref.read(configProvider.notifier).setServer(null);
    state = const LabServerStatus();
  }

  static String _deviceName() {
    try {
      final os = switch (Platform.operatingSystem) {
        'android' => 'Android',
        'macos' => 'Mac',
        'windows' => 'Windows',
        'linux' => 'Linux',
        final o => o,
      };
      final host = Platform.localHostname;
      return host.isEmpty || host == 'localhost' ? os : '$host ($os)';
    } catch (_) {
      return 'Device';
    }
  }
}

final labServerProvider =
    NotifierProvider<LabServerController, LabServerStatus>(
      LabServerController.new,
    );
