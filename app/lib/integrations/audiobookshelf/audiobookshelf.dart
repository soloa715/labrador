import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class AbsLibrary {
  const AbsLibrary({
    required this.id,
    required this.name,
    required this.mediaType,
    this.items = 0,
    this.size = 0,
    this.duration = Duration.zero,
  });
  final String id, name;

  /// book or podcast.
  final String mediaType;
  final int items, size;
  final Duration duration;
}

class AbsListener {
  const AbsListener(this.user, this.title, this.author, this.device);
  final String user, title;
  final String? author, device;
}

class AudiobookshelfClient {
  AudiobookshelfClient(this.api);
  final ServiceApi api;

  /// Every library with its totals (one stats call each).
  Future<List<AbsLibrary>> libraries() async {
    final libs = (await api.get('/api/libraries')).asMap.list('libraries');
    return Future.wait([
      for (final l in libs.map((l) => l.asMap))
        api.get('/api/libraries/${l.str('id')}/stats').then((s) {
          final st = s.asMap;
          return AbsLibrary(
            id: l.str('id'),
            name: l.str('name'),
            mediaType: l.str('mediaType', 'book'),
            items: st.integer('totalItems'),
            size: st.integer('totalSize'),
            duration: Duration(seconds: st.number('totalDuration').round()),
          );
        }),
    ]);
  }

  /// Who's listening now. Admins only; null for anyone else.
  Future<List<AbsListener>?> listening() async {
    final Map<String, Object?> j;
    try {
      j = (await api.get('/api/users/online')).asMap;
    } on ApiException catch (e) {
      if (e.status == 403) return null;
      rethrow;
    }
    final names = {
      for (final u in j.list('usersOnline'))
        u.asMap.str('id'): u.asMap.str('username'),
    };
    return [
      for (final s in j.list('openSessions').map((s) => s.asMap))
        AbsListener(
          names[s.str('userId')] ?? 'Someone',
          s.str('displayTitle'),
          s.strOrNull('displayAuthor'),
          s.obj('deviceInfo').strOrNull('deviceName') ??
              s.strOrNull('mediaPlayer'),
        ),
    ];
  }

  Future<void> scan(String libraryId) =>
      api.post('/api/libraries/$libraryId/scan');
}

/// Audiobookshelf: books and podcasts per library, who's listening, and
/// scanning a library for new files.
class AudiobookshelfIntegration extends Integration {
  AudiobookshelfIntegration();

  @override
  String get id => 'audiobookshelf';

  late final librariesData = serviceData(
    (api) => AudiobookshelfClient(api).libraries(),
  );
  late final listeningData = serviceData(
    (api) => AudiobookshelfClient(api).listening(),
    poll: const Duration(seconds: 15),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = AudiobookshelfClient(api);
    final (libs, now) = await both(c.libraries(), c.listening());
    int count(String type) =>
        libs.where((l) => l.mediaType == type).fold(0, (a, l) => a + l.items);
    return [
      if (now != null) Metric('${now.length}', 'Listening'),
      Metric('${count('book')}', 'Books'),
      if (libs.any((l) => l.mediaType == 'podcast'))
        Metric('${count('podcast')}', 'Podcasts'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    Consumer(
      builder: (context, ref, _) => AsyncCard<List<AbsListener>?>(
        title: 'Listening now',
        value: ref.watch(listeningData(s.id)),
        builder: (context, now) => now == null
            ? const EmptyNote(
                'Only an admin\'s API key can see who is listening.',
              )
            : now.isEmpty
            ? const EmptyNote('Nobody is listening.')
            : Column(
                children: [
                  for (final n in now)
                    ItemRow(
                      leading: const Icon(Icons.headphones, size: 18),
                      title: n.title,
                      subtitle: [n.user, ?n.author, ?n.device].join(' · '),
                    ),
                ],
              ),
      ),
    ),
    Consumer(
      builder: (context, ref, _) => AsyncCard<List<AbsLibrary>>(
        title: 'Libraries',
        value: ref.watch(librariesData(s.id)),
        builder: (context, libs) => libs.isEmpty
            ? const EmptyNote('No libraries yet. Add one in Audiobookshelf.')
            : Column(
                children: [
                  for (final l in libs)
                    ItemRow(
                      leading: Icon(
                        l.mediaType == 'podcast'
                            ? Icons.podcasts
                            : Icons.menu_book_outlined,
                        size: 18,
                      ),
                      title: l.name,
                      subtitle: [
                        '${l.items} ${l.mediaType == 'podcast' ? 'podcasts' : 'items'}',
                        if (l.duration > Duration.zero)
                          '${l.duration.inHours} hours',
                        if (l.size > 0) formatBytes(l.size),
                      ].join(' · '),
                      trailing: IconButton(
                        key: ValueKey('absScan-${l.id}'),
                        tooltip: 'Scan for new files',
                        icon: const Icon(Icons.refresh),
                        onPressed: () async {
                          await runAction(
                            context,
                            ref,
                            s.id,
                            (api) => AudiobookshelfClient(api).scan(l.id),
                            done: 'Scanning ${l.name}',
                          );
                          ref.invalidate(librariesData(s.id));
                        },
                      ),
                    ),
                ],
              ),
      ),
    ),
  ];
}
