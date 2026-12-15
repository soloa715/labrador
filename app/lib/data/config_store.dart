import 'dart:convert';
import 'dart:io';

import '../model/service.dart';

/// Where [AppConfig] is kept.
abstract class ConfigStore {
  Future<AppConfig> load();
  Future<void> save(AppConfig config);
}

/// One JSON file in the app-support folder, written atomically. The plan
/// names drift (SQLite) for the local database; Phase 1 only stores a
/// handful of settings and service definitions, so a file is enough until
/// Phase 2 brings cached data (queues, libraries) that needs queries.
class FileConfigStore implements ConfigStore {
  FileConfigStore(this.file);
  final File file;

  @override
  Future<AppConfig> load() async {
    try {
      if (!await file.exists()) return const AppConfig();
      final j = jsonDecode(await file.readAsString());
      return AppConfig.fromJson((j as Map).cast<String, Object?>());
    } on FormatException {
      // A corrupt file shouldn't brick the app; keep it for inspection.
      await file.rename('${file.path}.corrupt');
      return const AppConfig();
    }
  }

  @override
  Future<void> save(AppConfig config) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config.toJson()),
      flush: true,
    );
    await tmp.rename(file.path);
  }
}

class MemoryConfigStore implements ConfigStore {
  MemoryConfigStore([this.config = const AppConfig()]);
  AppConfig config;
  @override
  Future<AppConfig> load() async => config;
  @override
  Future<void> save(AppConfig c) async => config = c;
}
