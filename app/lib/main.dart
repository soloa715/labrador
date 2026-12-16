import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'community/community.dart';
import 'data/config_store.dart';
import 'data/secrets.dart';
import 'integrations/declared.dart';
import 'model/lab_event.dart';
import 'notify/local.dart';
import 'notify/push.dart';
import 'platform/home_widget.dart';
import 'platform/status.dart';
import 'platform/tray.dart';
import 'state/providers.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.contains('--unifiedpush-bg')) {
    // Android woke Labrador for a push from the Labrador server: show it
    // (if this device still wants that kind) and nothing else.
    final support = await getApplicationSupportDirectory();
    final store = FileConfigStore(
      File('${support.path}${Platform.pathSeparator}labrador.json'),
    );
    await UnifiedPushChannel.instance.init(
      _Filtered(SystemNotifications.instance, store),
    );
    return;
  }
  LicenseRegistry.addLicense(() async* {
    for (final f in ['BricolageGrotesque', 'Inter', 'JetBrainsMono']) {
      yield LicenseEntryWithLineBreaks([
        f,
      ], await rootBundle.loadString('assets/fonts/OFL-$f.txt'));
    }
  });
  final support = await getApplicationSupportDirectory();
  final sep = Platform.pathSeparator;
  // Apps added as data: shipped ones, then the user's own folder.
  final problems = await loadDeclared(
    files: () async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      return [
        for (final a in manifest.listAssets())
          if (a.startsWith('assets/integrations/') && a.endsWith('.json'))
            (a.split('/').last, await rootBundle.loadString(a)),
        ...await filesIn(Directory('${support.path}${sep}integrations')),
      ];
    },
  );
  for (final p in problems) {
    debugPrint('Labrador: skipped integration file $p');
  }
  final store = FileConfigStore(File('${support.path}${sep}labrador.json'));
  final secrets = await KeychainSecretStore.open();
  final config = await store.load();
  runApp(
    ProviderScope(
      overrides: [
        secretsProvider.overrideWithValue(secrets),
        configStoreProvider.overrideWithValue(store),
        initialConfigProvider.overrideWithValue(config),
        stateDirProvider.overrideWithValue('${support.path}${sep}tailnet'),
        statusSurfacesProvider.overrideWithValue([
          if (Platform.isAndroid) AndroidHomeWidget(),
          if (Platform.isLinux || Platform.isMacOS || Platform.isWindows)
            DesktopTray(),
        ]),
        integrationsDirProvider.overrideWithValue(
          '${support.path}${sep}integrations',
        ),
      ],
      child: const LabradorApp(),
    ),
  );
}

/// Shows a pushed event only if this device's settings still want it.
class _Filtered implements LocalNotifications {
  _Filtered(this.inner, this.store);
  final LocalNotifications inner;
  final ConfigStore store;

  @override
  Future<bool> requestPermission() => inner.requestPermission();

  @override
  Future<void> show(LabEvent e) async {
    final cfg = await store.load();
    if (cfg.notify.wants(e.kind)) await inner.show(e);
  }
}
