import 'dart:async';
import 'dart:io';

import 'package:labrador_core/labrador_core.dart' show Peer, WireGuardStatus;

import '../integrations/catalog.dart';
import '../model/service.dart';
import 'http.dart';

/// A service found on the network.
class Discovered {
  Discovered({
    required this.manifest,
    required this.url,
    required this.host,
    required this.port,
    this.title = '',
  });
  final IntegrationManifest manifest;
  final String url;
  final String host;
  final int port;
  final String title;

  String get suggestedName {
    if (manifest.id != webApp.id) return manifest.name;
    if (title.isNotEmpty) return title;
    return '$host:$port';
  }
}

/// Hosts to scan: tailnet peers (by MagicDNS name, which the core
/// routes), WireGuard peers and the first address of each WireGuard
/// subnet (where wg-easy, PiVPN and routers put the server), plus anything
/// the user typed.
List<String> discoveryHosts({
  List<Peer> tailnetPeers = const [],
  WireGuardStatus? wireGuard,
  List<String> extra = const [],
}) {
  final hosts = <String>{};
  // Online peers first. Offline ones are still tried: some control servers
  // (older Headscale) don't report presence, and a dead host only costs
  // one dial timeout per port.
  final peers = [...tailnetPeers]
    ..sort((a, b) => (b.online ? 1 : 0) - (a.online ? 1 : 0));
  for (final p in peers) {
    if (p.os == 'iOS' || p.os == 'android') continue; // phones host nothing
    hosts.add(p.name.isNotEmpty ? p.name : p.ips.first);
  }
  for (final peer in wireGuard?.peers ?? const []) {
    for (final cidr in peer.allowedIps) {
      final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+)/(\d+)$').firstMatch(cidr);
      if (m == null) continue;
      final bits = int.parse(m[5]!);
      if (bits == 32) {
        hosts.add('${m[1]}.${m[2]}.${m[3]}.${m[4]}');
      } else if (bits >= 16) {
        hosts.add('${m[1]}.${m[2]}.${m[3]}.1');
      }
    }
  }
  for (final h in extra) {
    final t = h.trim();
    if (t.isNotEmpty) hosts.add(t);
  }
  return hosts.toList();
}

const _httpsFirst = {443, 8443, 9443, 8006, 8920};

/// Finds services: knocks on the catalogue's ports with [scan] (the core's
/// TCP scan, through the lab connection), then asks each open port what it
/// is over HTTP.
class Discovery {
  Discovery({required this.scan, required this.clients});

  final Future<List<String>> Function(List<String> targets) scan;
  final HttpClient Function() clients;

  Future<List<Discovered>> run(
    List<String> hosts, {
    void Function(String)? onProgress,
    Set<String> skipUrls = const {},
  }) async {
    if (hosts.isEmpty) return [];
    onProgress?.call(
      'Checking ${hosts.length} ${hosts.length == 1 ? 'machine' : 'machines'}…',
    );
    final ports = discoveryPorts.toList()..sort();
    final targets = [
      for (final h in hosts)
        for (final p in ports) '${h.contains(':') ? '[$h]' : h}:$p',
    ];
    final open = await scan(targets);
    onProgress?.call(
      'Found ${open.length} open ${open.length == 1 ? 'port' : 'ports'}, identifying…',
    );
    final found = <Discovered>[];
    final queue = [...open];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final t = queue.removeLast();
        final i = t.lastIndexOf(':');
        final host = t.substring(0, i).replaceAll(RegExp(r'[\[\]]'), '');
        final port = int.parse(t.substring(i + 1));
        final d = await identify(host, port);
        if (d != null && !skipUrls.contains(d.url)) found.add(d);
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) worker()]);
    found.sort((a, b) {
      final known =
          (a.manifest.id == webApp.id ? 1 : 0) -
          (b.manifest.id == webApp.id ? 1 : 0);
      if (known != 0) return known;
      return a.suggestedName.toLowerCase().compareTo(
        b.suggestedName.toLowerCase(),
      );
    });
    return found;
  }

  /// Works out which app (if any) answers HTTP on host:port.
  Future<Discovered?> identify(String host, int port) async {
    final schemes = _httpsFirst.contains(port)
        ? ['https', 'http']
        : ['http', 'https'];
    final h = host.contains(':') ? '[$host]' : host;
    for (final scheme in schemes) {
      final base =
          '$scheme://$h${(scheme == 'http' && port == 80) || (scheme == 'https' && port == 443) ? '' : ':$port'}';
      final client = clients()
        ..badCertificateCallback = ((_, _, _) => true)
        ..connectionTimeout = const Duration(seconds: 4);
      try {
        final root = await labGet(
          client,
          Uri.parse('$base/'),
          timeout: const Duration(seconds: 6),
        );
        if (scheme == 'http' &&
            root.status == 400 &&
            RegExp(
              r'https|plain http',
              caseSensitive: false,
            ).hasMatch(root.body)) {
          continue;
        }
        final m = await _match(client, base, port, root);
        return Discovered(
          manifest: m,
          url: base,
          host: host,
          port: port,
          title: root.title,
        );
      } catch (_) {
        continue;
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  Future<IntegrationManifest> _match(
    HttpClient client,
    String base,
    int port,
    LabResponse root,
  ) async {
    final byPort = [
      for (final m in catalog)
        if (m.ports.contains(port)) m,
    ];
    final others = [
      for (final m in catalog)
        if (!m.ports.contains(port)) m,
    ];
    final cache = <String, LabResponse?>{'/': root};
    Future<LabResponse?> get(String path) async {
      if (cache.containsKey(path)) return cache[path];
      try {
        return cache[path] = await labGet(
          client,
          joinUrl(base, path),
          timeout: const Duration(seconds: 5),
        );
      } catch (_) {
        return cache[path] = null;
      }
    }

    bool hit(Fingerprint f, LabResponse r) {
      if (f.statuses.isNotEmpty && !f.statuses.contains(r.status)) return false;
      final hay = switch (f.field) {
        FpField.headers =>
          r.headers.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
        FpField.title => r.title,
        FpField.body => r.body,
      };
      return hay.toLowerCase().contains(f.contains.toLowerCase());
    }

    // Apps known to use this port: try all their fingerprints.
    for (final m in byPort) {
      for (final f in m.fingerprints) {
        final r = await get(f.path);
        if (r != null && hit(f, r)) return m;
      }
    }
    // Anything else: only fingerprints on the page we already have.
    for (final m in others) {
      for (final f in m.fingerprints.where(
        (f) => f.path == '/' && f.field == FpField.title,
      )) {
        if (hit(f, root)) return m;
      }
    }
    return webApp;
  }
}

/// Turns a discovery result into a service to save.
/// Hosts found through the tailnet or WireGuard are tunnel addresses even
/// when they look private (10.x behind WireGuard): pass them as
/// [tunnelHosts].
ServiceInstance serviceFrom(
  Discovered d, {
  String? name,
  Set<String> tunnelHosts = const {},
}) {
  final kind = tunnelHosts.contains(d.host)
      ? AddressKind.tunnel
      : ServiceAddress.guessKind(d.url);
  return ServiceInstance.create(
    integrationId: d.manifest.id,
    name: name ?? d.suggestedName,
    addresses: [ServiceAddress(d.url, kind: kind)],
    trustSelfSigned: d.url.startsWith('https://') && kind != AddressKind.public,
  );
}
