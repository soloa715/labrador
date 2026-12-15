import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/config_store.dart';
import 'data/secrets.dart';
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
