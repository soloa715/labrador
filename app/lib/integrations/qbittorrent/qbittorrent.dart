import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../downloads_ui.dart';
import '../integration.dart';
import '../ui.dart';

/// qBittorrent's Web API v2 (4.1 and later). Signs in with the web UI's
/// user name and password and keeps the session cookie.
class QbitClient {
  QbitClient(this.api) {
    api.relogin ??= (api) async {
      await QbitClient(api).login();
      return true;
    };
  }
  final ServiceApi api;

  static String p(String path) => '/api/v2/$path';

  Future<void> login() async {
    api.session.remove('cookie');
    final r = await api.send(
      'POST',
      p('auth/login'),
      text: Uri(
        queryParameters: {
          'username': api.username ?? '',
          'password': api.secret ?? '',
        },
      ).query,
      contentType: 'application/x-www-form-urlencoded',
      // qBittorrent checks these against its own address.
      extraHeaders: {'Referer': api.base, 'Origin': api.base},
    );
    final cookie = _sessionCookie(r.headers['set-cookie'] ?? '');
    if (r.status == 403) {
      throw const ApiException(
        403,
        'qBittorrent has banned this address after too many failed sign-ins. Wait, or restart qBittorrent.',
      );
    }
    if (r.status >= 300 || cookie == null || r.body.contains('Fails')) {
      throw const ApiException(
        401,
        'qBittorrent rejected the user name or password',
      );
    }
    api.session['cookie'] = cookie;
  }

  /// `SID=…` (4.x) or `QBT_SID_<port>=…` (5.x).
  static String? _sessionCookie(String setCookie) {
    for (final line in setCookie.split('\n')) {
      final pair = line.split(';').first.trim();
      if (pair.contains('SID') && pair.contains('=')) return pair;
    }
    return null;
  }

  /// One sign-in at a time per service, however many requests wait on it.
  static final _signingIn = Expando<Future<void>>();

  Future<void> _ensure() async {
    if (api.session.containsKey('cookie')) return;
    await (_signingIn[api] ??= login().whenComplete(
      () => _signingIn[api] = null,
    ));
  }

  Future<Object?> get(String path, [Map<String, Object?>? q]) async {
    await _ensure();
    return api.get(p(path), query: q);
  }

  Future<void> post(String path, [Map<String, String> form = const {}]) async {
    await _ensure();
    await api.postForm(p(path), form);
  }

  Future<String> version() async => '${await get('app/version')}';

  /// Pauses or resumes. qBittorrent 5 renamed pause/resume to stop/start.
  Future<void> _toggle(String hashes, {required bool run}) async {
    try {
      await post(run ? 'torrents/start' : 'torrents/stop', {'hashes': hashes});
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
      await post(run ? 'torrents/resume' : 'torrents/pause', {
        'hashes': hashes,
      });
    }
  }

  Future<DownloadState> state() async {
    final (info, list) = await both(
      get('transfer/info'),
      get('torrents/info', {'sort': 'added_on', 'reverse': true}),
    );
    final i = info.asMap;
    final items = [for (final t in list.asList) _item(t.asMap)];
    final status = i.str('connection_status');
    return DownloadState(
      items: items,
      downSpeed: i.integer('dl_info_speed'),
      upSpeed: i.integer('up_info_speed'),
      limit: i.integer('dl_rate_limit') == 0
          ? null
          : i.integer('dl_rate_limit'),
      paused: items.isNotEmpty && items.every((t) => t.paused),
      note: switch (status) {
        'firewalled' => 'Firewalled: incoming connections are blocked',
        'disconnected' => 'Disconnected from the network',
        _ => null,
      },
    );
  }

  static DownloadItem _item(Map<String, Object?> t) {
    final state = t.str('state');
    final eta = t.integer('eta');
    return DownloadItem(
      id: t.str('hash'),
      name: t.str('name'),
      progress: t.number('progress'),
      state: _stateWord(state),
      paused: state.startsWith('paused') || state.startsWith('stopped'),
      failed: state == 'error' || state == 'missingFiles',
      done: t.number('progress') >= 1,
      speed: t.integer('dlspeed'),
      eta: eta <= 0 || eta >= 8640000 ? null : Duration(seconds: eta),
      size: t.integer('size'),
      category: t.str('category').isEmpty ? null : t.str('category'),
      detail:
          '${t.integer('num_seeds')} seeds · ${t.integer('num_leechs')} peers',
    );
  }

  static String _stateWord(String s) => switch (s) {
    'downloading' || 'forcedDL' => 'Downloading',
    'metaDL' || 'forcedMetaDL' => 'Getting metadata',
    'stalledDL' => 'Stalled',
    'queuedDL' || 'queuedUP' => 'Queued',
    'pausedDL' || 'stoppedDL' => 'Paused',
    'pausedUP' || 'stoppedUP' => 'Done',
    'uploading' || 'forcedUP' || 'stalledUP' => 'Seeding',
    'checkingDL' || 'checkingUP' || 'checkingResumeData' => 'Checking',
    'moving' => 'Moving',
    'error' => 'Error',
    'missingFiles' => 'Files missing',
    _ => s,
  };
}

class QbittorrentIntegration extends Integration implements DownloadClient {
  QbittorrentIntegration();

  @override
  String get id => 'qbittorrent';

  late final stateData = serviceData(
    downloads,
    poll: const Duration(seconds: 3),
  );

  @override
  Future<DownloadState> downloads(ServiceApi api) => QbitClient(api).state();

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final s = await downloads(api);
    return [
      Metric('${formatBytes(s.downSpeed)}/s', 'Down'),
      Metric('${s.items.where((i) => !i.done && !i.paused).length}', 'Active'),
      Metric('${s.items.length}', 'Torrents'),
    ];
  }

  @override
  Future<void> pauseAll(ServiceApi api) =>
      QbitClient(api)._toggle('all', run: false);
  @override
  Future<void> resumeAll(ServiceApi api) =>
      QbitClient(api)._toggle('all', run: true);
  @override
  Future<void> pause(ServiceApi api, DownloadItem item) =>
      QbitClient(api)._toggle(item.id, run: false);
  @override
  Future<void> resume(ServiceApi api, DownloadItem item) =>
      QbitClient(api)._toggle(item.id, run: true);

  @override
  Future<void> remove(
    ServiceApi api,
    DownloadItem item, {
    bool deleteFiles = false,
  }) => QbitClient(
    api,
  ).post('torrents/delete', {'hashes': item.id, 'deleteFiles': '$deleteFiles'});

  @override
  Future<void> setLimit(ServiceApi api, int? bytesPerSecond) => QbitClient(api)
      .post('transfer/setDownloadLimit', {'limit': '${bytesPerSecond ?? 0}'});

  @override
  List<Widget> sections(ServiceInstance s) => [
    DownloadsCard(client: this, data: stateData, serviceId: s.id),
  ];
}
