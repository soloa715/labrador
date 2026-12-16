import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/community/community.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/integrations/declared.dart';

import '../support/fakes.dart';

/// The repository's community folder (tests run in app/).
final root = Directory('../community');

List<File> files() =>
    Directory('${root.path}/integrations')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

void main() {
  test('every community file is valid and new', () {
    final shipped = {
      for (final f in Directory('assets/integrations').listSync())
        f.uri.pathSegments.last.replaceAll('.json', ''),
    };
    for (final f in files()) {
      final j = (jsonDecode(f.readAsStringSync()) as Map)
          .cast<String, Object?>();
      final d = DeclaredIntegration.fromJson(j);
      expect(f.uri.pathSegments.last, '${d.id}.json');
      expect(builtInCatalog.map((m) => m.id), isNot(contains(d.id)));
      expect(shipped, isNot(contains(d.id)), reason: '${d.id} ships already');
      expect(j['description'], isA<String>(), reason: '${d.id}: description');
    }
  });

  test('index.json lists every file (UPDATE_COMMUNITY_INDEX=1 rewrites)', () {
    final want = [
      for (final f in files())
        CommunityEntry.fromJson(
          (jsonDecode(f.readAsStringSync()) as Map).cast(),
        ).toJson(),
    ];
    final text = '${const JsonEncoder.withIndent('  ').convert(want)}\n';
    final index = File('${root.path}/index.json');
    if (Platform.environment['UPDATE_COMMUNITY_INDEX'] == '1') {
      index.writeAsStringSync(text);
    }
    expect(index.readAsStringSync(), text);
  });

  test('install downloads, checks, saves and registers', () async {
    final dir = await Directory.systemTemp.createTemp('lab-community');
    addTearDown(() => dir.delete(recursive: true));
    final file = {
      'id': 'test-community-app',
      'name': 'Test app',
      'description': 'For tests.',
      'fingerprints': [
        {'title': 'Test app'},
      ],
    };
    final tr = FakeTransport({
      'GET /c/index.json': [
        {'id': 'test-community-app', 'name': 'Test app'},
        {'id': 'liar', 'name': 'Liar'},
      ],
      'GET /c/integrations/test-community-app.json': file,
      'GET /c/integrations/liar.json': {...file, 'id': 'someone-else'},
    });
    final cat = CommunityCatalog(
      transport: tr,
      dir: dir.path,
      base: 'https://example.test/c',
    );
    final index = await cat.index();
    expect(index.map((e) => e.name), ['Test app', 'Liar']);
    expect(CommunityCatalog.added(index.first), isFalse);
    await cat.install(index.first);
    expect(CommunityCatalog.added(index.first), isTrue);
    expect(File('${dir.path}/test-community-app.json').existsSync(), isTrue);
    expect(manifestFor('test-community-app').name, 'Test app');
    await expectLater(cat.install(index[1]), throwsA(isA<ApiException>()));
    expect(await cat.uninstall('test-community-app'), isTrue);
  });
}
