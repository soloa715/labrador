import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

/// Jellyfin counts time in 100-nanosecond ticks.
Duration ticks(int t) => Duration(microseconds: t ~/ 10);

class JellyfinSession {
  const JellyfinSession({
    required this.id,
    required this.user,
    required this.client,
    required this.device,
    this.title,
    this.subtitle,
    this.position,
    this.runtime,
    this.paused = false,
    this.method,
    this.transcodeReasons = const [],
    this.canControl = false,
  });
  final String id;
  final String user;
  final String client;
  final String device;

  /// What's playing; null for an idle session.
  final String? title;
  final String? subtitle;
  final Duration? position;
  final Duration? runtime;
  final bool paused;

  /// DirectPlay, DirectStream or Transcode.
  final String? method;
  final List<String> transcodeReasons;
  final bool canControl;

  bool get playing => title != null;
  double? get progress =>
      position == null || runtime == null || runtime!.inSeconds == 0
      ? null
      : (position!.inMilliseconds / runtime!.inMilliseconds).clamp(0, 1);
}

class JellyfinClient {
  JellyfinClient(this.api);
  final ServiceApi api;

  Future<Map<String, Object?>> info() async =>
      (await api.get('/System/Info')).asMap;

  Future<List<JellyfinSession>> sessions() async => [
    for (final s in (await api.get(
      '/Sessions',
      query: {'activeWithinSeconds': 960},
    )).asList)
      _session(s.asMap),
  ];

  static JellyfinSession _session(Map<String, Object?> s) {
    final np = s.obj('NowPlayingItem');
    final ps = s.obj('PlayState');
    final tc = s.obj('TranscodingInfo');
    String? title, subtitle;
    if (np.isNotEmpty) {
      if (np.str('Type') == 'Episode') {
        title = np.str('SeriesName', np.str('Name'));
        final se = np['ParentIndexNumber'], ep = np['IndexNumber'];
        subtitle = [
          if (se != null && ep != null)
            'S${'$se'.padLeft(2, '0')}E${'$ep'.padLeft(2, '0')}',
          np.str('Name'),
        ].join(' · ');
      } else {
        title = np.str('Name');
        final y = np['ProductionYear'];
        subtitle = [
          np.str('Type'),
          if (y != null && !title.contains('($y)')) '$y',
        ].join(' · ');
      }
    }
    var method = ps.strOrNull('PlayMethod');
    if (tc.isNotEmpty && !tc.boolean('IsVideoDirect', true)) {
      method = 'Transcode';
    }
    return JellyfinSession(
      id: s.str('Id'),
      user: s.str('UserName', 'Unknown user'),
      client: s.str('Client'),
      device: s.str('DeviceName'),
      title: title,
      subtitle: subtitle,
      position: np.isEmpty ? null : ticks(ps.integer('PositionTicks')),
      runtime: np['RunTimeTicks'] == null
          ? null
          : ticks(np.integer('RunTimeTicks')),
      paused: ps.boolean('IsPaused'),
      method: np.isEmpty ? null : method,
      transcodeReasons: [for (final r in tc.list('TranscodeReasons')) '$r'],
      canControl: s.boolean('SupportsRemoteControl', true),
    );
  }

  Future<void> playState(String session, String command) =>
      api.post('/Sessions/$session/Playing/$command');

  Future<void> message(String session, String text) => api.post(
    '/Sessions/$session/Message',
    body: {'Header': 'Labrador', 'Text': text, 'TimeoutMs': 8000},
  );

  Future<Map<String, int>> counts() async {
    final j = (await api.get('/Items/Counts')).asMap;
    return {for (final e in j.entries) e.key: j.integer(e.key)};
  }

  Future<List<(String, String)>> libraries() async => [
    for (final f in (await api.get('/Library/VirtualFolders')).asList)
      (f.asMap.str('Name'), f.asMap.str('CollectionType', 'mixed')),
  ];

  Future<List<(String, String)>> latest() async => [
    for (final i in (await api.get(
      '/Items',
      query: {
        'Recursive': true,
        'IncludeItemTypes': 'Movie,Episode',
        'SortBy': 'DateCreated',
        'SortOrder': 'Descending',
        'Limit': 8,
        'Fields': 'SeriesName,ProductionYear',
      },
    )).asMap.list('Items'))
      _itemLine(i.asMap),
  ];

