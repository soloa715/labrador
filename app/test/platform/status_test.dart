import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/platform/status.dart';
import 'package:material_ui/material_ui.dart';

import '../integrations/screens_test.dart' show done, pump, settle, svc;
import '../support/fakes.dart';

class Recorder implements StatusSurface {
  final shown = <LabStatus>[];
  var started = 0;
  @override
  Future<void> start({required void Function() checkNow}) async => started++;
  @override
  Future<void> show(LabStatus s) async => shown.add(s);
}

void main() {
  test('summary words', () {
    expect(
      const LabStatus(total: 0, up: 0, down: [], checked: null).summary,
      'No services yet',
    );
    expect(
      const LabStatus(total: 3, up: 3, down: [], checked: null).summary,
      'All 3 up',
    );
    const s = LabStatus(total: 3, up: 2, down: ['Plex'], checked: null);
    expect(s.summary, '2 of 3 up');
    expect(s.downLine, 'Down: Plex');
  });

  testWidgets('the widget and tray get the health checks', (t) async {
    final r = Recorder();
    await pump(
      t,
      services: [
        svc('s1', 'sonarr', 'Sonarr', 'http://nas:8989'),
        svc('r1', 'radarr', 'Radarr', 'http://nas:7878'),
      ],
      transport: FakeTransport(),
      extra: [
        statusSurfacesProvider.overrideWithValue([r]),
      ],
    );
    await settle(t);
    expect(r.started, 1);
    expect(r.shown.last.summary, 'All 2 up');
    expect(find.byType(MaterialApp), findsOneWidget);
    await done(t);
  });
}
