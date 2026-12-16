import 'dart:typed_data';

import 'service.dart';

/// A PC or server Labrador can wake with Wake-on-LAN.
class WakeTarget {
  const WakeTarget({
    required this.id,
    required this.name,
    required this.mac,
    this.broadcast = defaultBroadcast,
    this.port = 9,
    this.viaServer = true,
  });

  factory WakeTarget.create({
    required String name,
    required String mac,
    String broadcast = defaultBroadcast,
    int port = 9,
    bool viaServer = true,
  }) => WakeTarget(
    id: ServiceInstance.newId(),
    name: name,
    mac: mac,
    broadcast: broadcast,
    port: port,
    viaServer: viaServer,
  );

  factory WakeTarget.fromJson(Map<String, Object?> j) => WakeTarget(
    id: j['id'] as String? ?? ServiceInstance.newId(),
    name: j['name'] as String? ?? 'Device',
    mac: j['mac'] as String? ?? '',
    broadcast: j['broadcast'] as String? ?? defaultBroadcast,
    port: (j['port'] as num?)?.toInt() ?? 9,
    viaServer: j['viaServer'] as bool? ?? true,
  );

  static const defaultBroadcast = '255.255.255.255';

  final String id, name;

  /// aa:bb:cc:dd:ee:ff, as [normalizeMac] writes it.
  final String mac;

  /// Where the packet goes: the whole network, or a subnet's broadcast
  /// address such as 192.168.1.255.
  final String broadcast;
  final int port;

  /// Send it from the Labrador server (on the home network) when this
  /// device is linked to one, so it works away from home.
  final bool viaServer;

  WakeTarget copyWith({
    String? name,
    String? mac,
    String? broadcast,
    int? port,
    bool? viaServer,
  }) => WakeTarget(
    id: id,
    name: name ?? this.name,
    mac: mac ?? this.mac,
    broadcast: broadcast ?? this.broadcast,
    port: port ?? this.port,
    viaServer: viaServer ?? this.viaServer,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'mac': mac,
    if (broadcast != defaultBroadcast) 'broadcast': broadcast,
    if (port != 9) 'port': port,
    if (!viaServer) 'viaServer': false,
  };
}

/// Reads a MAC address written with colons, dashes, dots or nothing
/// between the digits. Returns it as aa:bb:cc:dd:ee:ff, or null.
String? normalizeMac(String input) {
  final hex = input.trim().toLowerCase().replaceAll(RegExp(r'[:\-.\s]'), '');
  if (!RegExp(r'^[0-9a-f]{12}$').hasMatch(hex)) return null;
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}

/// Whether [s] is a dotted IPv4 address.
bool isIpv4(String s) {
  final parts = s.trim().split('.');
  return parts.length == 4 &&
      parts.every((p) {
        final n = int.tryParse(p);
        return n != null && n >= 0 && n <= 255 && p == '$n';
      });
}

/// The Wake-on-LAN packet for [mac]: six 0xFF bytes, then the address
/// sixteen times.
Uint8List magicPacket(String mac) {
  final norm = normalizeMac(mac);
  if (norm == null) throw FormatException('Not a MAC address: $mac');
  final bytes = [for (final h in norm.split(':')) int.parse(h, radix: 16)];
  return Uint8List.fromList([
    for (var i = 0; i < 6; i++) 0xff,
    for (var i = 0; i < 16; i++) ...bytes,
  ]);
}
