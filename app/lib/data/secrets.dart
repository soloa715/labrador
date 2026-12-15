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
    // On Linux the plugin aborts the whole process (an uncaught C++
    // exception) when no Secret Service is running, so check first.
    if (Platform.isLinux && !await linuxSecretServiceAvailable()) {
      stderr.writeln(
        'no Secret Service on the session bus; secrets stay in memory',
      );
      return MemorySecretStore(persistent: false);
    }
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

const _secretsName = 'org.freedesktop.secrets';

/// Whether a Secret Service (GNOME Keyring, KWallet, KeePassXC…) is running
/// or can be started on the D-Bus session bus. Asks `busctl` or `gdbus`,
/// one of which every desktop has; without either, or without a session
/// bus, answers false so the app never touches libsecret blind.
Future<bool> linuxSecretServiceAvailable({
  Map<String, String>? environment,
  Future<ProcessResult> Function(String, List<String>)? run,
}) async {
  final env = environment ?? Platform.environment;
  final runtime = env['XDG_RUNTIME_DIR'];
  final hasBus =
      (env['DBUS_SESSION_BUS_ADDRESS'] ?? '').isNotEmpty ||
      (runtime != null && File('$runtime/bus').existsSync());
  if (!hasBus) return false;
  final exec =
      run ??
      (String cmd, List<String> args) =>
          Process.run(cmd, args).timeout(const Duration(seconds: 3));
  Future<String?> out(String cmd, List<String> args) async {
    try {
      final r = await exec(cmd, args);
      return r.exitCode == 0 ? '${r.stdout}' : null;
    } catch (_) {
      return null; // not installed, or timed out
    }
  }

  final busctl = await out('busctl', ['--user', 'list', '--no-pager']);
  if (busctl != null) return busctl.contains(_secretsName);
  const dbus = [
    'call',
    '--session',
    '--dest',
    'org.freedesktop.DBus',
    '--object-path',
    '/org/freedesktop/DBus',
    '--method',
  ];
  final names = await out('gdbus', [...dbus, 'org.freedesktop.DBus.ListNames']);
  if (names == null) return false;
  if (names.contains(_secretsName)) return true;
  final activatable = await out('gdbus', [
    ...dbus,
    'org.freedesktop.DBus.ListActivatableNames',
  ]);
  return activatable?.contains(_secretsName) ?? false;
}
