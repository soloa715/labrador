import 'lab_event.dart';

/// What this device shows from its Labrador server.
class NotifyPrefs {
  const NotifyPrefs({
    this.enabled = true,
    this.kinds = const {...EventKind.choosable},
    this.pushUrl,
  });

  factory NotifyPrefs.fromJson(Map<String, Object?> j) => NotifyPrefs(
    enabled: j['enabled'] as bool? ?? true,
    kinds: j['kinds'] is List
        ? {for (final k in j['kinds'] as List) ?EventKind.parse('$k')}
        : const {...EventKind.choosable},
    pushUrl: j['pushUrl'] as String?,
  );

  /// Show notifications on this device at all.
  final bool enabled;
  final Set<EventKind> kinds;

  /// The UnifiedPush endpoint this device gave the server (Android),
  /// so notifications arrive while Labrador is closed.
  final String? pushUrl;

  bool wants(EventKind k) =>
      enabled && (k == EventKind.test || kinds.contains(k));

  NotifyPrefs copyWith({
    bool? enabled,
    Set<EventKind>? kinds,
    String? Function()? pushUrl,
  }) => NotifyPrefs(
    enabled: enabled ?? this.enabled,
    kinds: kinds ?? this.kinds,
    pushUrl: pushUrl != null ? pushUrl() : this.pushUrl,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'kinds': [for (final k in kinds) k.name],
    'pushUrl': ?pushUrl,
  };
}

/// End-to-end encrypted sync with the Labrador server. The key itself
/// stays in the keychain.
class SyncPrefs {
  const SyncPrefs({this.id, this.updated});

  factory SyncPrefs.fromJson(Map<String, Object?> j) => SyncPrefs(
    id: j['id'] as String?,
    updated: DateTime.tryParse(j['updated'] as String? ?? ''),
  );

  static const keyKey = 'sync/key';

  /// Where this passphrase's setup is kept on the server; null: off.
  final String? id;

  /// The server's time for the copy this device last sent or received.
  final DateTime? updated;

  bool get on => id != null;

  Map<String, Object?> toJson() => {
    'id': ?id,
    'updated': ?updated?.toUtc().toIso8601String(),
  };
}
