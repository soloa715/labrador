import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/integrations/api.dart';
import 'package:labrador/integrations/nzbget/nzbget.dart';
import 'package:labrador/integrations/transmission/transmission.dart';

import '../support/fakes.dart';

Map<String, Object?> body(ApiRequest r) => (jsonDecode(r.body!) as Map).cast();

void main() {
  test('Transmission: session id handshake, list, stop, limit', () async {
    var handshakes = 0;
    final tr = FakeTransport({
      'POST /transmission/rpc': (ApiRequest r) {
        if (r.headers['X-Transmission-Session-Id'] != 'sid42') {
          handshakes++;
          return const ApiResponse(
            409,
            '',
            headers: {'x-transmission-session-id': 'sid42'},
          );
        }
        final b = body(r);
        return switch (b['method']) {
          'torrent-get' => {
            'result': 'success',
            'arguments': {
              'torrents': [
                {
                  'id': 1,
                  'name': 'debian.iso',
                  'percentDone': 0.5,
                  'status': 4,
                  'rateDownload': 1000000,
                  'eta': 60,
                  'totalSize': 700000000,
                  'error': 0,
                  'peersConnected': 12,
                  'labels': ['linux'],
                },
                {
                  'id': 2,
                  'name': 'old.mkv',
                  'percentDone': 1,
                  'status': 0,
                  'eta': -1,
                  'error': 0,
                  'labels': <String>[],
                },
              ],
            },
          },
          'session-get' => {
            'result': 'success',
            'arguments': {
              'speed-limit-down': 500,
              'speed-limit-down-enabled': true,
            },
          },
          'session-stats' => {
            'result': 'success',
            'arguments': {'downloadSpeed': 1000000, 'uploadSpeed': 2000},
          },
          _ => {'result': 'success', 'arguments': <String, Object?>{}},
        };
      },
    });
    final api = ServiceApi(base: 'http://nas:9091', transport: tr);
    final t = TransmissionIntegration();
    final s = await t.downloads(api);
    expect(handshakes, 1);
    expect(s.items.map((i) => i.state), ['Downloading', 'Done']);
    expect(s.items.first.category, 'linux');
    expect(s.items.first.detail, '12 peers');
    expect(s.limit, 500000);
    expect(s.downSpeed, 1000000);

    await t.pause(api, s.items.first);
    await t.setLimit(api, null);
    final sent = [
      for (final r in tr.requests)
        if (r.body != null) body(r),
    ];
    expect(sent.firstWhere((b) => b['method'] == 'torrent-stop')['arguments'], {
      'ids': [1],
    });
    expect(sent.firstWhere((b) => b['method'] == 'session-set')['arguments'], {
      'speed-limit-down-enabled': false,
    });
  });

  test('NZBGet: queue, history, pause one, rate in KiB', () async {
    final tr = FakeTransport({
      'POST /jsonrpc': (ApiRequest r) {
        final b = body(r);
        return switch (b['method']) {
          'status' => {
            'result': {
              'DownloadRate': 2048 * 1024,
              'DownloadPaused': false,
              'DownloadLimit': 0,
            },
          },
          'listgroups' => {
            'result': [
              {
                'NZBID': 7,
                'NZBName': 'Show.S01E01',
                'Status': 'DOWNLOADING',
                'FileSizeMB': 1000,
                'RemainingSizeMB': 250,
                'Category': 'tv',
              },
              {
                'NZBID': 8,
                'NZBName': 'Movie.2020',
                'Status': 'PAUSED',
                'FileSizeMB': 4000,
                'RemainingSizeMB': 4000,
                'Category': '',
              },
            ],
          },
          'history' => {
            'result': [
              {
                'NZBID': 3,
                'Name': 'Old.Thing',
                'Status': 'FAILURE/PAR',
                'FileSizeMB': 10,
                'Category': '',
              },
              {
                'NZBID': 4,
                'Name': 'Good.Thing',
                'Status': 'SUCCESS/ALL',
                'FileSizeMB': 10,
                'Category': 'tv',
              },
            ],
          },
          _ => {'result': true},
        };
      },
    });
    final api = ServiceApi(base: 'http://nas:6789', transport: tr);
    final n = NzbgetIntegration();
    final s = await n.downloads(api);
    expect(s.items.map((i) => i.state), ['Downloading', 'Paused']);
    expect(s.items.first.progress, closeTo(0.75, 0.001));
    expect(s.items.first.category, 'tv');
    expect(s.items[1].paused, isTrue);
    expect(s.limit, isNull);
    expect(s.history.where((h) => h.failed).length, 1);

    final m = await n.dashboard(api);
    expect(m.map((e) => e.label), ['Down', 'Queued', 'Failed']);

    await n.pause(api, s.items.first);
    await n.setLimit(api, 1024 * 1024);
    final sent = [for (final r in tr.requests) body(r)];
    expect(sent.firstWhere((b) => b['method'] == 'editqueue')['params'], [
      'GroupPause',
      '',
      [7],
    ]);
    expect(sent.firstWhere((b) => b['method'] == 'rate')['params'], [1024]);
  });
}
