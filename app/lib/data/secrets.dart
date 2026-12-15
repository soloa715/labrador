import 'dart:io';

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Credentials: API keys, the WireGuard config, the key that encrypts the
/// tailnet node state. They only ever live here, never in the config file
/// or logs.
abstract class SecretStore {
  /// False when the OS keychain is unavailable and secrets only last until
  /// the app quits (for example Linux without a Secret Service daemon).
  bool get persistent;
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
  Future<void> deleteAll();
}

/// The OS keychain: Keychain on macOS, Keystore-backed storage on Android,
/// Credential Manager on Windows, libsecret on Linux.
class KeychainSecretStore implements SecretStore {
  KeychainSecretStore._(this._s);

  static const _storage = FlutterSecureStorage(
    // The legacy file-based keychain: the data-protection keychain needs a
    // signed app with Keychain Sharing, and macOS builds are ad-hoc signed.
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
    lOptions: LinuxOptions(),
    wOptions: WindowsOptions(),
    aOptions: AndroidOptions(),
  );

  final FlutterSecureStorage _s;

  /// Uses the keychain when it works, otherwise falls back to memory.
  static Future<SecretStore> open() async {
    final k = KeychainSecretStore._(_storage);
    try {
      await k._s.write(key: 'labrador/probe', value: '1');
      await k._s.delete(key: 'labrador/probe');
      return k;
    } on PlatformException catch (e) {
      stderr.writeln(
        'keychain unavailable (${e.code}: ${e.message}); secrets stay in memory',
      );
      return MemorySecretStore(persistent: false);
    } on MissingPluginException {
      return MemorySecretStore(persistent: false);
    }
  }

  @override
  bool get persistent => true;

  @override
  Future<String?> read(String key) => _s.read(key: key);

  @override
  Future<void> write(String key, String? value) =>
      value == null ? _s.delete(key: key) : _s.write(key: key, value: value);

  @override
  Future<void> deleteAll() => _s.deleteAll();
}

class MemorySecretStore implements SecretStore {
  MemorySecretStore({this.persistent = true});
  final _m = <String, String>{};
  @override
  final bool persistent;
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String? value) async =>
      value == null ? _m.remove(key) : _m[key] = value;
  @override
  Future<void> deleteAll() async => _m.clear();
}

/// Keys used outside service credentials.
abstract final class SecretKeys {
  static const tailnetStateKey = 'tailnet/state-key';
  static const tailnetAuthKey = 'tailnet/auth-key';
  static const wireGuardConfig = 'wireguard/config';
}
