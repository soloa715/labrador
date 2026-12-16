import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../blocker_ui.dart' show compactCount;
import '../ui.dart';

class NavidromeScan {
  const NavidromeScan({
    required this.scanning,
    required this.songs,
    required this.folders,
    this.lastScan,
  });
  final bool scanning;
  final int songs, folders;
  final DateTime? lastScan;
}

class NowListening {
  const NowListening(this.title, this.artist, this.user, this.player);
  final String title, artist, user, player;
}

/// The Subsonic API as Navidrome serves it. Answers come wrapped in
/// `subsonic-response`, with HTTP 200 even for errors.
class NavidromeClient {
  NavidromeClient(this.api);
  final ServiceApi api;

  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?>? q,
  ]) async {
    final r = (await api.get(
      '/rest/$method',
      query: q,
    )).asMap.obj('subsonic-response');
    if (r.str('status') == 'failed') {
      final e = r.obj('error');
      // 40: wrong user name or password; 50: not allowed (startScan needs
      // an admin).
      throw ApiException(switch (e.integer('code')) {
        40 || 41 || 44 => 401,
        50 => 403,
        _ => 500,
      }, e.str('message', 'Navidrome refused the request'));
    }
    return r;
  }

  Future<NavidromeScan> scanStatus() async {
    final s = (await call('getScanStatus')).obj('scanStatus');
    return NavidromeScan(
      scanning: s.boolean('scanning'),
      songs: s.integer('count'),
      folders: s.integer('folderCount'),
      lastScan: s.date('lastScan'),
    );
  }

  Future<List<NowListening>> nowPlaying() async => [
    for (final e in (await call(
      'getNowPlaying',
    )).obj('nowPlaying').list('entry'))
      NowListening(
        e.asMap.str('title'),
        e.asMap.str('artist'),
        e.asMap.str('username'),
        e.asMap.str('playerName'),
      ),
  ];

  Future<List<(String, String)>> newestAlbums() async => [
    for (final a in (await call('getAlbumList2', {
      'type': 'newest',
      'size': 8,
    })).obj('albumList2').list('album'))
      (a.asMap.str('name'), a.asMap.str('artist')),
  ];

  Future<void> startScan({bool full = false}) =>
      call('startScan', {if (full) 'fullScan': true});
}

/// Navidrome: songs in the library, who's listening, newest albums, and
/// a library scan.
class NavidromeIntegration extends Integration {
  NavidromeIntegration();

  @override
  String get id => 'navidrome';

  late final scanData = serviceData(
    (api) => NavidromeClient(api).scanStatus(),
    poll: const Duration(seconds: 10),
  );
  late final nowData = serviceData(
    (api) => NavidromeClient(api).nowPlaying(),
    poll: const Duration(seconds: 15),
  );
  late final newestData = serviceData(
    (api) => NavidromeClient(api).newestAlbums(),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = NavidromeClient(api);
    final (scan, now) = await both(c.scanStatus(), c.nowPlaying());
    return [
      Metric('${now.length}', now.length == 1 ? 'Listener' : 'Listeners'),
      Metric(compactCount(scan.songs), 'Songs'),
      if (scan.scanning) const Metric('…', 'Scanning'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    ActionBar(
      children: [
        Consumer(
          builder: (context, ref, _) => OutlinedButton.icon(
            key: const ValueKey('navidromeScan'),
            icon: const Icon(Icons.refresh),
            label: const Text('Scan library'),
            onPressed: () async {
              await runAction(
                context,
                ref,
                s.id,
                (api) => NavidromeClient(api).startScan(),
                done: 'Scanning the library',
              );
              ref.invalidate(scanData(s.id));
            },
          ),
        ),
      ],
    ),
    Consumer(
      builder: (context, ref, _) => AsyncCard<NavidromeScan>(
        title: 'Library',
        value: ref.watch(scanData(s.id)),
        builder: (context, scan) => Column(
          children: [
            StatRow([
              Metric(compactCount(scan.songs), 'Songs'),
              Metric('${scan.folders}', 'Folders'),
              Metric(scan.scanning ? 'Scanning' : 'Idle', 'Scanner'),
            ]),
            if (scan.lastScan != null)
              ItemRow(title: 'Last scan', subtitle: formatDay(scan.lastScan!)),
          ],
        ),
      ),
    ),
    Consumer(
      builder: (context, ref, _) => AsyncCard<List<NowListening>>(
        title: 'Listening now',
        value: ref.watch(nowData(s.id)),
        builder: (context, now) => now.isEmpty
            ? const EmptyNote('Nobody is listening.')
            : Column(
                children: [
                  for (final n in now)
                    ItemRow(
                      leading: const Icon(Icons.headphones, size: 18),
                      title: '${n.title} · ${n.artist}',
                      subtitle: [
                        n.user,
                        n.player,
                      ].where((x) => x.isNotEmpty).join(' · '),
                    ),
                ],
              ),
      ),
    ),
    Consumer(
      builder: (context, ref, _) => AsyncCard<List<(String, String)>>(
        title: 'Newest albums',
        value: ref.watch(newestData(s.id)),
        builder: (context, albums) => albums.isEmpty
            ? const EmptyNote('No albums yet.')
            : Column(
                children: [
                  for (final (name, artist) in albums)
                    ItemRow(title: name, subtitle: artist),
                ],
              ),
      ),
    ),
  ];
}
