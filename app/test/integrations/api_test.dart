import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/arr/arr_client.dart';
import 'package:labrador/integrations/catalog.dart';
import 'package:labrador/integrations/jellyfin/jellyfin.dart';
import 'package:labrador/integrations/ui.dart';
import 'package:labrador/net/health.dart' show authHeaders;

import '../support/fakes.dart';

void main() {
  test('builds URLs with query parameters and skips nulls', () {
    final api = ServiceApi(
      base: 'http://nas:8989/',
      transport: FakeTransport(),
    );
    final u = api.uri('/api/v3/queue', {'page': 1, 'x': null, 'b': true});
    expect(u.toString(), 'http://nas:8989/api/v3/queue?page=1&b=true');
  });

  test('sends JSON with the credential headers', () async {
    final t = FakeTransport({
      'POST /api/v3/command': (ApiRequest r) => {'id': 1},
    });
    final api = ServiceApi(
      base: 'http://nas:8989',
      transport: t,
      headers: authHeaders(manifestFor('sonarr'), 'k'),
    );
    await ArrClient(api).command('RssSync');
    final r = t.calls('POST', '/api/v3/command').single;
    expect(r.headers['X-Api-Key'], 'k');
    expect(r.headers['Content-Type'], 'application/json');
    expect(jsonDecode(r.body!), {'name': 'RssSync'});
  });

  test('Jellyfin gets the MediaBrowser authorization header', () {
    final h = authHeaders(manifestFor('jellyfin'), 'abc');
    expect(h.keys, ['Authorization']);
    expect(h['Authorization'], startsWith('MediaBrowser '));
    expect(h['Authorization'], contains('Token="abc"'));
  });

  test('errors carry the service\'s own message', () async {
    final api = ServiceApi(
      base: 'http://nas:8989',
      transport: FakeTransport({
        'GET /a': ApiResponse(
          500,
          jsonEncode({'message': 'Search failed', 'description': 'stack'}),
        ),
        'GET /b': const ApiResponse(401, ''),
        'POST /c': ApiResponse(
          400,
          jsonEncode([
            {'propertyName': 'Path', 'errorMessage': 'Folder is not writable'},
          ]),
        ),
        'GET /d': const ApiResponse(404, '<html>nope</html>'),
      }),
    );
    Future<String> err(Future<Object?> f) async {
      try {
        await f;
      } on ApiException catch (e) {
        return e.message;
      }
      return 'no error';
    }

    expect(await err(api.get('/a')), 'HTTP 500: Search failed');
    expect(await err(api.get('/b')), 'The service rejected the API key');
    expect(
      await err(api.post('/c', body: {})),
      'HTTP 400: Folder is not writable',
    );
    expect(await err(api.get('/d')), startsWith('Not found'));
  });

  test('HttpTransport talks to a real server', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((rq) async {
      final body = await utf8.decoder.bind(rq).join();
      rq.response.headers.contentType = ContentType.json;
      rq.response.write(
        jsonEncode({
          'method': rq.method,
          'key': rq.headers.value('x-api-key'),
          'body': body,
          'q': rq.uri.queryParameters,
        }),
      );
      await rq.response.close();
    });
    final api = ServiceApi(
      base: 'http://127.0.0.1:${server.port}',
      transport: HttpTransport(HttpClient.new),
      headers: const {'X-Api-Key': 'k'},
    );
    final got = (await api.put('/x', body: {'a': 1}, query: {'z': 2})).asMap;
    expect(got['method'], 'PUT');
    expect(got['key'], 'k');
    expect(jsonDecode(got.str('body')), {'a': 1});
    expect(got.obj('q'), {'z': '2'});
  });

  test('HttpTransport explains a refused connection', () async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    final api = ServiceApi(
      base: 'http://127.0.0.1:$port',
      transport: HttpTransport(HttpClient.new),
    );
    await expectLater(
      api.get('/'),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 0)),
    );
  });

  test('queue records become queue entries', () {
    final e = ArrClient.queueEntry({
      'id': 7,
      'title': 'Show.S01E02.1080p',
      'status': 'downloading',
      'trackedDownloadStatus': 'warning',
      'trackedDownloadState': 'downloading',
      'statusMessages': [
        {
          'title': 'x',
          'messages': ['Not enough disk space'],
        },
      ],
      'size': 1000,
      'sizeleft': 250,
      'timeleft': '00:10:00',
      'downloadClient': 'qBittorrent',
    }, (r) => ('Show', 'S01E02'));
    expect(e.id, 7);
    expect(e.status, 'Downloading');
    expect(e.progress, .75);
    expect(e.timeLeft, const Duration(minutes: 10));
    expect(e.problem, 'Not enough disk space');
    expect(e.client, 'qBittorrent');
  });

  test('formatting helpers', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(8000000000), '7.5 GB');
    expect(
      parseTimeSpan('1.02:03:04'),
      const Duration(days: 1, hours: 2, minutes: 3, seconds: 4),
    );
    expect(formatDuration(const Duration(minutes: 75)), '1 h 15 min');
    final now = DateTime(2026, 12, 15, 10);
    expect(formatDay(DateTime(2026, 12, 15, 22), now: now), 'Today');
    expect(formatDay(DateTime(2026, 12, 16, 1), now: now), 'Tomorrow');
    expect(formatDay(DateTime(2026, 12, 18), now: now), 'Fri 18 Dec');
    expect(ticks(600000000), const Duration(minutes: 1));
  });
}