  static (String, String) _itemLine(Map<String, Object?> i) {
    if (i.str('Type') == 'Episode') {
      return (
        i.str('SeriesName', i.str('Name')),
        [
          if (i['ParentIndexNumber'] != null && i['IndexNumber'] != null)
            'S${'${i['ParentIndexNumber']}'.padLeft(2, '0')}E${'${i['IndexNumber']}'.padLeft(2, '0')}',
          i.str('Name'),
        ].join(' · '),
      );
    }
    return (
      i.str('Name'),
      [i.str('Type'), ?i.strOrNull('ProductionYear')].join(' · '),
    );
  }

  Future<List<LibraryHit>> search(String term) async => [
    for (final i in (await api.get(
      '/Items',
      query: {
        'searchTerm': term,
        'Recursive': true,
        'IncludeItemTypes': 'Movie,Series',
        'Limit': 20,
        'Fields': 'ProductionYear',
      },
    )).asMap.list('Items'))
      LibraryHit(
        title: i.asMap.str('Name'),
        year: i.asMap['ProductionYear'] == null
            ? null
            : i.asMap.integer('ProductionYear'),
        type: i.asMap.str('Type') == 'Series' ? 'Show' : i.asMap.str('Type'),
      ),
  ];

  Future<List<(String, DateTime?)>> activity() async => [
    for (final e in (await api.get(
      '/System/ActivityLog/Entries',
      query: {'limit': 8},
    )).asMap.list('Items'))
      (e.asMap.str('Name'), e.asMap.date('Date')),
  ];

  Future<void> scanLibraries() => api.post('/Library/Refresh');
  Future<void> restart() => api.post('/System/Restart');
}

/// Emby, which Jellyfin forked from: the same API for everything Labrador
/// uses, signed in with an `X-Emby-Token` API key.
class EmbyIntegration extends JellyfinIntegration {
  EmbyIntegration();

  @override
  String get id => 'emby';
}

/// Jellyfin: who's watching (with pause, stop and messages), library
/// counts, recently added, activity, scan and restart.
class JellyfinIntegration extends Integration implements MediaLibrary {
  JellyfinIntegration();

  @override
  String get id => 'jellyfin';

  late final sessionsData = serviceData(
    (api) => JellyfinClient(api).sessions(),
    poll: const Duration(seconds: 5),
  );
  late final infoData = serviceData((api) => JellyfinClient(api).info());
  late final countsData = serviceData((api) => JellyfinClient(api).counts());
  late final librariesData = serviceData(
    (api) => JellyfinClient(api).libraries(),
  );
  late final latestData = serviceData((api) => JellyfinClient(api).latest());
  late final activityData = serviceData(
    (api) => JellyfinClient(api).activity(),
    poll: const Duration(seconds: 30),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = JellyfinClient(api);
    final (sessions, counts) = await both(c.sessions(), c.counts());
    final playing = sessions.where((s) => s.playing).length;
    return [
      Metric('$playing', playing == 1 ? 'Stream' : 'Streams'),
      Metric('${counts['MovieCount'] ?? 0}', 'Movies'),
      Metric('${counts['SeriesCount'] ?? 0}', 'Shows'),
    ];
  }

  @override
  Future<List<LibraryHit>> searchLibrary(ServiceApi api, String term) =>
      JellyfinClient(api).search(term);

  @override
  List<Widget> sections(ServiceInstance s) => [
    _JellyfinActions(j: this, service: s),
    _ServerCard(j: this, serviceId: s.id),
    _NowPlayingCard(j: this, serviceId: s.id),
    _LibraryCard(j: this, serviceId: s.id),
    _ListCard(title: 'Recently added', data: latestData, serviceId: s.id),
    _ActivityCard(j: this, serviceId: s.id),
  ];
}

