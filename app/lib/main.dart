import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/config_store.dart';
import 'data/secrets.dart';
import 'integrations/declared.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
      ],
      child: const LabradorApp(),
    ),
  );
}
