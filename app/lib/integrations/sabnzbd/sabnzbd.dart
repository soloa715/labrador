import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../downloads_ui.dart';
import '../integration.dart';
import '../ui.dart';

/// SABnzbd's API: everything is `/api?mode=…`, with `apikey` added to
/// every request by [ServiceApi]. Errors come back as 200 with
/// `{"status": false, "error": …}`.
class SabClient {
  SabClient(this.api);
  final ServiceApi api;

  Future<Map<String, Object?>> call(
    String mode, [
    Map<String, Object?> params = const {},
  ]) async {
    final j = (await api.get(
      '/api',
      query: {'mode': mode, 'output': 'json', ...params},
    )).asMap;
    if (j['status'] == false || j['error'] != null) {
      final e = j.str('error', 'SABnzbd refused the request');
      throw ApiException(
        e.toLowerCase().contains('api key') ? 401 : 400,
        e.toLowerCase().contains('api key')
            ? 'SABnzbd rejected the API key'
            : e,
      );
    }
    return j;
  }

  Future<DownloadState> state() async {
    final (queue, history) = await both(
      call('queue'),
      call('history', {'limit': 10}),
    );
    final q = queue.obj('queue');
    final limitAbs = q.integer('speedlimit_abs');
    final pct = q.integer('speedlimit');
    return DownloadState(
      items: [for (final s in q.list('slots')) _slot(s.asMap)],
      downSpeed: (q.number('kbpersec') * 1024).round(),
      paused: q.boolean('paused'),
      limit: pct > 0 && pct < 100 && limitAbs > 0 ? limitAbs : null,
      history: [
        for (final h in history.obj('history').list('slots')) _history(h.asMap),
      ],
    );
  }

  static DownloadItem _slot(Map<String, Object?> s) {
    final mb = s.number('mb');
    final left = s.number('mbleft');
    final status = s.str('status');
    final eta = parseTimeSpan(s.strOrNull('timeleft'));
    return DownloadItem(
      id: s.str('nzo_id'),
      name: s.str('filename'),
      progress: mb > 0 ? ((mb - left) / mb).clamp(0, 1).toDouble() : 0,
      state: status,
      paused: status == 'Paused',
      speed: 0,
      eta: eta == null || eta == Duration.zero ? null : eta,
      size: (mb * 1024 * 1024).round(),
      category: s.str('cat') == '*' ? null : s.strOrNull('cat'),
    );
  }

  static DownloadItem _history(Map<String, Object?> h) {
    final failed = h.str('status') == 'Failed';
    return DownloadItem(
      id: h.str('nzo_id'),
      name: h.str('name'),
      progress: failed ? 0 : 1,
      state: h.str('status'),
      failed: failed,
      done: !failed,
      size: h.integer('bytes'),
      detail: failed ? h.strOrNull('fail_message') : null,
    );
  }
}

class SabnzbdIntegration extends Integration implements DownloadClient {
  SabnzbdIntegration();

  @override
  String get id => 'sabnzbd';

  late final stateData = serviceData(
    downloads,
    poll: const Duration(seconds: 3),
  );

  @override
  Future<DownloadState> downloads(ServiceApi api) => SabClient(api).state();

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final s = await downloads(api);
    return [
      Metric('${formatBytes(s.downSpeed)}/s', 'Down'),
      Metric('${s.items.length}', 'Queued'),
      Metric('${s.history.where((h) => h.failed).length}', 'Failed'),
    ];
  }

  @override
  Future<void> pauseAll(ServiceApi api) => SabClient(api).call('pause');
  @override
  Future<void> resumeAll(ServiceApi api) => SabClient(api).call('resume');
  @override
  Future<void> pause(ServiceApi api, DownloadItem item) =>
      SabClient(api).call('queue', {'name': 'pause', 'value': item.id});
  @override
  Future<void> resume(ServiceApi api, DownloadItem item) =>
      SabClient(api).call('queue', {'name': 'resume', 'value': item.id});

  @override
  Future<void> remove(
    ServiceApi api,
    DownloadItem item, {
    bool deleteFiles = false,
  }) => SabClient(api).call(item.done || item.failed ? 'history' : 'queue', {
    'name': 'delete',
    'value': item.id,
    'del_files': deleteFiles ? 1 : 0,
  });

  /// SABnzbd takes an absolute limit with a unit; 100 (percent) is none.
  @override
  Future<void> setLimit(ServiceApi api, int? bytesPerSecond) async {
    final sab = SabClient(api);
    if (bytesPerSecond != null) {
      // An absolute limit is stored as a share of the line speed, and is
      // silently ignored when that isn't set.
      final misc = (await sab.call('get_config', {
        'section': 'misc',
      })).obj('config').obj('misc');
      if (misc.str('bandwidth_max').trim().isEmpty) {
        throw const ApiException(
          400,
          'Set "Maximum line speed" in SABnzbd (Config, General) first. SABnzbd needs it to apply a limit.',
        );
      }
    }
    await sab.call('config', {
      'name': 'speedlimit',
      'value': bytesPerSecond == null
          ? '100'
          : '${(bytesPerSecond / 1024).round()}K',
    });
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    DownloadsCard(client: this, data: stateData, serviceId: s.id),
    DownloadHistoryCard(data: stateData, serviceId: s.id, client: this),
  ];
}
