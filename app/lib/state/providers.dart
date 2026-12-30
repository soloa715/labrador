import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:labrador_core/labrador_core.dart';

import '../data/config_store.dart';
import '../integrations/api.dart' show DeviceToken;
import '../design/widgets.dart' show Health;
import '../data/secrets.dart';
import '../model/gate.dart';
import '../model/prefs.dart';
import '../model/service.dart';
import '../model/wake.dart';
import '../net/backend.dart';
import '../net/health.dart';

/// Overridden in main() (and in tests).
final secretsProvider = Provider<SecretStore>((ref) => MemorySecretStore());
final configStoreProvider = Provider<ConfigStore>((ref) => MemoryConfigStore());
final initialConfigProvider = Provider<AppConfig>((ref) => const AppConfig());
final backendProvider = Provider<NetBackend>((ref) => CoreBackend());

/// Folder for the tailnet node's state (encrypted with a keychain key).
final stateDirProvider = Provider<String>((ref) => Directory.systemTemp.path);

/// The app's saved configuration. Every change is written to disk.
class ConfigController extends Notifier<AppConfig> {
  @override
  AppConfig build() => ref.read(initialConfigProvider);

  Future<void> _set(AppConfig c) async {
    state = c;
    await ref.read(configStoreProvider).save(c);
  }

  Future<void> setTheme(ThemePref t) => _set(state.copyWith(theme: t));
  Future<void> setConnection(ConnectionSettings c) =>
      _set(state.copyWith(connection: c));
  Future<void> finishOnboarding() => _set(state.copyWith(onboarded: true));

  Future<void> upsertService(ServiceInstance s) {
    final list = [...state.services];
    final i = list.indexWhere((e) => e.id == s.id);
    if (i < 0) {
      list.add(s);
    } else {
      list[i] = s;
    }
    return _set(state.copyWith(services: list));
  }

  Future<void> addServices(Iterable<ServiceInstance> add) =>
      _set(state.copyWith(services: [...state.services, ...add]));

  Future<void> removeService(String id) async {
    await ref.read(secretsProvider).write('service/$id/credential', null);
    await ref.read(secretsProvider).write(AccessGate.keyFor(id), null);
    await ref.read(secretsProvider).write(DeviceToken.keyFor(id), null);
    await _set(
      state.copyWith(
        services: state.services.where((s) => s.id != id).toList(),
      ),
    );
  }

  Future<void> upsertWakeTarget(WakeTarget w) {
    final list = [...state.wakeTargets];
    final i = list.indexWhere((e) => e.id == w.id);
    if (i < 0) {
      list.add(w);
    } else {
      list[i] = w;
    }
    return _set(state.copyWith(wakeTargets: list));
  }

  Future<void> removeWakeTarget(String id) => _set(
    state.copyWith(
      wakeTargets: state.wakeTargets.where((w) => w.id != id).toList(),
    ),
  );

  Future<void> setNotify(NotifyPrefs n) => _set(state.copyWith(notify: n));
  Future<void> setSync(SyncPrefs s) => _set(state.copyWith(sync: s));
  Future<void> setAppLock(bool on) => _set(state.copyWith(appLock: on));

  /// Takes the services and Wake-on-LAN devices of [merged] (a synced
  /// setup merged into this one).
  Future<void> applySynced(AppConfig merged) => _set(
    state.copyWith(services: merged.services, wakeTargets: merged.wakeTargets),
  );

  /// Points requests to the Labrador server at [base], one of its
  /// addresses (home network or tailnet). Keeps everything else.
  Future<void> setServerRoute(String base) async {
    final link = state.server;
    if (link == null || link.base == base || !link.urls.contains(base)) return;
    await _set(state.copyWith(server: () => link.copyWith(active: () => base)));
  }

  /// Joins (or leaves, with null) a Labrador server, and replaces the
  /// services it shares. A shared service with the id of one of this
  /// device's own (the admin's originals) is skipped.
  Future<void> setServer(
    LabServerLink? server, {
    List<ServiceInstance> shared = const [],
  }) {
    final own = [
      for (final s in state.services)
        if (!s.shared) s,
    ];
    final ownIds = {for (final s in own) s.id};
    final old = {
      for (final s in state.services)
        if (s.shared) s.id: s,
    };
    return _set(
      state.copyWith(
        server: () => server,
        services: [
          ...own,
          if (server != null)
            for (final s in shared)
              if (!ownIds.contains(s.id))
                // Keep this device's own choices (Home pins, pinned
                // entities) for a service it already had.
                s.copyWith(
                  pinned: old[s.id]?.pinned,
                  options: {...s.options, ...?old[s.id]?.localOptions},
                ),
        ],
      ),
    );
  }

