import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:unifiedpush_platform_interface/data/push_endpoint.dart';
import 'package:unifiedpush_platform_interface/data/push_message.dart';
import 'package:unifiedpush_platform_interface/unifiedpush_platform_interface.dart';

import '../model/lab_event.dart';
import 'local.dart';

/// Where a device asked to be pushed to.
class PushTarget {
  const PushTarget(this.url, {this.p256dh, this.auth});
  final String url;

  /// Web Push keys, so the server encrypts for this device only.
  final String? p256dh, auth;
}

/// UnifiedPush on Android: a distributor app (ntfy, for one) keeps one
/// connection open for every app on the phone and wakes Labrador when the
/// Labrador server has something, even while Labrador is closed.
abstract interface class PushChannel {
  bool get supported;

  /// Distributor apps installed (package names).
  Future<List<String>> distributors();

  /// Registers with [distributor] (or the saved or default one). The
  /// endpoint arrives later on [endpoints].
  Future<bool> register([String? distributor]);
  Future<void> unregister();
  Stream<PushTarget> get endpoints;
}

const _instance = 'labrador';

/// Parses a push message: the server's event as JSON.
LabEvent? eventFromPush(List<int> content) {
  try {
    final j = jsonDecode(utf8.decode(content));
    return j is Map ? LabEvent.fromJson(j.cast<String, Object?>()) : null;
  } catch (_) {
    return null;
  }
}

class UnifiedPushChannel implements PushChannel {
  UnifiedPushChannel._();
  static final instance = UnifiedPushChannel._();

  final _endpoints = StreamController<PushTarget>.broadcast();
  bool _ready = false;

  @override
  bool get supported => Platform.isAndroid;

  @override
  Stream<PushTarget> get endpoints => _endpoints.stream;

  /// Wires the plugin's callbacks. Called once by the app at start, and by
  /// the background entry point (main with --unifiedpush-bg), which only
  /// shows what arrives.
  Future<void> init(LocalNotifications notify) async {
    if (!supported || _ready) return;
    _ready = true;
    try {
      await UnifiedPushPlatform.instance.initializeCallback(
        onNewEndpoint: (PushEndpoint e, String _) => _endpoints.add(
          PushTarget(
            e.url,
            p256dh: e.pubKeySet?.pubKey,
            auth: e.pubKeySet?.auth,
          ),
        ),
        onMessage: (PushMessage m, String _) {
          if (eventFromPush(m.content) case final e?) notify.show(e);
        },
        onRegistrationFailed: (r, _) =>
            debugPrint('Labrador: push registration failed: $r'),
        onUnregistered: (_) {},
      );
      await UnifiedPushPlatform.instance.initializeOnTempUnavailable((_) {});
    } catch (e) {
      debugPrint('Labrador: UnifiedPush unavailable: $e');
    }
  }

  @override
  Future<List<String>> distributors() async {
    if (!supported) return const [];
    try {
      return await UnifiedPushPlatform.instance.getDistributors(const []);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool> register([String? distributor]) async {
    if (!supported) return false;
    final up = UnifiedPushPlatform.instance;
    if (distributor != null) {
      await up.saveDistributor(distributor);
    } else if (!await up.tryUseCurrentOrDefaultDistributor()) {
      return false;
    }
    await up.register(
      _instance,
      const [],
      'Labrador server notifications',
      null,
    );
    return true;
  }

  @override
  Future<void> unregister() async {
    if (!supported) return;
    try {
      await UnifiedPushPlatform.instance.unregister(_instance);
    } catch (_) {}
  }
}

/// A push channel that does nothing (tests, desktops).
class NoPush implements PushChannel {
  const NoPush();
  @override
  bool get supported => false;
  @override
  Future<List<String>> distributors() async => const [];
  @override
  Future<bool> register([String? distributor]) async => false;
  @override
  Future<void> unregister() async {}
  @override
  Stream<PushTarget> get endpoints => const Stream.empty();
}
