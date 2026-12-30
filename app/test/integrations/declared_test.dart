import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/integrations/declared.dart';
import 'package:labrador/integrations/registry.dart';
import 'package:labrador/net/health.dart' show authHeaders;
import 'package:labrador/state/services.dart' as services;

import '../support/fakes.dart';

List<(String, String)> shipped() => [
  for (final f in Directory('assets/integrations').listSync().whereType<File>())
    if (f.path.endsWith('.json'))
      (f.uri.pathSegments.last, f.readAsStringSync()),
];

void main() {
  test('every shipped file is valid and doesn’t clash with a built-in', () {
    final ids = <String>{};
    for (final (name, text) in shipped()) {
      final d = DeclaredIntegration.fromJson((jsonDecode(text) as Map).cast());
      expect(name, '${d.id}.json', reason: 'file named after its id');
      expect(ids.add(d.id), isTrue, reason: 'duplicate id ${d.id}');
      expect(builtInCatalog.map((m) => m.id), isNot(contains(d.id)));
      // Status-only files are fine (up/down, version, open the web UI),
      // but then discovery must be able to find the app.
      expect(
        d.stats.isNotEmpty || d.manifest.fingerprints.isNotEmpty,
        isTrue,
        reason: '$name shows nothing and can’t be found',
      );
    }
    expect(ids, containsAll(['glances', 'paperless-ngx', 'tautulli']));
  });

  test('bad files say what’s wrong', () {
    Object? err(Map<String, Object?> j) {
      try {
        DeclaredIntegration.fromJson(j);
        return null;
      } on FormatException catch (e) {
        return e.message;
      }
    }

    expect(err({'name': 'X'}), contains('"id"'));
    expect(err({'id': 'Bad Id', 'name': 'X'}), contains('lower-case'));
    expect(
      err({
        'id': 'x',
        'name': 'X',
        'stats': [
          {'label': 'L', 'path': 'https://evil.example/', 'field': 'a'},
        ],
      }),
      contains('stay on the app'),
    );
    expect(
      err({
        'id': 'x',
        'name': 'X',
        'auth': {'type': 'header'},
      }),
      contains('needs "header"'),
    );
  });

  test('fields: dotted keys, indexes, list length, whole body', () {
    final j = {
      'a': {
        'b': [
          {'c': 5},
        ],
      },
      'list': [1, 2, 3],
    };
    expect(readField(j, 'a.b.0.c'), 5);
    expect(readField(j, 'list.length'), 3);
    expect(readField(j, 'list.sum'), 6);
    expect(readField(j, 'a.length'), 1); // an object's keys
    expect(readField({'length': 9}, 'length'), 9); // a real field wins
    expect(readField({'x': 2, 'y': 3, 'z': 'n/a'}, 'sum'), 5);
    expect(readField(j, 'a.missing'), isNull);
    expect(readField(null, 'length'), 0); // Go's empty list
    expect(readField(null, 'a.length'), isNull);
    expect(readField('0:13:37', ''), '0:13:37');
    expect(formatStat(42.4, StatFormat.percent100), '42%');
    expect(formatStat(0.25, StatFormat.percent), '25%');
    expect(formatStat(3, StatFormat.number), '3');
    expect(formatStat('7', StatFormat.number), '7');
    expect(formatStat(2048, StatFormat.bytes), '2.0 KB');
    expect(formatStat(null, StatFormat.number), '–');
  });

  test(
    'loads into the catalogue and registry, skipping broken files',
    () async {
      final problems = await loadDeclared(
        files: () async => [
          ...shipped(),
          ('broken.json', '{"id": "broken"'),
          ('sonarr.json', '{"id": "sonarr", "name": "Fake Sonarr"}'),
        ],
      );
      expect(problems.single, startsWith('broken.json'));
      expect(manifestFor('paperless-ngx').name, 'Paperless-ngx');
      expect(manifestFor('sonarr').name, 'Sonarr'); // built-ins win
      expect(integrationFor('tautulli'), isA<DeclaredIntegration>());
      expect(catalog.last.id, 'web');
    },
  );

  test('Tautulli: key in the query, fixed query kept, numbers read', () async {
    final d = DeclaredIntegration.fromJson(
      (jsonDecode(
        File('assets/integrations/tautulli.json').readAsStringSync(),
      ) as Map).cast(),
    );
    final tr = FakeTransport({
      'GET /api/v2': {
        'response': {
          'result': 'success',
          'data': {
            'stream_count': '2',
            'stream_count_transcode': 1,
            'total_bandwidth': 21000,
          },
        },
      },
    });
    final api = services.apiFor(
      d.manifest,
      base: 'http://nas:8181',
      transport: tr,
      key: 'tk',
    );
    final m = await d.dashboard(api);
    expect(m.map((e) => '${e.label}=${e.value}'), [
      'Streams=2',
      'Transcoding=1',
      'Bandwidth (kbps)=21000',
    ]);
    final q = tr.requests.single.url.queryParameters;
    expect(q, {'cmd': 'get_activity', 'apikey': 'tk'});
  });

  test('Paperless-ngx sends its token with the Token prefix', () {
    final d = DeclaredIntegration.fromJson(
      (jsonDecode(
        File('assets/integrations/paperless-ngx.json').readAsStringSync(),
      ) as Map).cast(),
    );
    expect(authHeaders(d.manifest, 'abc'), {'Authorization': 'Token abc'});
  });

  test('Glances: real Glances 4 responses', () async {
    final d = DeclaredIntegration.fromJson(
      (jsonDecode(
        File('assets/integrations/glances.json').readAsStringSync(),
      ) as Map).cast(),
    );
    final api = ServiceApi(
      base: 'http://nas:61208',
      transport: FakeTransport({
        'GET /api/4/quicklook': {'cpu': 12.5, 'mem': 41.0, 'swap': 0.0},
        'GET /api/4/fs': [
          {'mnt_point': '/', 'percent': 42.4},
        ],
        'GET /api/4/uptime': '3 days, 4:05:06',
      }),
    );
    final m = await d.values(api);
    expect(m.map((e) => e.value), [
      '13%',
      '41%',
      '42%',
      '0.0%',
      '3 days, 4:05:06',
    ]);
  });
}