  /// Forgets everything: services, connection, secrets.
  Future<void> reset() async {
    await ref.read(secretsProvider).deleteAll();
    await _set(const AppConfig());
  }
}

final configProvider = NotifierProvider<ConfigController, AppConfig>(
  ConfigController.new,
);

/// Live connection state, refreshed every second while the app runs.
class NetState {
  const NetState({
    this.status,
    this.error,
    this.busy = false,
    this.started = false,
  });
  final CoreStatus? status;
  final String? error;
  final bool busy;
  final bool started;

  TailnetStatus? get tailnet => status?.tailnet;
  WireGuardStatus? get wireGuard => status?.wireGuard;
  bool get tailnetRunning => tailnet?.running ?? false;

  /// One line for the tailnet chip.
  String get summary {
    final t = tailnet;
    if (t != null && t.running && wireGuard != null) {
      return 'Tailnet + WireGuard';
    }
    final parts = <String>[];
    if (t != null) {
      final online = t.peers.where((p) => p.online).length;
      parts.add(switch (t.state) {
        'Running' =>
          online > 0
              ? 'Tailnet · $online online'
              : 'Tailnet · ${t.peers.length} peers',
        'NeedsLogin' => 'Tailnet · sign in',
        'Starting' || 'NoState' => 'Tailnet · connecting',
        _ => 'Tailnet · ${t.state.toLowerCase()}',
      });
    }
    if (wireGuard != null) parts.add('WireGuard');
    return parts.isEmpty ? 'Direct' : parts.join(' + ');
  }

  bool get connected => tailnetRunning || wireGuard != null;

  NetState copyWith({
    CoreStatus? status,
    String? Function()? error,
    bool? busy,
    bool? started,
  }) => NetState(
    status: status ?? this.status,
    error: error != null ? error() : this.error,
    busy: busy ?? this.busy,
    started: started ?? this.started,
  );
}

class NetworkController extends Notifier<NetState> {
  Timer? _poll;
  NetBackend get _b => ref.read(backendProvider);
  SecretStore get _secrets => ref.read(secretsProvider);

  @override
  NetState build() {
    ref.onDispose(() => _poll?.cancel());
    return const NetState();
  }