class _JellyfinActions extends ConsumerWidget {
  const _JellyfinActions({required this.j, required this.service});
  final JellyfinIntegration j;
  final ServiceInstance service;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ActionBar(
    children: [
      OutlinedButton.icon(
        key: const ValueKey('jellyfinScan'),
        onPressed: () => runAction(
          context,
          ref,
          service.id,
          (api) => JellyfinClient(api).scanLibraries(),
          done: 'Scanning all libraries',
        ),
        icon: const Icon(Icons.sync),
        label: const Text('Scan libraries'),
      ),
      OutlinedButton.icon(
        key: const ValueKey('jellyfinRestart'),
        onPressed: () async {
          final ok = await confirm(
            context,
            title: 'Restart ${service.name}?',
            body: 'Everyone watching is interrupted until the server is back, usually within a minute.',
            action: 'Restart',
          );
          if (!ok || !context.mounted) return;
          await runAction(
            context,
            ref,
            service.id,
            (api) => JellyfinClient(api).restart(),
            done: 'Restarting ${service.name}',
          );
        },
        icon: const Icon(Icons.restart_alt),
        label: const Text('Restart server'),
      ),
    ],
  );
}

class _ServerCard extends ConsumerWidget {
  const _ServerCard({required this.j, required this.serviceId});
  final JellyfinIntegration j;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(j.infoData(serviceId));
    final i = v.value;
    // Only worth a card when the server wants something.
    if (i == null ||
        !(i.boolean('HasPendingRestart') || i.boolean('HasUpdateAvailable'))) {
      return v.hasError
          ? AsyncCard(
              title: 'Server',
              value: v,
              builder: (_, _) => const SizedBox(),
            )
          : const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: LabSpace.s4),
      child: LabCard(
        title: 'Server',
        accent: context.lab.warn.withValues(alpha: .5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (i.boolean('HasPendingRestart'))
              const ItemRow(
                title: 'Restart needed',
                subtitle:
                    'A plugin or setting change takes effect after a restart.',
              ),
            if (i.boolean('HasUpdateAvailable'))
              const ItemRow(
                title: 'Update available',
                subtitle: 'Update the container or package to get it.',
              ),
          ],
        ),
      ),
    );
  }
}

