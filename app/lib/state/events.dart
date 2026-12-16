import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../model/lab_event.dart';
import '../notify/local.dart';
import '../notify/push.dart';
import 'lab_server.dart';
import 'providers.dart';

final localNotificationsProvider = Provider<LocalNotifications>(
  (ref) => SystemNotifications.instance,
);

final pushChannelProvider = Provider<PushChannel>(
  (ref) => UnifiedPushChannel.instance,
);

/// How long the server may hold a request for new events.
const eventsWait = Duration(seconds: 50);

class EventsState {
  const EventsState({
    this.recent = const [],
    this.error,
    this.following = false,
  });

  /// Newest first.
  final List<LabEvent> recent;
  final String? error;
  final bool following;
}

/// Follows the Labrador server's events while the app runs: keeps the
/// recent ones for Settings and shows notifications for the kinds this
/// device wants. On Android it also hands the server a UnifiedPush
/// endpoint, so notifications arrive while the app is closed.
class EventsController extends Notifier<EventsState> {
  int _gen = 0;
  int? _last;
  StreamSubscription<PushTarget>? _endpoints;

  @override
  EventsState build() {
    ref.onDispose(() {
      _gen++;
      _endpoints?.cancel();
    });
    return const EventsState();
  }

  LocalNotifications get _notify => ref.read(localNotificationsProvider);

  /// Starts following (again, after joining another server).
  void follow() {
    final gen = ++_gen;
    _last = null;
    unawaited(_loop(gen));
  }

  void stop() {
    _gen++;
    state = const EventsState();
  }

  Future<void> _loop(int gen) async {
    var backoff = const Duration(seconds: 5);
    var asked = false;
    while (gen == _gen) {
      final c = await ref.read(labServerProvider.notifier).client();
      if (c == null) {
        state = const EventsState();
        return;
      }
      final prefs = ref.read(configProvider).notify;
      try {
        if (_last == null) {
          final (list, last) = await c.events();
          if (gen != _gen) return;
          _last = last;
          state = EventsState(recent: list.reversed.toList(), following: true);
          if (prefs.enabled && !asked) {
            asked = true;
            await _notify.requestPermission();
          }
        } else {
          final (list, last) = await c.events(after: _last, wait: eventsWait);
          if (gen != _gen) return;
          _last = last;
          if (list.isNotEmpty) {
            state = EventsState(
              recent: [...list.reversed, ...state.recent].take(100).toList(),
              following: true,
            );
            final now = ref.read(configProvider).notify;
            for (final e in list) {
              if (now.wants(e.kind)) await _notify.show(e);
            }
          } else if (state.error != null) {
            state = EventsState(recent: state.recent, following: true);
          }
        }
        backoff = const Duration(seconds: 5);
      } catch (e) {
        if (gen != _gen) return;
        state = EventsState(recent: state.recent, error: '$e');
        await Future<void>.delayed(backoff);
        backoff = Duration(seconds: min(backoff.inSeconds * 2, 120));
      }
    }
  }

  /// Wires UnifiedPush (Android) and registers again if this device uses
  /// it, as the distributor expects at every start.
  Future<void> startPush() async {
    final ch = ref.read(pushChannelProvider);
    if (!ch.supported) return;
    if (ch is UnifiedPushChannel) await ch.init(_notify);
    _endpoints ??= ch.endpoints.listen(_sendEndpoint);
    if (ref.read(configProvider).notify.pushUrl != null) {
      try {
        await ch.register();
      } catch (e) {
        debugPrint('Labrador: push register: $e');
      }
    }
  }

  Future<void> _sendEndpoint(PushTarget t) async {
    final c = await ref.read(labServerProvider.notifier).client();
    if (c == null) return;
    final cfg = ref.read(configProvider.notifier);
    final prefs = ref.read(configProvider).notify;
    try {
      final old = prefs.pushUrl;
      if (old != null && old != t.url) await c.removePush(old);
      await c.setPush(
        t.url,
        kinds: prefs.kinds,
        p256dh: t.p256dh,
        auth: t.auth,
      );
      await cfg.setNotify(
        ref.read(configProvider).notify.copyWith(pushUrl: () => t.url),
      );
    } catch (e) {
      state = EventsState(
        recent: state.recent,
        following: state.following,
        error:
            'The Labrador server didn\'t take this phone\'s push address: $e',
      );
    }
  }

  /// Turns notifications while closed on, with [distributor] (one of
  /// [PushChannel.distributors]) or the phone's default. False when the
  /// phone has no distributor app.
  Future<bool> enablePush([String? distributor]) async {
    await startPush();
    await _notify.requestPermission();
    return ref.read(pushChannelProvider).register(distributor);
  }

  Future<void> disablePush() async {
    final url = ref.read(configProvider).notify.pushUrl;
    await ref.read(pushChannelProvider).unregister();
    final c = await ref.read(labServerProvider.notifier).client();
    if (url != null) {
      try {
        await c?.removePush(url);
      } catch (_) {
        // The server forgets endpoints that stop working anyway.
      }
    }
    await ref
        .read(configProvider.notifier)
        .setNotify(
          ref.read(configProvider).notify.copyWith(pushUrl: () => null),
        );
  }

  /// Saves which kinds this device wants, and tells the server for push.
  Future<void> setKinds(Set<EventKind> kinds) async {
    final prefs = ref.read(configProvider).notify.copyWith(kinds: kinds);
    await ref.read(configProvider.notifier).setNotify(prefs);
    final url = prefs.pushUrl;
    final c = await ref.read(labServerProvider.notifier).client();
    if (url != null && c != null) {
      // Same endpoint, new kinds. The keys stay as the server has them
      // only if sent again, so ask the distributor to re-announce.
      await ref.read(pushChannelProvider).register();
    }
  }

  Future<void> setEnabled(bool on) async {
    await ref
        .read(configProvider.notifier)
        .setNotify(ref.read(configProvider).notify.copyWith(enabled: on));
    if (on) await _notify.requestPermission();
  }
}

final eventsProvider = NotifierProvider<EventsController, EventsState>(
  EventsController.new,
);
