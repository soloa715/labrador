import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../downloads_ui.dart';
import '../integration.dart';
import '../ui.dart';

/// Transmission's RPC (`/transmission/rpc`). Every session starts with a
/// 409 that carries `X-Transmission-Session-Id`, which later calls repeat.
/// Sign-in, when turned on, is HTTP basic.
class TransmissionClient {
  TransmissionClient(this.api);
  final ServiceApi api;

  static const path = '/transmission/rpc';

  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> args = const {},
  ]) async {
    final body = jsonEncode({'method': method, 'arguments': args});
    Future<ApiResponse> go() => api.send(
      'POST',
      path,
      text: body,
      contentType: 'application/json',
      extraHeaders: {
        'X-Transmission-Session-Id':
            ?api.session['header:X-Transmission-Session-Id'],
      },
    );
    var r = await go();
    if (r.status == 409) {
      final id = r.headers['x-transmission-session-id'];
      if (id == null) {
        throw const ApiException(409, 'Transmission gave no session id');
      }
      api.session['header:X-Transmission-Session-Id'] = id;
      r = await go();
    }
    final j = ServiceApi.decode(ServiceApi.check(r)).asMap;
    if (j.str('result') != 'success') {
      throw ApiException(500, 'Transmission: ${j.str('result')}');
    }
    return j.obj('arguments');
  }

  static const _fields = [
    'id',
    'hashString',
    'name',
    'percentDone',
    'status',
    'rateDownload',
    'eta',
    'totalSize',
    'error',
    'errorString',
    'peersConnected',
    'labels',
  ];

  Future<DownloadState> state() async {
    // One call first, so a fresh session does the 409 handshake once.
    final stats = await call('session-stats');
    final (t, s) = await both(
      call('torrent-get', {'fields': _fields}),
      call('session-get', {
        'fields': ['speed-limit-down', 'speed-limit-down-enabled', 'version'],
      }),
    );
    final items = [for (final x in t.list('torrents')) item(x.asMap)];
    return DownloadState(
      items: items,
      downSpeed: stats.integer('downloadSpeed'),
      upSpeed: stats.integer('uploadSpeed'),
      paused: items.isNotEmpty && items.every((i) => i.paused),
      limit: s.boolean('speed-limit-down-enabled')
          ? s.integer('speed-limit-down') * 1000
          : null,
    );
  }

  static DownloadItem item(Map<String, Object?> t) {
    final status = t.integer('status');
    final eta = t.integer('eta');
    final err = t.integer('error') != 0;
    final labels = t.list('labels');
    return DownloadItem(
      id: '${t['id']}',
      name: t.str('name'),
      progress: t.number('percentDone'),
      state: err
          ? 'Error'
          : switch (status) {
              0 => t.number('percentDone') >= 1 ? 'Done' : 'Paused',
              1 || 2 => 'Checking',
              3 || 5 => 'Queued',
              4 => 'Downloading',
              6 => 'Seeding',
              _ => '$status',
            },
      paused: status == 0,
      failed: err,
      done: t.number('percentDone') >= 1,
      speed: t.integer('rateDownload'),
      eta: eta < 0 ? null : Duration(seconds: eta),
      size: t.integer('totalSize'),
      category: labels.isEmpty ? null : '${labels.first}',
      detail: err
          ? t.str('errorString')
          : '${t.integer('peersConnected')} peers',
    );
  }

  static List<int>? ids(DownloadItem? i) =>
      i == null ? null : [int.parse(i.id)];
}

class TransmissionIntegration extends Integration implements DownloadClient {
  @override
  String get id => 'transmission';

  late final stateData = serviceData(
    downloads,
    poll: const Duration(seconds: 3),
  );

  @override
  Future<DownloadState> downloads(ServiceApi api) =>
      TransmissionClient(api).state();

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final s = await downloads(api);
    return [
      Metric('${formatBytes(s.downSpeed)}/s', 'Down'),
      Metric('${s.items.where((i) => !i.done && !i.paused).length}', 'Active'),
      Metric('${s.items.length}', 'Torrents'),
    ];
  }

  Future<void> _go(ServiceApi api, String m, DownloadItem? i) =>
      TransmissionClient(api)
          .call(m, {if (i != null) 'ids': TransmissionClient.ids(i)});

  @override
  Future<void> pauseAll(ServiceApi api) => _go(api, 'torrent-stop', null);
  @override
  Future<void> resumeAll(ServiceApi api) => _go(api, 'torrent-start', null);
  @override
  Future<void> pause(ServiceApi api, DownloadItem item) =>
      _go(api, 'torrent-stop', item);
  @override
  Future<void> resume(ServiceApi api, DownloadItem item) =>
      _go(api, 'torrent-start', item);

  @override
  Future<void> remove(
    ServiceApi api,
    DownloadItem item, {
    bool deleteFiles = false,
  }) => TransmissionClient(api).call('torrent-remove', {
    'ids': TransmissionClient.ids(item),
    'delete-local-data': deleteFiles,
  });

  /// Transmission counts in kB/s (1000 bytes).
  @override
  Future<void> setLimit(ServiceApi api, int? bytesPerSecond) =>
      TransmissionClient(api).call('session-set', {
        'speed-limit-down-enabled': bytesPerSecond != null,
        if (bytesPerSecond != null)
          'speed-limit-down': (bytesPerSecond / 1000).round().clamp(1, 1 << 30),
      });

  @override
  List<Widget> sections(ServiceInstance s) => [
    DownloadsCard(client: this, data: stateData, serviceId: s.id),
  ];
}
