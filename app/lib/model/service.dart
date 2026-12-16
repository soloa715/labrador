import 'dart:math';

import 'prefs.dart';
import 'wake.dart';

/// Which path an address takes. Labrador tries a service's addresses in
/// order and uses the first that answers, so one setup works at home and
/// away.
enum AddressKind {
  lan('Home network'),
  tunnel('Tailnet or WireGuard'),
  public('Public URL');

  const AddressKind(this.label);
  final String label;
}

class ServiceAddress {
  const ServiceAddress(this.url, {this.kind = AddressKind.tunnel});
  factory ServiceAddress.fromJson(Map<String, Object?> j) => ServiceAddress(
    j['url'] as String,
    kind: AddressKind.values.asNameMap()[j['kind']] ?? AddressKind.tunnel,
  );

  /// Base URL, e.g. `http://nas:8989` or `https://sonarr.example.com`.
  final String url;
  final AddressKind kind;

  Map<String, Object?> toJson() => {'url': url, 'kind': kind.name};

  Uri get uri => Uri.parse(url);

  /// Guesses the kind from the host: tailnet names and 100.x are tunnel,
  /// private ranges are LAN, everything else is public.
  static AddressKind guessKind(String url) {
    final withScheme = url.contains('://') ? url : 'http://$url';
    final host = Uri.tryParse(withScheme)?.host.toLowerCase() ?? '';
    if (host.endsWith('.ts.net') || !host.contains('.')) {
      return AddressKind.tunnel;
    }
    final ip = RegExp(r'^(\d+)\.(\d+)\.\d+\.\d+$').firstMatch(host);
    if (ip != null) {
      final a = int.parse(ip[1]!), b = int.parse(ip[2]!);
      if (a == 100 && b >= 64 && b < 128) return AddressKind.tunnel;
      if (a == 10 ||
          (a == 192 && b == 168) ||
          (a == 172 && b >= 16 && b < 32)) {
        return AddressKind.lan;
      }
    }
    if (host.endsWith('.local') ||
        host.endsWith('.lan') ||
        host.endsWith('.home.arpa')) {
      return AddressKind.lan;
    }
    return AddressKind.public;
  }

  @override
  bool operator ==(Object other) =>
      other is ServiceAddress && other.url == url && other.kind == kind;
  @override
  int get hashCode => Object.hash(url, kind);
}

/// One self-hosted service the user added. Credentials are not here: they
/// live in the OS keychain under [secretKey].
class ServiceInstance {
  ServiceInstance({
    required this.id,
    required this.integrationId,
    required this.name,
    required this.addresses,
    this.trustSelfSigned = false,
    this.pinned = true,
    this.options = const {},
    this.shared = false,
  });

  factory ServiceInstance.create({
    required String integrationId,
    required String name,
    required List<ServiceAddress> addresses,
    bool trustSelfSigned = false,
  }) => ServiceInstance(
    id: newId(),
    integrationId: integrationId,
    name: name,
    addresses: addresses,
    trustSelfSigned: trustSelfSigned,
  );

  factory ServiceInstance.fromJson(Map<String, Object?> j) => ServiceInstance(
    id: j['id'] as String,
    integrationId: j['integration'] as String? ?? 'web',
    name: j['name'] as String? ?? '',
    addresses: [
      for (final a in j['addresses'] as List? ?? const [])
        ServiceAddress.fromJson((a as Map).cast<String, Object?>()),
    ],
    trustSelfSigned: j['trustSelfSigned'] as bool? ?? false,
    pinned: j['pinned'] as bool? ?? true,
    options: (j['options'] as Map?)?.cast<String, Object?>() ?? const {},
    shared: j['shared'] as bool? ?? false,
  );

  final String id;
  final String integrationId;
  final String name;
  final List<ServiceAddress> addresses;

  /// Accept a self-signed TLS certificate for this service only.
  final bool trustSelfSigned;

  /// Shown on Home.
  final bool pinned;

  /// Integration settings that aren't secret, e.g. the Home Assistant
  /// entities pinned to Home (`pinnedEntities`).
  final Map<String, Object?> options;

  /// Options this device sets for itself, kept when a shared service is
  /// refreshed from the server.
  Map<String, Object?> get localOptions => {
    for (final k in const ['pinnedEntities'])
      if (options.containsKey(k)) k: options[k],
  };

