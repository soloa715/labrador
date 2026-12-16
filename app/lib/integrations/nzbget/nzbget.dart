import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../downloads_ui.dart';
import '../integration.dart';
import '../ui.dart';

/// NZBGet's JSON-RPC (`/jsonrpc`), signed in with HTTP basic (its
/// ControlUsername and ControlPassword).
class NzbgetClient {
  NzbgetClient(this.api);
  final ServiceApi api;

  Future<Object?> call(String method, [List<Object?> params = const []]) async {
    final r = await api.send(
      'POST',
      '/jsonrpc',
      text: jsonEncode({'method': method, 'params': params, 'id': 1}),
      contentType: 'application/json',
    );
    final j = ServiceApi.decode(ServiceApi.check(r)).asMap;
    if (j['error'] != null) {
      throw ApiException(
        500,
        'NZBGet: ${j.obj('error').str('message', '${j['error']}')}',
      );
    }
    return j['result'];
  }

  /// Sizes come as 32-bit halves (`FileSizeLo`/`Hi`), exact, and in
  /// whole MB (`FileSizeMB`), which rounds small files to 0.
  static int _mb(Map<String, Object?> g, String k) => g.containsKey('${k}Lo')
      ? g.integer('${k}Hi') * 4294967296 + g.integer('${k}Lo')
      : (g.number('${k}MB') * 1024 * 1024).round();

  Future<DownloadState> state() async {
    final (st, groups) = await both(call('status'), call('listgroups', [0]));
    final hist = await call('history', [false]);
    final s = st.asMap;
    final rate = s.integer('DownloadRate');
    final items = [
      for (final g in groups.asList) _item(g.asMap, rate, groups.asList.length),
    ];
    final history = [for (final h in hist.asList.take(20)) _past(h.asMap)];
    final limit = s.integer('DownloadLimit');
    return DownloadState(
      items: items,
      downSpeed: rate,
      paused: s.boolean('DownloadPaused'),
      limit: limit == 0 ? null : limit,
      history: history,
    );
  }

  static DownloadItem _item(Map<String, Object?> g, int rate, int count) {
    final size = _mb(g, 'FileSize');
    final left = _mb(g, 'RemainingSize');
    final status = g.str('Status');
    final downloading = status == 'DOWNLOADING';
    final speed = downloading ? rate : 0;
    return DownloadItem(
      id: '${g['NZBID']}',
      name: g.str('NZBName'),
      progress: size == 0 ? 0 : (1 - left / size).clamp(0, 1).toDouble(),
      state: switch (status) {
        'QUEUED' => 'Queued',
        'PAUSED' => 'Paused',
        'DOWNLOADING' => 'Downloading',
        'FETCHING' => 'Fetching',
        'PP_QUEUED' => 'Waiting to unpack',
        'LOADING_PARS' ||
        'VERIFYING_SOURCES' ||
        'REPAIRING' ||
        'VERIFYING_REPAIRED' => 'Repairing',
        'RENAMING' || 'UNPACKING' || 'MOVING' => 'Unpacking',
        'EXECUTING_SCRIPT' => 'Running scripts',
        _ => status,
      },
      paused: status == 'PAUSED',
      speed: speed,
      eta: speed > 0 ? Duration(seconds: left ~/ speed) : null,
      size: size,
      category: g.str('Category').isEmpty ? null : g.str('Category'),
    );
  }

  static DownloadItem _past(Map<String, Object?> h) {
    final status = h.str('Status');
    final ok = status.startsWith('SUCCESS');
    return DownloadItem(
      id: '${h['NZBID']}',
      name: h.str('Name', h.str('NZBName')),
      progress: 1,
      state: ok ? 'Done' : 'Failed',
      done: ok,
      failed: !ok && !status.startsWith('DELETED'),
      size: _mb(h, 'FileSize'),
      category: h.str('Category').isEmpty ? null : h.str('Category'),
      detail: ok ? null : status,
    );
  }
}

class NzbgetIntegration extends Integration implements DownloadClient {
  @override
  String get id => 'nzbget';

  late final stateData = serviceData(
    downloads,
    poll: const Duration(seconds: 3),
  );

  @override
  Future<DownloadState> downloads(ServiceApi api) => NzbgetClient(api).state();

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final s = await downloads(api);
    return [
      Metric('${formatBytes(s.downSpeed)}/s', 'Down'),
      Metric('${s.items.length}', 'Queued'),
      Metric('${s.history.where((h) => h.failed).length}', 'Failed'),
    ];
  }

  Future<void> _edit(ServiceApi api, String cmd, DownloadItem i) =>
      NzbgetClient(api).call('editqueue', [
        cmd,
        '',
        [int.parse(i.id)],
      ]);

  @override
  Future<void> pauseAll(ServiceApi api) =>
      NzbgetClient(api).call('pausedownload');
  @override
  Future<void> resumeAll(ServiceApi api) =>
      NzbgetClient(api).call('resumedownload');
  @override
  Future<void> pause(ServiceApi api, DownloadItem item) =>
      _edit(api, 'GroupPause', item);
  @override
  Future<void> resume(ServiceApi api, DownloadItem item) =>
      _edit(api, 'GroupResume', item);

  /// GroupFinalDelete removes the files too; GroupDelete keeps them in
  /// history.
  @override
  Future<void> remove(
    ServiceApi api,
    DownloadItem item, {
    bool deleteFiles = false,
  }) => _edit(api, deleteFiles ? 'GroupFinalDelete' : 'GroupDelete', item);

  /// NZBGet counts in KiB/s; 0 is no limit.
  @override
  Future<void> setLimit(ServiceApi api, int? bytesPerSecond) =>
      NzbgetClient(api).call('rate', [
        bytesPerSecond == null
            ? 0
            : (bytesPerSecond / 1024).round().clamp(1, 1 << 30),
      ]);

  @override
  List<Widget> sections(ServiceInstance s) => [
    DownloadsCard(client: this, data: stateData, serviceId: s.id),
  ];
}
