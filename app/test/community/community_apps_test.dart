// The community files' numbers, read from answers recorded from the real
// apps in throwaway containers (December 2026). Values that identified a
// test install are shortened. Invidious is the exception: its answer
// follows the project's own source, so it's not tested live.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/declared.dart';
import 'package:labrador/net/health.dart' show authHeaders;
import 'package:labrador/state/services.dart' as services;

import '../support/fakes.dart';

DeclaredIntegration app(String id) => DeclaredIntegration.fromJson(
  (jsonDecode(
    File('../community/integrations/$id.json').readAsStringSync(),
  ) as Map).cast(),
);

/// Reads every number of [id] with [routes] as the app's answers.
Future<(List<String>, FakeTransport)> read(
  String id,
  Map<String, Object?> routes, {
  String? key,
}) async {
  final d = app(id);
  final tr = FakeTransport(routes);
  final api = services.apiFor(
    d.manifest,
    base: 'http://nas:1234',
    transport: tr,
    key: key,
  );
  final m = await d.values(api);
  return ([for (final e in m) '${e.label}=${e.value}'], tr);
}

void main() {
  test('Jellystat 1.1.12', () async {
    final (m, tr) = await read('jellystat', {
      'GET /stats/getViewsByLibraryType': {
        'Other': 3,
        'Audio': 0,
        'Movie': 0,
        'Series': 0,
      },
      'GET /stats/getPlaybackActivity': {
        'current_page': 1,
        'pages': 3,
        'size': 1,
        'sort': 'ActivityDateInserted',
        'desc': true,
        'results': [
          {'Id': 'p1', 'UserName': 'test', 'NowPlayingItemName': 'A'},
        ],
      },
      'GET /api/getLibraries': [
        {'Id': 'l1', 'Name': 'Movies', 'CollectionType': 'movies'},
        {'Id': 'l2', 'Name': 'Shows', 'CollectionType': 'tvshows'},
      ],
    }, key: 'k');
    expect(m, ['Plays, 30 days=3', 'Plays, all time=3', 'Libraries=2']);
    // One page per play, so the page count is the number of plays.
    expect(
      tr.calls('GET', '/stats/getPlaybackActivity').single.url.query,
      'size=1',
    );
    expect(authHeaders(app('jellystat').manifest, 'k'), {'x-api-token': 'k'});
  });

  test('Maintainerr 3.36.0, new install', () async {
    final (m, _) = await read('maintainerr', {
      'GET /api/rules/count': 0,
      'GET /api/collections': <Object?>[],
    });
    expect(m, ['Rule groups=0', 'Collections=0']);
  });

  test('Tube Archivist 0.6.1, empty archive', () async {
    final (m, _) = await read('tubearchivist', {
      'GET /api/stats/video/': {
        'doc_count': 0,
        'media_size': 0,
        'duration': 0,
        'duration_str': 'NA',
        'type_videos': null,
      },
      'GET /api/stats/channel/': {'doc_count': 0, 'subscribed_true': null},
      // Null, not 0, when nothing waits.
      'GET /api/stats/download/': {'pending': null, 'ignore': null},
    }, key: 'k');
    expect(m, ['Videos=0', 'Channels=0', 'Waiting to download=–', 'Size=0 B']);
    expect(authHeaders(app('tubearchivist').manifest, 'k'), {
      'Authorization': 'Token k',
    });
  });

  test('MeTube 2026.12.25, one failed download', () async {
    final (m, _) = await read('metube', {
      'GET /history': {
        'done': [
          {
            'id': 'https://example.com/video',
            'title': 'example.com',
            'status': 'error',
          },
        ],
        'queue': <Object?>[],
        'pending': <Object?>[],
      },
    });
    expect(m, ['Downloading=0', 'Waiting to start=0', 'Finished or failed=1']);
  });

  test('Wizarr at 31f83fd (after 2026.12.2)', () async {
    final (m, tr) = await read('wizarr', {
      'GET /api/status': {'users': 0, 'invites': 2, 'pending': 1, 'expired': 1},
    }, key: 'k');
    expect(m, ['Users=0', 'Open invitations=1', 'Expired invitations=1']);
    expect(tr.requests, hasLength(1));
    expect(authHeaders(app('wizarr').manifest, 'k'), {'X-Api-Key': 'k'});
  });

  test('Ombi 4.60.20, no requests yet', () async {
    final (m, _) = await read('ombi', {
      'GET /api/v1/Request/count': {
        'pending': 0,
        'approved': 0,
        'available': 0,
        'denied': 0,
      },
    });
    expect(m, ['Waiting for approval=0', 'Approved=0', 'Available=0']);
  });

  test('Dispatcharr 0.35.1, two channels and a stream', () async {
    final (m, _) = await read('dispatcharr', {
      'GET /proxy/ts/status': {'channels': <Object?>[], 'count': 0},
      'GET /api/channels/channels/': {
        'count': 2,
        'next': 'http://nas/api/channels/channels/?page=2&page_size=1',
        'previous': null,
        'results': [
          {'id': 2, 'channel_number': 2.0, 'name': 'Test Two'},
        ],
      },
      'GET /api/channels/streams/': {
        'count': 1,
        'next': null,
        'previous': null,
        'results': [
          {'id': 1, 'name': 'Test stream', 'current_viewers': 0},
        ],
      },
    }, key: 'k');
    expect(m, ['Streaming now=0', 'Channels=2', 'Streams=1']);
  });

  test('Unmanic 0.4.1, no workers set up', () async {
    final (m, _) = await read('unmanic', {
      'GET /unmanic/api/v2/workers/status': {'workers_status': <Object?>[]},
      'GET /unmanic/api/v2/pending/rescan/status': {
        'state': 'idle',
        'current_library_id': null,
        'can_rescan': true,
      },
    });
    expect(m, ['Workers=0', 'Library scan=idle']);
  });

  test('ErsatzTV 26.17.0, its first channel', () async {
    final (m, _) = await read('ersatztv', {
      'GET /api/sessions': <Object?>[],
      'GET /api/channels': [
        {
          'id': 1,
          'number': '1',
          'name': 'ErsatzTV',
          'ffmpegProfile': '1920x1080 x264 aac',
          'streamingMode': 'MPEG-TS',
        },
      ],
    }, key: 'k');
    expect(m, ['Streaming now=0', 'Channels=1']);
    expect(authHeaders(app('ersatztv').manifest, 'k'), {'X-Etv-Api-Key': 'k'});
  });

  test('Tunarr 2026.12.1, one channel being watched', () async {
    final (m, _) = await read('tunarr', {
      // Keyed by channel, so a channel counts once however many watch it.
      'GET /api/sessions': {
        '3e665efb': [
          {'type': 'hls_concat', 'state': 'started', 'numConnections': 1},
          {'type': 'hls', 'state': 'started', 'numConnections': 0},
        ],
      },
      'GET /api/channels': [
        {'id': '3e665efb', 'name': 'Test', 'number': 1, 'streamMode': 'hls'},
      ],
    });
    expect(m, ['Channels streaming=1', 'Channels=1']);
  });

  // Not tested live. The shape is STATISTICS in
  // src/invidious/jobs/statistics_refresh_job.cr, and the short answer is
  // what src/invidious/routes/api/v1/misc.cr sends with statistics off.
  test('Invidious 2.20261114.0, from its source', () async {
    final software = {
      'name': 'invidious',
      'version': '2.20261114.0',
      'branch': 'master',
    };
    final (on, _) = await read('invidious', {
      'GET /api/v1/stats': {
        'version': '2.0',
        'software': software,
        'openRegistrations': true,
        'usage': {
          'users': {'total': 4, 'activeHalfyear': 3, 'activeMonth': 2},
        },
        'metadata': {'updatedAt': 0, 'lastChannelRefreshedAt': 0},
        'playback': <String, Object?>{},
      },
    });
    expect(on, ['Users=4', 'Active this month=2']);
    final (off, _) = await read('invidious', {
      'GET /api/v1/stats': {'software': software},
    });
    expect(off, ['Users=–', 'Active this month=–']);
  });

  test('files leave deletes out and never change things with GET', () {
    for (final f in Directory(
      '../community/integrations',
    ).listSync().whereType<File>()) {
      final d = DeclaredIntegration.fromJson(
        (jsonDecode(f.readAsStringSync()) as Map).cast(),
      );
      for (final a in d.actions) {
        expect(a.method, isNot(anyOf('GET', 'DELETE')), reason: '${d.id}: $a');
      }
    }
  });
}