  /// Opens the proxy and brings back the connections saved in the config.
  Future<void> start() async {
    if (state.started) return;
    state = state.copyWith(started: true);
    try {
      _b.start();
    } catch (e) {
      state = state.copyWith(error: () => 'Network core failed to start: $e');
      return;
    }
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => refresh());
    refresh();
    final c = ref.read(configProvider).connection;
    if (c.tailnetEnabled) {
      await tailnetUp(
        controlUrl: c.controlUrl,
        hostname: c.hostname,
        save: false,
      );
    }
    if (c.wireGuardEnabled) {
      final conf = await _secrets.read(SecretKeys.wireGuardConfig);
      if (conf != null) await wireGuardUp(conf, save: false);
    }
  }

  void refresh() {
    try {
      state = state.copyWith(status: _b.status());
    } catch (e) {
      state = state.copyWith(error: () => '$e');
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    state = state.copyWith(busy: true, error: () => null);
    try {
      await f();
    } on CoreException catch (e) {
      state = state.copyWith(error: () => e.message);
    } catch (e) {
      state = state.copyWith(error: () => '$e');
    } finally {
      state = state.copyWith(busy: false);
      refresh();
    }
  }

  /// The 32-byte key that encrypts the node state, from the keychain.
  /// Without a working keychain there's no key and the state file is
  /// protected only by file permissions (the Phase 0 behaviour).
  Future<List<int>?> _stateKey() async {
    if (!_secrets.persistent) return null;
    final existing = await _secrets.read(SecretKeys.tailnetStateKey);
    if (existing != null) return base64.decode(existing);
    final r = Random.secure();
    final k = List<int>.generate(32, (_) => r.nextInt(256));
    await _secrets.write(SecretKeys.tailnetStateKey, base64.encode(k));
    return k;
  }

  Future<void> tailnetUp({
    String? controlUrl,
    String? authKey,
    required String hostname,
    bool save = true,
  }) => _run(() async {
    final dir = ref.read(stateDirProvider);
    final key = await _stateKey();
    Future<void> up() => _b.tailnetUp(
      controlUrl: (controlUrl ?? '').trim().isEmpty ? null : controlUrl!.trim(),
      authKey: (authKey ?? '').trim().isEmpty ? null : authKey!.trim(),
      hostname: hostname,
      stateDir: dir,
      stateKey: key,
    );
    try {
      await up();
    } on CoreException catch (e) {
      // The keychain lost the key (reinstall, keyring reset): the old node
      // state is unreadable, so start over and sign in again.
      if (!e.message.contains("can't be decrypted")) rethrow;
      final f = File('$dir${Platform.pathSeparator}labrador-node.state');
      if (await f.exists()) await f.delete();
      await up();
    }
    if (save) {
      final cfg = ref.read(configProvider.notifier);
      await cfg.setConnection(
        ref
            .read(configProvider)
            .connection
            .copyWith(
              tailnetEnabled: true,
              controlUrl: () =>
                  (controlUrl ?? '').trim().isEmpty ? null : controlUrl!.trim(),
              hostname: hostname,
            ),
      );
    }
  });

  Future<void> tailnetDown({bool logout = false}) => _run(() async {
    await _b.tailnetDown(logout: logout);
    final cfg = ref.read(configProvider.notifier);
    await cfg.setConnection(
      ref.read(configProvider).connection.copyWith(tailnetEnabled: false),
    );
  });

  Future<void> wireGuardUp(String conf, {bool save = true}) => _run(() async {
    await _b.wireGuardUp(conf);
    if (save) {
      await _secrets.write(SecretKeys.wireGuardConfig, conf);
      final cfg = ref.read(configProvider.notifier);
      await cfg.setConnection(
        ref.read(configProvider).connection.copyWith(wireGuardEnabled: true),
      );
    }
  });

  Future<void> wireGuardDown({bool forget = false}) => _run(() async {
    _b.wireGuardDown();
    if (forget) await _secrets.write(SecretKeys.wireGuardConfig, null);
    final cfg = ref.read(configProvider.notifier);
    await cfg.setConnection(
      ref.read(configProvider).connection.copyWith(wireGuardEnabled: false),
    );
  });
}

final networkProvider = NotifierProvider<NetworkController, NetState>(
  NetworkController.new,
);

/// Health of every service, by service id. Checked on start, every 30
/// seconds while the app is open, and on demand.
class HealthController extends Notifier<Map<String, HealthResult>> {
  Timer? _timer;
  final _inFlight = <String>{};

  @override
  Map<String, HealthResult> build() {
    ref.onDispose(() => _timer?.cancel());
    return const {};
  }

  void startPolling([Duration every = const Duration(seconds: 30)]) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => checkAll());
    checkAll();
  }

  Future<void> checkAll() async {
    final services = ref.read(configProvider).services;
    await Future.wait(services.map(check));
  }

  Future<HealthResult?> check(ServiceInstance s) async {
    if (!_inFlight.add(s.id)) return state[s.id];
    try {
      final secrets = ref.read(secretsProvider);
      final link = ref.read(configProvider).server;
      final HealthResult r;
      if (s.shared) {
        final token = await secrets.read(LabServerLink.tokenKey);
        r = link == null || token == null
            ? HealthResult(
                health: Health.unknown,
                label: 'Left server',
                detail: 'This service came from a Labrador server this device left.',
              )
            : await checkHealth(
                s,
                clients: ref.read(backendProvider).httpClient,
                // Every address of the server, the one in use first.
                via: (
                  urls: [for (final u in link.urls) link.proxyUrl(s.id, u)],
                  token: token,
                ),
              );
        // It answered at another of the server's addresses: move there.
        final at = r.address?.url;
        if (link != null && at != null && !at.startsWith('${link.base}/')) {
          for (final u in link.urls) {
            if (at.startsWith('$u/')) {
              await ref.read(configProvider.notifier).setServerRoute(u);
            }
          }
        }
      } else {
        r = await checkHealth(
          s,
          clients: ref.read(backendProvider).httpClient,
          credential: await secrets.read(s.secretKey),
          gate: await AccessGate.read(secrets, s.id),
        );
      }
      if (!ref.mounted) return r;
      state = {...state, s.id: r};
      return r;
    } finally {
      _inFlight.remove(s.id);
    }
  }

  void forget(String id) => state = {...state}..remove(id);
}

final healthProvider =
    NotifierProvider<HealthController, Map<String, HealthResult>>(
      HealthController.new,
    );