class _NowPlayingCard extends ConsumerWidget {
  const _NowPlayingCard({required this.j, required this.serviceId});
  final JellyfinIntegration j;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.lab;
    return AsyncCard<List<JellyfinSession>>(
      title: 'Now playing',
      value: ref.watch(j.sessionsData(serviceId)),
      builder: (context, all) {
        final list = all.where((s) => s.playing).toList();
        if (list.isEmpty) return const EmptyNote('Nobody is watching.');
        return Column(
          children: [
            for (final s in list)
              ItemRow(
                key: ValueKey('session-${s.id}'),
                leading: Icon(
                  s.paused
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                  color: s.paused ? c.inkMuted : c.ok,
                ),
                title: s.title!,
                subtitle: [
                  [?s.subtitle].join(),
                  [
                    s.user,
                    if (s.device.isNotEmpty) s.device,
                    if (s.client.isNotEmpty) s.client,
                  ].join(' · '),
                  [
                    switch (s.method) {
                      'Transcode' => 'Transcoding',
                      'DirectStream' => 'Direct stream',
                      'DirectPlay' => 'Direct play',
                      _ => s.method ?? '',
                    },
                    if (s.transcodeReasons.isNotEmpty)
                      s.transcodeReasons.map(_reason).join(', '),
                    if (s.position != null && s.runtime != null)
                      '${_clock(s.position!)} / ${_clock(s.runtime!)}',
                  ].where((e) => e.isNotEmpty).join(' · '),
                ].where((e) => e.isNotEmpty).join('\n'),
                below: s.progress == null ? null : ThinProgress(s.progress),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: s.paused ? 'Resume' : 'Pause',
                      icon: Icon(s.paused ? Icons.play_arrow : Icons.pause),
                      onPressed: () => runAction(
                        context,
                        ref,
                        serviceId,
                        (api) => JellyfinClient(api)
                            .playState(s.id, s.paused ? 'Unpause' : 'Pause'),
                        done: s.paused ? 'Resumed' : 'Paused',
                      ),
                    ),
                    IconButton(
                      key: ValueKey('stop-${s.id}'),
                      tooltip: 'Stop',
                      icon: const Icon(Icons.stop),
                      onPressed: () async {
                        final ok = await confirm(
                          context,
                          title: 'Stop ${s.user}\'s stream?',
                          body: '${s.title} stops playing on ${s.device}.',
                          action: 'Stop',
                        );
                        if (!ok || !context.mounted) return;
                        await runAction(
                          context,
                          ref,
                          serviceId,
                          (api) => JellyfinClient(api).playState(s.id, 'Stop'),
                          done: 'Stopped',
                        );
                      },
                    ),
                    IconButton(
                      tooltip: 'Send a message',
                      icon: const Icon(Icons.chat_bubble_outline),
                      onPressed: () => _message(context, ref, s),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _message(
    BuildContext context,
    WidgetRef ref,
    JellyfinSession s,
  ) async {
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Message ${s.user}'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(hintText: 'Shown on ${s.device}'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (text == null || text.isEmpty || !context.mounted) return;
    await runAction(
      context,
      ref,
      serviceId,
      (api) => JellyfinClient(api).message(s.id, text),
      done: 'Message sent',
    );
  }

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }

  /// Jellyfin's transcode reasons, in words.
  static String _reason(String r) => switch (r) {
    'ContainerNotSupported' => 'container not supported',
    'VideoCodecNotSupported' => 'video codec not supported',
    'AudioCodecNotSupported' => 'audio codec not supported',
    'SubtitleCodecNotSupported' => 'subtitles burned in',
    'ContainerBitrateExceedsLimit' => 'bitrate over limit',
    'VideoBitrateNotSupported' => 'video bitrate over limit',
    'AudioChannelsNotSupported' => 'audio channels',
    'VideoResolutionNotSupported' => 'resolution',
    'VideoRangeTypeNotSupported' => 'HDR not supported',
    _ => r,
  };
}

class _LibraryCard extends ConsumerWidget {
  const _LibraryCard({required this.j, required this.serviceId});
  final JellyfinIntegration j;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final libs = ref.watch(j.librariesData(serviceId)).value;
    return AsyncCard<Map<String, int>>(
      title: 'Library',
      value: ref.watch(j.countsData(serviceId)),
      builder: (context, n) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatRow([
            Metric('${n['MovieCount'] ?? 0}', 'Movies'),
            Metric('${n['SeriesCount'] ?? 0}', 'Shows'),
            Metric('${n['EpisodeCount'] ?? 0}', 'Episodes'),
            if ((n['SongCount'] ?? 0) > 0) Metric('${n['SongCount']}', 'Songs'),
            if ((n['BookCount'] ?? 0) > 0) Metric('${n['BookCount']}', 'Books'),
          ]),
          if (libs != null && libs.isNotEmpty) ...[
            const SizedBox(height: LabSpace.s3),
            Text(
              libs.map((l) => l.$1).join(' · '),
              style: context.labText.caption,
            ),
          ],
        ],
      ),
    );
  }
}

class _ListCard extends ConsumerWidget {
  const _ListCard({
    required this.title,
    required this.data,
    required this.serviceId,
  });
  final String title;
  final FutureProviderFamily<List<(String, String)>, String> data;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard(
    title: title,
    value: ref.watch(data(serviceId)),
    builder: (context, items) => items.isEmpty
        ? const EmptyNote('Nothing yet.')
        : Column(
            children: [
              for (final (t, s) in items) ItemRow(title: t, subtitle: s),
            ],
          ),
  );
}

class _ActivityCard extends ConsumerWidget {
  const _ActivityCard({required this.j, required this.serviceId});
  final JellyfinIntegration j;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard(
    title: 'Activity',
    value: ref.watch(j.activityData(serviceId)),
    builder: (context, items) => items.isEmpty
        ? const EmptyNote('No activity yet.')
        : Column(
            children: [
              for (final (name, at) in items)
                ItemRow(
                  title: name,
                  subtitle: at == null
                      ? null
                      : '${formatDay(at)} ${formatTime(at)}',
                ),
            ],
          ),
  );
}
