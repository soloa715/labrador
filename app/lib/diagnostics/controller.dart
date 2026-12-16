import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:labrador_core/labrador_core.dart';
import 'package:path_provider/path_provider.dart';

import '../update/updater.dart' show appVersion;

/// Result of fetching a URL from Dart through the loopback proxy, next to
/// the core's own probe. Both must work for the spike to pass.
class FetchResult {
  FetchResult({
    required this.url,
    this.status,
    this.bytes = 0,
    required this.elapsedMs,
    this.error,
    this.route,
  });
  final String url;
  final int? status;
  final int bytes;
  final int elapsedMs;
  final String? error;
  final String? route;
}

/// Drives labrador-core for the spike screen and polls its status.
class SpikeController extends ChangeNotifier {
  SpikeController({LabradorCore? core}) : core = core ?? LabradorCore.instance;

  final LabradorCore core;
  CoreStatus? status;
  String? error;
  FetchResult? lastFetch;
  ProbeResult? lastProbe;
  bool busy = false;
  Timer? _poll;
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      core.start();
      await _sendInterfaces();
      _poll = Timer.periodic(const Duration(seconds: 1), (_) => refresh());
      refresh();
    } catch (e) {
      error = '$e';
      notifyListeners();
    }
  }

  void refresh() {
    try {
      status = core.status();
    } catch (e) {
      error = '$e';
    }
    notifyListeners();
  }

  /// Android 11+ hides interfaces from Go; give them to the core from Dart.
  Future<void> _sendInterfaces() async {
    if (!Platform.isAndroid) return;
    final list = await NetworkInterface.list(
      includeLoopback: true,
      includeLinkLocal: false,
    );
    await core.setHostInterfaces([
      for (final i in list)
        {
          'name': i.name,
          'index': i.index,
          'addresses': [for (final a in i.addresses) a.address],
        },
    ]);
  }

  Future<String> _stateDir() async {
    final base = await getApplicationSupportDirectory();
    // Its own folder, so a test node here never touches the app's node.
    return '${base.path}${Platform.pathSeparator}tailnet-diagnostics';
  }

  Future<void> _run(Future<void> Function() f) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await f();
    } catch (e) {
      error = '$e';
    } finally {
      busy = false;
      refresh();
    }
  }

  Future<void> tailnetUp({
    String? controlUrl,
    String? authKey,
    required String hostname,
  }) => _run(() async {
    await _sendInterfaces();
    core.tailnetUp(
      controlUrl: (controlUrl ?? '').trim().isEmpty ? null : controlUrl!.trim(),
      authKey: (authKey ?? '').trim().isEmpty ? null : authKey!.trim(),
      hostname: hostname,
      stateDir: await _stateDir(),
    );
  });

  Future<void> tailnetDown({bool logout = false}) =>
      _run(() => core.tailnetDown(logout: logout));

  Future<void> wireGuardUp(String conf) => _run(() => core.wireGuardUp(conf));

  Future<void> wireGuardDown() => _run(() async => core.wireGuardDown());

  /// Fetches [url] twice: from Dart through the proxy (the path every
  /// integration will use) and with the core's own probe.
  Future<void> fetch(String url) => _run(() async {
    final p = status?.proxy ?? core.start();
    final client = proxiedHttpClient(p)
      ..connectionTimeout = const Duration(seconds: 20);
    final sw = Stopwatch()..start();
    final uri = Uri.parse(url.trim());
    String? route;
    try {
      final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      route = core.route(
        '${uri.host.contains(':') ? '[${uri.host}]' : uri.host}:$port',
      );
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      final resp = await req.close().timeout(const Duration(seconds: 30));
      var n = 0;
      await for (final chunk in resp) {
        n += chunk.length;
        if (n > 1 << 20) break;
      }
      lastFetch = FetchResult(
        url: url,
        status: resp.statusCode,
        bytes: n,
        elapsedMs: sw.elapsedMilliseconds,
        route: route,
      );
    } catch (e) {
      lastFetch = FetchResult(
        url: url,
        elapsedMs: sw.elapsedMilliseconds,
        error: '$e',
        route: route,
      );
    } finally {
      client.close(force: true);
    }
    lastProbe = await core.probe(url.trim());
  });

  /// A loopback URL that shows [target] in a web view.
  ForwardInfo forward(String target) => core.forward(target.trim());

  String diagnostics() {
    final s = status;
    return const JsonEncoder.withIndent('  ').convert({
      'app': appVersion,
      'os': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'core': s?.version,
      'runtime': s?.runtime.j,
      'tailnet': s?.tailnet == null
          ? null
          : {'state': s!.tailnet!.state, 'peers': s.tailnet!.peers.length},
      'wireguard': s?.wireGuard == null
          ? null
          : {'peers': s!.wireGuard!.peers.length},
      'telemetryCompiledIn': s?.telemetryCompiledIn,
      'logs': core.logs(),
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}
