// Plain data classes for labrador-core's JSON results.

List<String> _strings(Object? v) => (v as List? ?? const []).cast<String>();

class ProxyInfo {
  ProxyInfo({
    required this.host,
    required this.port,
    required this.user,
    required this.token,
  });
  factory ProxyInfo.fromJson(Map<String, Object?> j) => ProxyInfo(
    host: j['host'] as String,
    port: j['port'] as int,
    user: j['user'] as String,
    token: j['token'] as String,
  );
  final String host;
  final int port;
  final String user;
  final String token;

  /// http://user:token@127.0.0.1:port
  Uri get uri =>
      Uri(scheme: 'http', userInfo: '$user:$token', host: host, port: port);

  /// Value for dart:io HttpClient.findProxy.
  String get findProxy => 'PROXY $host:$port';
}

class Peer {
  Peer({
    required this.name,
    required this.dnsName,
    required this.ips,
    required this.os,
    required this.online,
    this.path,
  });
  factory Peer.fromJson(Map<String, Object?> j) => Peer(
    name: j['name'] as String? ?? '',
    dnsName: j['dnsName'] as String? ?? '',
    ips: _strings(j['ips']),
    os: j['os'] as String? ?? '',
    online: j['online'] as bool? ?? false,
    path: j['path'] as String?,
  );
  final String name;
  final String dnsName;
  final List<String> ips;
  final String os;
  final bool online;

  /// "direct 1.2.3.4:41641", "derp fra", "peer-relay", or null before traffic.
  final String? path;
}

class TailnetStatus {
  TailnetStatus({
    required this.state,
    this.loginUrl,
    this.error,
    this.self,
    this.magicDnsSuffix,
    required this.peers,
  });
  factory TailnetStatus.fromJson(Map<String, Object?> j) => TailnetStatus(
    state: j['state'] as String? ?? 'NoState',
    loginUrl: j['loginURL'] as String?,
    error: j['error'] as String?,
    self: j['self'] == null
        ? null
        : Peer.fromJson(j['self'] as Map<String, Object?>),
    magicDnsSuffix: j['magicDNSSuffix'] as String?,
    peers: [
      for (final p in j['peers'] as List? ?? const [])
        Peer.fromJson(p as Map<String, Object?>),
    ],
  );
  final String state;
  final String? loginUrl;
  final String? error;
  final Peer? self;
  final String? magicDnsSuffix;
  final List<Peer> peers;
  bool get running => state == 'Running';
  bool get needsLogin => state == 'NeedsLogin';
}

class WireGuardPeer {
  WireGuardPeer({
    required this.publicKey,
    this.endpoint,
    required this.allowedIps,
    this.lastHandshake,
    required this.rxBytes,
    required this.txBytes,
  });
  factory WireGuardPeer.fromJson(Map<String, Object?> j) => WireGuardPeer(
    publicKey: j['publicKey'] as String,
    endpoint: j['endpoint'] as String?,
    allowedIps: _strings(j['allowedIPs']),
    lastHandshake: j['lastHandshake'] == null
        ? null
        : DateTime.parse(j['lastHandshake'] as String),
    rxBytes: j['rxBytes'] as int? ?? 0,
    txBytes: j['txBytes'] as int? ?? 0,
  );
  final String publicKey;
  final String? endpoint;
  final List<String> allowedIps;
  final DateTime? lastHandshake;
  final int rxBytes;
  final int txBytes;
}

class WireGuardStatus {
  WireGuardStatus({
    required this.addresses,
    required this.peers,
    this.lastError,
  });
  factory WireGuardStatus.fromJson(Map<String, Object?> j) => WireGuardStatus(
    addresses: _strings(j['addresses']),
    peers: [
      for (final p in j['peers'] as List? ?? const [])
        WireGuardPeer.fromJson(p as Map<String, Object?>),
    ],
    lastError: j['lastError'] as String?,
  );
  final List<String> addresses;
  final List<WireGuardPeer> peers;
  final String? lastError;
}

class RuntimeStats {
  RuntimeStats(this.j);
  final Map<String, Object?> j;
  int get heapBytes => j['heapAllocBytes'] as int? ?? 0;
  int get sysBytes => j['sysBytes'] as int? ?? 0;
  int get goroutines => j['goroutines'] as int? ?? 0;
  int get uptimeSec => j['uptimeSec'] as int? ?? 0;
  String get platform => '${j['goos']}/${j['goarch']}';
}

class ForwardInfo {
  ForwardInfo({required this.target, required this.url});
  factory ForwardInfo.fromJson(Map<String, Object?> j) =>
      ForwardInfo(target: j['target'] as String, url: j['url'] as String);
  final String target;

  /// Loopback URL including a one-time token; open it in a web view.
  final String url;
}

class ProbeResult {
  ProbeResult(this.j);
  factory ProbeResult.fromJson(Map<String, Object?> j) => ProbeResult(j);
  final Map<String, Object?> j;
  String get url => j['url'] as String? ?? '';
  String get route => j['route'] as String? ?? '';
  int? get status => j['status'] as int?;
  int get elapsedMs => j['elapsedMs'] as int? ?? 0;
  String? get error => j['error'] as String?;
  String? get server => j['server'] as String?;
  bool get ok => error == null && status != null;
}

class CoreStatus {
  CoreStatus({
    required this.version,
    this.proxy,
    this.tailnet,
    this.wireGuard,
    required this.forwards,
    required this.runtime,
    required this.telemetryCompiledIn,
  });
  factory CoreStatus.fromJson(Map<String, Object?> j) => CoreStatus(
    version: j['version'] as String,
    proxy: j['proxy'] == null
        ? null
        : ProxyInfo.fromJson(j['proxy'] as Map<String, Object?>),
    tailnet: j['tailnet'] == null
        ? null
        : TailnetStatus.fromJson(j['tailnet'] as Map<String, Object?>),
    wireGuard: j['wireguard'] == null
        ? null
        : WireGuardStatus.fromJson(j['wireguard'] as Map<String, Object?>),
    forwards: [
      for (final f in j['forwards'] as List? ?? const [])
        ForwardInfo.fromJson(f as Map<String, Object?>),
    ],
    runtime: RuntimeStats(j['runtime'] as Map<String, Object?>? ?? const {}),
    telemetryCompiledIn: j['telemetryCompiledIn'] as bool? ?? false,
  );
  final String version;
  final ProxyInfo? proxy;
  final TailnetStatus? tailnet;
  final WireGuardStatus? wireGuard;
  final List<ForwardInfo> forwards;
  final RuntimeStats runtime;
  final bool telemetryCompiledIn;
}
