import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../integrations/api.dart';
import '../model/prefs.dart';
import '../sync/sync.dart';
import 'lab_server.dart';
import 'providers.dart';

class SyncStatus {
  const SyncStatus({this.busy = false, this.message, this.error});
  final bool busy;

  /// What the last sync did.
  final String? message;
  final String? error;
}

/// Syncs this device's setup, end-to-end encrypted, through the Labrador
/// server with the person's other devices.
class SyncController extends Notifier<SyncStatus> {
  /// PBKDF2 rounds; tests lower it.
  static int iterations = SyncKey.iterations;

  @override
  SyncStatus build() => const SyncStatus();

  Future<void> _run(Future<String> Function() f) async {
    if (state.busy) return;
    state = const SyncStatus(busy: true);
    try {
      state = SyncStatus(message: await f());
    } catch (e) {
      state = SyncStatus(error: e is ApiException ? e.message : '$e');
    }
  }

  /// Turns sync on with [passphrase] (the same on every device), then
  /// syncs once.
  Future<void> turnOn(String passphrase) => _run(() async {
    if (passphrase.trim().length < SyncKey.minLength) {
      throw 'Use a passphrase of at least ${SyncKey.minLength} characters.';
    }
    final c = await ref.read(labServerProvider.notifier).client();
    if (c == null) throw 'Join a Labrador server first.';
    final key = await SyncKey.derive(
      passphrase.trim(),
      await c.syncSalt(),
      iterations: iterations,
    );
    await ref.read(secretsProvider).write(SyncPrefs.keyKey, key.saved);
    await ref.read(configProvider.notifier).setSync(SyncPrefs(id: key.id));
    return _sync();
  });

  Future<void> syncNow() => _run(_sync);

  Future<String> _sync() async {
    final c = await ref.read(labServerProvider.notifier).client();
    final saved = await ref.read(secretsProvider).read(SyncPrefs.keyKey);
    if (c == null || saved == null) throw 'Sync is off.';
    final key = SyncKey.fromSaved(saved);
    final secrets = ref.read(secretsProvider);
    for (var attempt = 0; ; attempt++) {
      final prefs = ref.read(configProvider).sync;
      final remote = await c.getSync(key.id);
      var added = 0;
      final seen = prefs.updated;
      if (remote != null &&
          (seen == null || !remote.$2.isAtSameMomentAs(seen))) {
        final merged = mergeSetup(
          ref.read(configProvider),
          await open(key, remote.$1),
        );
        for (final e in merged.secrets.entries) {
          if (merged.shouldWrite(e.key, await secrets.read(e.key))) {
            await secrets.write(e.key, e.value);
          }
        }
        await ref.read(configProvider.notifier).applySynced(merged.config);
        added = merged.added;
      }
      final data = await seal(
        key,
        await exportSetup(ref.read(configProvider), secrets),
      );
      try {
        final updated = await c.putSync(key.id, data, base: remote?.$2);
        await ref
            .read(configProvider.notifier)
            .setSync(SyncPrefs(id: key.id, updated: updated));
        ref.read(healthProvider.notifier).checkAll();
        return switch (added) {
          0 => 'Synced. Nothing new from your other devices.',
          1 => 'Synced. 1 service came from your other devices.',
          _ => 'Synced. $added services came from your other devices.',
        };
      } on ApiException catch (e) {
        // Another device synced in between: merge that too, once.
        if (e.status != 409 || attempt > 0) rethrow;
      }
    }
  }

  /// Stops syncing on this device; with [forget] also deletes the synced
  /// copy from the server (for every device using this passphrase).
  Future<void> turnOff({bool forget = false}) async {
    final id = ref.read(configProvider).sync.id;
    if (forget && id != null) {
      final c = await ref.read(labServerProvider.notifier).client();
      try {
        await c?.deleteSync(id);
      } on ApiException catch (e) {
        if (e.status != 404) rethrow;
      }
    }
    await ref.read(secretsProvider).write(SyncPrefs.keyKey, null);
    await ref.read(configProvider.notifier).setSync(const SyncPrefs());
    state = const SyncStatus();
  }
}

final syncProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);
