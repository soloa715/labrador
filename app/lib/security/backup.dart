import 'dart:convert';
import 'dart:math';

import '../data/secrets.dart';
import '../model/service.dart';
import '../sync/sync.dart' as sync;

/// An exported setup: this device's services, their keys and Wake-on-LAN
/// devices, sealed with a passphrase (PBKDF2 + AES-256-GCM, as sync).
/// Safe to keep in cloud storage or send to yourself; useless without
/// the passphrase.
class SetupFile {
  static const kind = 'labrador-setup';
  static const extension = 'labrador';

  static String _salt() {
    final r = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  static Future<String> export(
    AppConfig cfg,
    SecretStore secrets,
    String passphrase, {
    int iterations = sync.SyncKey.iterations,
  }) async {
    final salt = _salt();
    final key = await sync.SyncKey.derive(
      passphrase,
      salt,
      iterations: iterations,
    );
    final setup = await sync.exportSetup(cfg, secrets, device: 'export');
    return '${const JsonEncoder.withIndent('  ').convert({'kind': kind, 'v': 1, 'salt': salt, 'iterations': iterations, 'services': (setup['services'] as List).length, 'data': await sync.seal(key, setup)})}\n';
  }

  /// Opens a file [export] made. Throws [sync.WrongPassphrase] or
  /// [FormatException].
  static Future<Map<String, Object?>> open(
    String text,
    String passphrase,
  ) async {
    final j = jsonDecode(text);
    if (j is! Map || j['kind'] != kind || j['data'] is! String) {
      throw const FormatException('This isn’t a Labrador setup file.');
    }
    final key = await sync.SyncKey.derive(
      passphrase,
      j['salt'] as String,
      iterations: j['iterations'] as int? ?? sync.SyncKey.iterations,
    );
    return sync.open(key, j['data'] as String);
  }
}
