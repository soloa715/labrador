import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../model/lab_event.dart';

/// Shows notifications on this device.
abstract interface class LocalNotifications {
  /// Asks for permission where the system wants that (Android 13+,
  /// macOS). True when notifications can be shown.
  Future<bool> requestPermission();
  Future<void> show(LabEvent e);
}

/// The system's notifications, through flutter_local_notifications.
class SystemNotifications implements LocalNotifications {
  SystemNotifications._();
  static final instance = SystemNotifications._();

  final _plugin = FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;

  static const _channel = AndroidNotificationDetails(
    'labrador-events',
    'Labrador server',
    channelDescription: 'Services going down and coming back, finished downloads and new episodes and movies.',
    importance: Importance.high,
    priority: Priority.high,
  );

  Future<bool> _init() => _ready ??= () async {
    try {
      return await _plugin.initialize(
            settings: const InitializationSettings(
              android: AndroidInitializationSettings('@mipmap/ic_launcher'),
              macOS: DarwinInitializationSettings(
                requestAlertPermission: false,
                requestBadgePermission: false,
                requestSoundPermission: false,
              ),
              linux: LinuxInitializationSettings(
                defaultActionName: 'Open Labrador',
              ),
              windows: WindowsInitializationSettings(
                appName: 'Labrador',
                appUserModelId: 'io.github.soloa715.labrador',
                guid: '6c1e7b4a-3d2f-4b8e-9a51-0f7c2d9e4b13',
              ),
            ),
          ) ??
          true;
    } catch (e) {
      debugPrint('Labrador: notifications unavailable: $e');
      return false;
    }
  }();

  @override
  Future<bool> requestPermission() async {
    if (!await _init()) return false;
    try {
      if (Platform.isAndroid) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            true;
      }
      if (Platform.isMacOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  MacOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, sound: true) ??
            true;
      }
    } catch (e) {
      debugPrint('Labrador: notification permission: $e');
      return false;
    }
    return true;
  }

  @override
  Future<void> show(LabEvent e) async {
    if (!await _init()) return;
    try {
      await _plugin.show(
        // The same event from the feed and from a push replaces itself.
        id: e.id & 0x7fffffff,
        title: e.title,
        body: e.body.isNotEmpty ? e.body : e.serviceName,
        notificationDetails: const NotificationDetails(
          android: _channel,
          macOS: DarwinNotificationDetails(),
          linux: LinuxNotificationDetails(),
        ),
      );
    } catch (err) {
      debugPrint('Labrador: notification not shown: $err');
    }
  }
}

/// Keeps what would have been shown (tests, platforms without any).
class RecordingNotifications implements LocalNotifications {
  final shown = <LabEvent>[];
  bool allowed = true;

  @override
  Future<bool> requestPermission() async => allowed;

  @override
  Future<void> show(LabEvent e) async => shown.add(e);
}