  /// Comes from the Labrador server this device joined: requests go
  /// through the server, which holds the keys.
  final bool shared;

  List<String> stringList(String key) => [
    for (final v in options[key] as List? ?? const []) '$v',
  ];

  String get secretKey => 'service/$id/credential';

  ServiceInstance copyWith({
    String? name,
    String? integrationId,
    List<ServiceAddress>? addresses,
    bool? trustSelfSigned,
    bool? pinned,
    Map<String, Object?>? options,
    bool? shared,
  }) => ServiceInstance(
    id: id,
    integrationId: integrationId ?? this.integrationId,
    name: name ?? this.name,
    addresses: addresses ?? this.addresses,
    trustSelfSigned: trustSelfSigned ?? this.trustSelfSigned,
    pinned: pinned ?? this.pinned,
    options: options ?? this.options,
    shared: shared ?? this.shared,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'integration': integrationId,
    'name': name,
    'addresses': [for (final a in addresses) a.toJson()],
    'trustSelfSigned': trustSelfSigned,
    'pinned': pinned,
    if (options.isNotEmpty) 'options': options,
    if (shared) 'shared': true,
  };

  static final _rand = Random.secure();
  static String newId() =>
      List.generate(12, (_) => _rand.nextInt(36).toRadixString(36)).join();
}

/// How the app reaches the lab. Secrets (WireGuard private key, auth keys)
/// are in the keychain, not here.
class ConnectionSettings {
  const ConnectionSettings({
    this.tailnetEnabled = false,
    this.controlUrl,
    this.hostname = 'labrador',
    this.wireGuardEnabled = false,
  });

  factory ConnectionSettings.fromJson(Map<String, Object?> j) =>
      ConnectionSettings(
        tailnetEnabled: j['tailnetEnabled'] as bool? ?? false,
        controlUrl: j['controlUrl'] as String?,
        hostname: j['hostname'] as String? ?? 'labrador',
        wireGuardEnabled: j['wireGuardEnabled'] as bool? ?? false,
      );

  /// Join a tailnet with the embedded node.
  final bool tailnetEnabled;

  /// Headscale (or other) control server; null means Tailscale.
  final String? controlUrl;
  final String hostname;
  final bool wireGuardEnabled;

  ConnectionSettings copyWith({
    bool? tailnetEnabled,
    String? Function()? controlUrl,
    String? hostname,
    bool? wireGuardEnabled,
  }) => ConnectionSettings(
    tailnetEnabled: tailnetEnabled ?? this.tailnetEnabled,
    controlUrl: controlUrl != null ? controlUrl() : this.controlUrl,
    hostname: hostname ?? this.hostname,
    wireGuardEnabled: wireGuardEnabled ?? this.wireGuardEnabled,
  );

  Map<String, Object?> toJson() => {
    'tailnetEnabled': tailnetEnabled,
    'controlUrl': controlUrl,
    'hostname': hostname,
    'wireGuardEnabled': wireGuardEnabled,
  };
}

/// The Labrador server this device joined. Its device token is in the
/// keychain under [LabServerLink.tokenKey].
class LabServerLink {
  const LabServerLink({
    required this.url,
    required this.name,
    required this.role,
    required this.memberId,
    this.tailnetUrl,
    this.active,
  });

  factory LabServerLink.fromJson(Map<String, Object?> j) => LabServerLink(
    url: j['url'] as String,
    name: j['name'] as String? ?? 'Home',
    role: j['role'] as String? ?? 'member',
    memberId: j['memberId'] as String? ?? '',
    tailnetUrl: j['tailnetUrl'] as String?,
    active: j['active'] as String?,
  );

  static const tokenKey = 'labrador-server/token';

  /// The address the person joined with (usually on the home network).
  final String url;
  final String name;

  /// admin, member or viewer.
  final String role;
  final String memberId;

  /// The server on its tailnet, when the invite carried it: used away
  /// from home.
  final String? tailnetUrl;

  /// Which of [urls] answered last; requests go there first.
  final String? active;

  bool get isAdmin => role == 'admin';

  /// Where requests go now.
  String get base => active != null && urls.contains(active) ? active! : url;

  /// Every address, the one in use first.
  List<String> get urls {
    final all = [url, ?tailnetUrl];
    final a = active;
    if (a == null || !all.contains(a)) return all;
    return [a, ...all.where((u) => u != a)];
  }

