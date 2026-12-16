import 'package:home_widget/home_widget.dart';

import 'status.dart';

/// Android home-screen widget (android/.../LabStatusWidget.kt). Labrador
/// writes the numbers each time its checks change; tapping it opens the app.
class AndroidHomeWidget implements StatusSurface {
  static const provider = 'io.github.soloa715.labrador.LabStatusWidget';

  @override
  Future<void> start({required void Function() checkNow}) async {}

  @override
  Future<void> show(LabStatus s) async {
    try {
      final now = DateTime.now();
      final hh = now.hour.toString().padLeft(2, '0');
      final mm = now.minute.toString().padLeft(2, '0');
      await HomeWidget.saveWidgetData<String>('summary', s.summary);
      await HomeWidget.saveWidgetData<String>('down', s.downLine);
      await HomeWidget.saveWidgetData<String>('updated', 'Checked $hh:$mm');
      await HomeWidget.updateWidget(qualifiedAndroidName: provider);
    } catch (_) {
      // No widget placed, or no plugin: nothing to update.
    }
  }
}
