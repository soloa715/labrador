// Reads each community app's and shipped file's numbers from an answer
// recorded from the real app, one file per app in recorded/. Answers are trimmed to the parts the
// numbers use and their neighbours. A file whose source isn't "container"
// follows the project's docs or code: that app isn't tested live.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/declared.dart';
import 'package:labrador/integrations/manifest.dart';
import 'package:labrador/net/health.dart' show authHeaders;
import 'package:labrador/state/services.dart' as services;

import '../support/fakes.dart';

const _known = {'app', 'source', 'answers', 'values'};

void main() {
  for (final (f, files) in [
    for (final (recorded, files) in [
      ('test/community/recorded', '../community/integrations'),
      ('test/integrations/recorded', 'assets/integrations'),
    ])
      for (final f
          in Directory(recorded).listSync().whereType<File>().toList()
            ..sort((a, b) => a.path.compareTo(b.path)))
        (f, files),
  ]) {
    final id = f.uri.pathSegments.last.replaceAll('.json', '');
    final text = f.readAsStringSync();
    final r = (jsonDecode(text) as Map).cast<String, Object?>();
    final live = r['source'] == 'container';

    test('${r['app']}${live ? '' : ', not tested live'}', () async {
      expect(r.keys.toSet().difference(_known), isEmpty);
      final d = DeclaredIntegration.fromJson(
        (jsonDecode(File('$files/$id.json').readAsStringSync()) as Map).cast(),
      );
      final answers = (r['answers'] as Map).cast<String, Object?>();
      // Answers are kept by path and query, since some apps use one path
      // for everything.
      Object? answer(ApiRequest q) {
        final a = q.url.replace(
          queryParameters: {
            for (final e in q.url.queryParametersAll.entries)
              if (e.value.join() != 'k') e.key: e.value,
          },
        );
        for (final e in answers.entries) {
          final u = Uri.parse('http://nas:1234${e.key}');
          if (u.path == a.path && _query(u) == _query(a)) return e.value;
        }
        return const ApiResponse(404, '');
      }

      final tr = FakeTransport({
        for (final p in answers.keys) 'GET ${Uri.parse(p).path}': answer,
      });
      final key = d.manifest.auth == AuthKind.none ? null : 'k';
      final m = await d.values(
        services.apiFor(
          d.manifest,
          base: 'http://nas:1234',
          transport: tr,
          key: key,
        ),
      );
      expect([for (final e in m) '${e.label}=${e.value}'], r['values']);
      for (final h in authHeaders(d.manifest, 'k').entries) {
        expect(tr.requests.first.headers[h.key], h.value);
      }
    });

    test('$id keeps private addresses out', () {
      expect(
        RegExp(r'\b(10\.\d+|192\.168|172\.(1[6-9]|2\d|3[01]))\.\d+\.\d+\b')
            .allMatches(text)
            .map((m) => m[0]),
        isEmpty,
      );
    });
  }
}

String _query(Uri u) => ([
  for (final e in u.queryParametersAll.entries)
    for (final v in e.value) '${e.key}=$v',
]..sort()).join('&');
