import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../model/wake.dart';
import '../state/lab_server.dart';

/// Sends a magic packet from this device to [broadcast]:[port].
typedef LocalWake = Future<void> Function(
  String mac,
  String broadcast,
  int port,
);

Future<void> sendLocalWake(String mac, String broadcast, int port) async {
  final packet = magicPacket(mac);
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    socket.broadcastEnabled = true;
    final sent = socket.send(packet, InternetAddress(broadcast), port);
    if (sent != packet.length) {
      throw const SocketException('The wake packet wasn\'t sent.');
    }
  } finally {
    socket.close();
  }
}

final localWakeProvider = Provider<LocalWake>((ref) => sendLocalWake);

/// Where a wake packet went, for the message after sending it.
enum WakeRoute { server, local }

/// Wakes [target]: from the Labrador server when this device is linked
/// to one and the target allows it (works away from home), otherwise
/// straight from this device (home network only).
Future<WakeRoute> wakeDevice(Ref ref, WakeTarget target) async {
  if (target.viaServer) {
    final client = await ref.read(labServerProvider.notifier).client();
    if (client != null) {
      await client.wake(
        target.mac,
        broadcast: target.broadcast,
        port: target.port,
      );
      return WakeRoute.server;
    }
  }
  await ref.read(localWakeProvider)(target.mac, target.broadcast, target.port);
  return WakeRoute.local;
}

/// [wakeDevice] for widgets.
final wakeProvider = Provider<Future<WakeRoute> Function(WakeTarget)>(
  (ref) =>
      (t) => wakeDevice(ref, t),
);
