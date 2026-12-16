import 'package:nativeapi/nativeapi.dart' show Application, WindowManager;
import 'package:tray_manager/tray_manager.dart';

import 'status.dart';

/// Desktop tray (menu bar on macOS) icon: services up and down at a
/// glance, open Labrador, check now, quit.
class DesktopTray implements StatusSurface {
  TrayIcon? _icon;
  MenuItem? _status;
  MenuItem? _down;

  MenuItem _item(String label, [void Function()? onClick]) {
    final m = MenuItem.createWithLabelAndType(label, MenuItemType.normal)!;
    if (onClick != null) {
      m.addListener((e) {
        if (e is MenuItemClickedEvent) onClick();
      });
    }
    return m;
  }

  static void _showWindow() {
    final w =
        WindowManager.instance.getCurrent() ??
        WindowManager.instance.getAll().firstOrNull;
    w?.show();
    w?.focus();
  }

  @override
  Future<void> start({required void Function() checkNow}) async {
    try {
      final icon = TrayIcon.create();
      final menu = Menu.create();
      if (icon == null || menu == null) return;
      icon.icon = ImageAsset.fromAsset('assets/tray/tray.png');
      icon.setTooltip('Labrador');
      _status = _item('Labrador');
      _down = _item('');
      menu.addItem(_status!);
      menu.addItem(_down!);
      menu.addSeparator();
      menu.addItem(_item('Open Labrador', _showWindow));
      menu.addItem(_item('Check services now', checkNow));
      menu.addSeparator();
      menu.addItem(_item('Quit Labrador', () => Application.instance.quit(0)));
      icon.setContextMenu(menu);
      icon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
      icon.addListener((e) {
        if (e is TrayIconClickedEvent) _showWindow();
      });
      icon.setVisible(true);
      _icon = icon;
    } catch (_) {
      // No tray on this desktop (GNOME without AppIndicator): carry on.
    }
  }

  @override
  Future<void> show(LabStatus s) async {
    final icon = _icon;
    if (icon == null) return;
    try {
      icon.setTooltip('Labrador: ${s.summary}');
      _status?.label = s.summary;
      _down?.label = s.down.isEmpty ? 'Nothing down' : s.downLine;
    } catch (_) {}
  }
}