  /// Where a shared service's requests go.
  String proxyUrl(String serviceId, [String? via]) =>
      '${(via ?? base).replaceFirst(RegExp(r'/+$'), '')}/proxy/$serviceId';

  LabServerLink copyWith({
    String? name,
    String? role,
    String? Function()? tailnetUrl,
    String? Function()? active,
  }) => LabServerLink(
    url: url,
    name: name ?? this.name,
    role: role ?? this.role,
    memberId: memberId,
    tailnetUrl: tailnetUrl == null ? this.tailnetUrl : tailnetUrl(),
    active: active == null ? this.active : active(),
  );

  Map<String, Object?> toJson() => {
    'url': url,
    'name': name,
    'role': role,
    'memberId': memberId,
    'tailnetUrl': ?tailnetUrl,
    'active': ?active,
  };
}

enum ThemePref { system, dark, light }

/// Everything the app saves on the device (not secrets).
class AppConfig {
  const AppConfig({
    this.onboarded = false,
    this.connection = const ConnectionSettings(),
    this.services = const [],
    this.theme = ThemePref.dark,
    this.server,
    this.wakeTargets = const [],
    this.notify = const NotifyPrefs(),
    this.sync = const SyncPrefs(),
    this.appLock = false,
  });

  factory AppConfig.fromJson(Map<String, Object?> j) => AppConfig(
    onboarded: j['onboarded'] as bool? ?? false,
    connection: ConnectionSettings.fromJson(
      (j['connection'] as Map?)?.cast<String, Object?>() ?? const {},
    ),
    services: [
      for (final s in j['services'] as List? ?? const [])
        ServiceInstance.fromJson((s as Map).cast<String, Object?>()),
    ],
    theme: ThemePref.values.asNameMap()[j['theme']] ?? ThemePref.dark,
    server: j['server'] is Map
        ? LabServerLink.fromJson((j['server'] as Map).cast<String, Object?>())
        : null,
    wakeTargets: [
      for (final w in j['wake'] as List? ?? const [])
        if (w is Map) WakeTarget.fromJson(w.cast<String, Object?>()),
    ],
    notify: j['notify'] is Map
        ? NotifyPrefs.fromJson((j['notify'] as Map).cast<String, Object?>())
        : const NotifyPrefs(),
    sync: j['sync'] is Map
        ? SyncPrefs.fromJson((j['sync'] as Map).cast<String, Object?>())
        : const SyncPrefs(),
    appLock: j['appLock'] as bool? ?? false,
  );

  /// Version of this file's format.
  static const schema = 1;

  final bool onboarded;
  final ConnectionSettings connection;
  final List<ServiceInstance> services;
  final ThemePref theme;
  final LabServerLink? server;

  /// Devices to wake with Wake-on-LAN (Network tab).
  final List<WakeTarget> wakeTargets;

  /// Notifications from the Labrador server, on this device.
  final NotifyPrefs notify;

  /// Encrypted sync of this setup between the person's devices.
  final SyncPrefs sync;

  /// Ask for a fingerprint, face or the device PIN to open Labrador.
  final bool appLock;

  AppConfig copyWith({
    bool? onboarded,
    ConnectionSettings? connection,
    List<ServiceInstance>? services,
    ThemePref? theme,
    LabServerLink? Function()? server,
    List<WakeTarget>? wakeTargets,
    NotifyPrefs? notify,
    SyncPrefs? sync,
    bool? appLock,
  }) => AppConfig(
    onboarded: onboarded ?? this.onboarded,
    connection: connection ?? this.connection,
    services: services ?? this.services,
    theme: theme ?? this.theme,
    server: server != null ? server() : this.server,
    wakeTargets: wakeTargets ?? this.wakeTargets,
    notify: notify ?? this.notify,
    sync: sync ?? this.sync,
    appLock: appLock ?? this.appLock,
  );

  Map<String, Object?> toJson() => {
    'schema': schema,
    'onboarded': onboarded,
    'connection': connection.toJson(),
    'services': [for (final s in services) s.toJson()],
    'theme': theme.name,
    if (server != null) 'server': server!.toJson(),
    if (wakeTargets.isNotEmpty)
      'wake': [for (final w in wakeTargets) w.toJson()],
    'notify': notify.toJson(),
    if (sync.on) 'sync': sync.toJson(),
    if (appLock) 'appLock': true,
  };
}
