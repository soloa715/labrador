import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

import '../data/secrets.dart';
import '../model/gate.dart';
import '../model/service.dart';
import '../model/wake.dart';

/// End-to-end encrypted sync of a person's setup between their devices,
/// kept on their Labrador server as an opaque blob.
///
/// A passphrase and the server's salt make (PBKDF2-HMAC-SHA256) a 32-byte
/// key. The blob's id on the server is a hash of that key, so the server
/// learns neither. The setup is sealed with AES-256-GCM.
class SyncKey {
  const SyncKey(this.key, this.id);

  /// From the keychain (base64 of the key).
  factory SyncKey.fromSaved(String saved) {
    final k = base64Decode(saved);
    return SyncKey(k, idFor(k));
  }

  final List<int> key;

  /// 64 hex characters.
  final String id;

  String get saved => base64Encode(key);

  static String idFor(List<int> key) => hash.sha256.convert([
    ...utf8.encode('labrador-sync-id/v1:'),
    ...key,
  ]).toString();

  /// Work factor: a guess at the passphrase costs this many HMACs.
  static const iterations = 300000;
  static const minLength = 10;

  /// Derives the key off the UI thread (it takes a second or two).
  static Future<SyncKey> derive(
    String passphrase,
    String salt, {
    int iterations = iterations,
  }) async {
    final key = await Isolate.run(() async {
      final k = await Pbkdf2.hmacSha256(iterations: iterations, bits: 256)
          .deriveKeyFromPassword(
            password: passphrase,
            nonce: utf8.encode('labrador-sync/v1:$salt'),
          );
      return k.extractBytes();
    });
    return SyncKey(key, idFor(key));
  }
}

/// Raised when a blob doesn't open with this key: another passphrase.
class WrongPassphrase implements Exception {
  const WrongPassphrase();
  @override
  String toString() =>
      'That passphrase doesn\'t open the setup synced on this server.';
}

const _prefix = 'lab1.';
final _aes = AesGcm.with256bits();

/// Seals [setup] for the server.
Future<String> seal(SyncKey k, Map<String, Object?> setup) async {
  final box = await _aes.encrypt(
    utf8.encode(jsonEncode(setup)),
    secretKey: SecretKey(k.key),
    aad: utf8.encode(k.id),
  );
  return _prefix + base64UrlEncode(box.concatenation());
}

/// Opens what [seal] made.
Future<Map<String, Object?>> open(SyncKey k, String data) async {
  if (!data.startsWith(_prefix)) throw const WrongPassphrase();
  try {
    final box = SecretBox.fromConcatenation(
      base64Url.decode(data.substring(_prefix.length)),
      nonceLength: 12,
      macLength: 16,
    );
    final clear = await _aes.decrypt(
      box,
      secretKey: SecretKey(k.key),
      aad: utf8.encode(k.id),
    );
    return (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
  } on SecretBoxAuthenticationError {
    throw const WrongPassphrase();
  } on FormatException {
    throw const WrongPassphrase();
  }
}

/// This device's own services (not ones a Labrador server shares), its
/// Wake-on-LAN devices, and their keys from the keychain.
Future<Map<String, Object?>> exportSetup(
  AppConfig cfg,
  SecretStore secrets, {
  String device = '',
}) async {
  final own = [
    for (final s in cfg.services)
      if (!s.shared) s,
  ];
  final keys = <String, String>{};
  for (final s in own) {
    for (final k in [s.secretKey, AccessGate.keyFor(s.id)]) {
      final v = await secrets.read(k);
      if (v != null && v.isNotEmpty) keys[k] = v;
    }
  }
  return {
    'v': 1,
    'device': device,
    'made': DateTime.now().toUtc().toIso8601String(),
    'services': [for (final s in own) s.toJson()],
    'wake': [for (final w in cfg.wakeTargets) w.toJson()],
    'secrets': keys,
  };
}

/// What [mergeSetup] changed.
class MergeResult {
  const MergeResult(this.config, this.added, this.secrets, this.newIds);
  final AppConfig config;

  /// Services new to this device.
  final int added;

  /// Every key that came with the setup, by keychain name.
  final Map<String, String> secrets;
  final Set<String> newIds;

  /// Whether [key] should be written: always for a new service, and for
  /// one this device has only if it has no key of its own ([current]).
  bool shouldWrite(String key, String? current) =>
      newIds.any((id) => key.startsWith('service/$id/')) ||
      (current ?? '').isEmpty;
}

/// Adds what another device synced. A service or Wake-on-LAN device this
/// device already has (same id) stays as it is here, so syncing never
/// undoes an edit made on this device; removals don't travel.
MergeResult mergeSetup(AppConfig cfg, Map<String, Object?> setup) {
  final have = {for (final s in cfg.services) s.id};
  final all = [
    for (final s in setup['services'] as List? ?? const [])
      if (s is Map) ServiceInstance.fromJson(s.cast<String, Object?>()),
  ];
  final incoming = all.where((s) => !have.contains(s.id)).toList();
  final haveWake = {for (final w in cfg.wakeTargets) w.id};
  final wake = [
    for (final w in setup['wake'] as List? ?? const [])
      if (w is Map) WakeTarget.fromJson(w.cast<String, Object?>()),
  ].where((w) => !haveWake.contains(w.id));
  final ids = {for (final s in all) s.id};
  // Never a shared service's: those keys stay on the Labrador server.
  final ownHere = {
    for (final s in cfg.services)
      if (!s.shared) s.id,
  };
  final keys = <String, String>{
    for (final e in (setup['secrets'] as Map? ?? const {}).entries)
      if (e.value is String &&
          ids.any(
            (id) =>
                '${e.key}'.startsWith('service/$id/') &&
                (ownHere.contains(id) || !have.contains(id)),
          ))
        '${e.key}': e.value as String,
  };
  return MergeResult(
    cfg.copyWith(
      services: [...cfg.services, ...incoming],
      wakeTargets: [...cfg.wakeTargets, ...wake],
    ),
    incoming.length,
    keys,
    {for (final s in incoming) s.id},
  );
}
