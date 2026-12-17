import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'bindings.dart' as b;
import 'models.dart';

/// Thrown when labrador-core reports an error.
class CoreException implements Exception {
  CoreException(this.method, this.message);
  final String method;
  final String message;
  @override
  String toString() => 'labrador-core $method: $message';
}

/// The in-process network core. All calls go through one JSON entry point;
/// [call] runs on the current isolate and [callAsync] on a short-lived
/// background isolate, for calls that wait on the network.
class LabradorCore {
  LabradorCore._();
  static final instance = LabradorCore._();

  /// Synchronous call. Use for quick methods (status, start, route).
  Object? call(String method, [Map<String, Object?>? args]) =>
      _invoke(method, args == null ? '{}' : jsonEncode(args));

  /// Same as [call] but off the UI isolate.
  Future<Object?> callAsync(String method, [Object? args]) {
    final encoded = args == null ? '{}' : jsonEncode(args);
    return Isolate.run(() => _invoke(method, encoded));
  }

  static Object? _invoke(String method, String args) {
    final m = method.toNativeUtf8();
    final a = args.toNativeUtf8();
    Pointer<Utf8> out = nullptr;
    try {
      out = b.labradorCall(m, a);
      final env = jsonDecode(out.toDartString()) as Map<String, Object?>;
      if (env['ok'] != true) {
        throw CoreException(method, '${env['error']}');
      }
      return env['result'];
    } finally {
      malloc.free(m);
      malloc.free(a);
      if (out != nullptr) b.labradorFree(out);
    }
  }

  String version() => (call('version') as Map)['version'] as String;

  /// Opens the loopback proxy (idempotent).
  ProxyInfo start() =>
      ProxyInfo.fromJson(call('start') as Map<String, Object?>);

  void stop() => call('stop');

  CoreStatus status() =>
      CoreStatus.fromJson(call('status') as Map<String, Object?>);

  void tailnetUp({
    String? controlUrl,
    String? authKey,
    String hostname = 'labrador',
    String? stateDir,
    List<int>? stateKey,
    bool ephemeral = false,
  }) => call('tailnet.up', {
    'controlURL': controlUrl ?? '',
    'authKey': authKey ?? '',
    'hostname': hostname,
    'stateDir': stateDir ?? '',
    // 32 bytes from the OS keychain; encrypts the node state on disk.
    if (stateKey != null) 'stateKey': base64.encode(stateKey),
    'ephemeral': ephemeral,
  });

  Future<void> tailnetDown({bool logout = false}) =>
      callAsync('tailnet.down', {'logout': logout});

  /// Starts a WireGuard tunnel from wg-quick config text.
  Future<void> wireGuardUp(String config) =>
      callAsync('wireguard.up', {'config': config});

  void wireGuardDown() => call('wireguard.down');

  /// A loopback URL that serves [target] through the core, for web views.
  /// [target] may carry a path the loopback root maps to, and [headers]
  /// are added to every request.
  ForwardInfo forward(
    String target, {
    Map<String, String> headers = const {},
  }) => ForwardInfo.fromJson(
    call('forward', {
      'target': target,
      if (headers.isNotEmpty) 'headers': headers,
    }) as Map<String, Object?>,
  );

  Future<ProbeResult> probe(String url) async => ProbeResult.fromJson(
    await callAsync('probe', {'url': url}) as Map<String, Object?>,
  );

  /// Dials every `host:port` in [targets] through the core's router and
  /// returns the ones that accept a TCP connection.
  Future<List<String>> scan(
    List<String> targets, {
    Duration perDial = const Duration(milliseconds: 1500),
  }) async {
    final r = await callAsync('scan', {
      'targets': targets,
      'timeoutMs': perDial.inMilliseconds,
    });
    return ((r as Map)['open'] as List).cast<String>();
  }

  String route(String hostPort) =>
      (call('route', {'address': hostPort}) as Map)['route'] as String;

  List<String> logs() =>
      ((call('logs') as Map)['lines'] as List).cast<String>();

  /// Android only: hands the device's interfaces to the tailnet node, which
  /// can't list them itself on Android 11+. Harmless elsewhere.
  Future<void> setHostInterfaces(List<Map<String, Object?>> interfaces) =>
      callAsync('hostnet.set', interfaces);
}
