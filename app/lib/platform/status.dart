import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/widgets.dart' show Health;
import '../state/providers.dart';

/// The lab at a glance, for places outside the app window: the Android
/// home-screen widget and the desktop tray icon.
class LabStatus {
  const LabStatus({
    required this.total,
    required this.up,
    required this.down,
    required this.checked,
  });

  final int total;
  final int up;

  /// Names of services that are down.
  final List<String> down;
  final DateTime? checked;

  String get summary => total == 0
      ? 'No services yet'
      : down.isEmpty
      ? 'All $total up'
      : '$up of $total up';

  String get downLine => down.isEmpty ? '' : 'Down: ${down.join(', ')}';

  @override
  bool operator ==(Object other) =>
      other is LabStatus &&
      other.total == total &&
      other.up == up &&
      other.down.join('\n') == down.join('\n');

  @override
  int get hashCode => Object.hash(total, up, down.join('\n'));
}

final labStatusProvider = Provider<LabStatus>((ref) {
  final services = ref.watch(configProvider.select((c) => c.services));
  final health = ref.watch(healthProvider);
  final down = <String>[];
  var up = 0;
  DateTime? checked;
  for (final s in services) {
    final h = health[s.id];
    if (h == null) continue;
    if (checked == null || h.checkedAt.isAfter(checked)) checked = h.checkedAt;
    if (h.health == Health.down) {
      down.add(s.name);
    } else if (h.health != Health.unknown) {
      up++;
    }
  }
  return LabStatus(
    total: services.length,
    up: up,
    down: down,
    checked: checked,
  );
});

/// Somewhere outside the window that shows [LabStatus].
abstract interface class StatusSurface {
  /// [checkNow] re-checks every service; [quit] closes Labrador.
  Future<void> start({required void Function() checkNow});
  Future<void> show(LabStatus s);
}

/// Set in main() for the platform; none in tests.
final statusSurfacesProvider = Provider<List<StatusSurface>>((_) => const []);
