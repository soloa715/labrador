import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../integrations/api.dart';
import '../integrations/catalog.dart';
import '../integrations/declared.dart';
import '../state/services.dart';

/// Where the community catalogue lives: `community/` in the Labrador
/// repository, served as plain files.
const communityBase =
    'https://raw.githubusercontent.com/soloa715/labrador/main/community';

/// One app in the community catalogue's `index.json`.
class CommunityEntry {
  const CommunityEntry({
    required this.id,
    required this.name,
    required this.category,
    this.description = '',
  });

  factory CommunityEntry.fromJson(Map<String, Object?> j) => CommunityEntry(
    id: j['id'] as String,
    name: j['name'] as String,
    category: j['category'] as String? ?? 'other',
    description: j['description'] as String? ?? '',
  );

  final String id;
  final String name;
  final String category;
  final String description;

  String get file => 'integrations/$id.json';

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    if (description.isNotEmpty) 'description': description,
  };
}

/// Fetches the catalogue and installs apps from it into the folder of the
/// user's own integration files, where they load on every start.
class CommunityCatalog {
  CommunityCatalog({
    required Transport transport,
    required this.dir,
    String base = communityBase,
  }) : _api = ServiceApi(base: base, transport: transport);

  final ServiceApi _api;

  /// The user's integrations folder; null where there is none (tests).
  final String? dir;

  Future<List<CommunityEntry>> index() async {
    final j = await _api.get('/index.json');
    return [
      for (final e in j.asList)
        CommunityEntry.fromJson((e as Map).cast<String, Object?>()),
    ];
  }

  /// Whether [e] is already in this device's catalogue.
  static bool added(CommunityEntry e) => catalog.any((m) => m.id == e.id);

  /// Downloads [e], checks it, saves it and adds it to the running app.
  Future<void> install(CommunityEntry e) async {
    final r = ServiceApi.check(await _api.send('GET', '/${e.file}'));
    final text = r.body;
    final d = DeclaredIntegration.fromJson(
      (jsonDecode(text) as Map).cast<String, Object?>(),
    );
    if (d.id != e.id) {
      throw ApiException(500, 'The file for ${e.name} describes ${d.id}');
    }
    if (added(e)) return;
    if (dir case final dir?) {
      final folder = Directory(dir);
      await folder.create(recursive: true);
      await File('${folder.path}${Platform.pathSeparator}${e.id}.json')
          .writeAsString(text);
    }
    final problems = await loadDeclared(files: () async => [(e.file, text)]);
    if (problems.isNotEmpty) throw ApiException(500, problems.first);
  }

  /// Removes an app added from the catalogue. It leaves the catalogue
  /// when Labrador next starts.
  Future<bool> uninstall(String id) async {
    if (dir case final dir?) {
      final f = File('$dir${Platform.pathSeparator}$id.json');
      if (await f.exists()) {
        await f.delete();
        return true;
      }
    }
    return false;
  }
}

/// The user's own integrations folder. Set in main().
final integrationsDirProvider = Provider<String?>((_) => null);

final communityCatalogProvider = Provider<CommunityCatalog>(
  (ref) => CommunityCatalog(
    transport: ref.watch(transportProvider),
    dir: ref.watch(integrationsDirProvider),
  ),
);

final communityIndexProvider = FutureProvider.autoDispose<List<CommunityEntry>>(
  (ref) => ref.watch(communityCatalogProvider).index(),
  retry: noRetry,
);
