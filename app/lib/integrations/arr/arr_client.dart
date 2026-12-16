import '../api.dart';
import '../integration.dart';
import '../ui.dart' show parseTimeSpan;

/// A problem the app reports about itself (`/health`): an indexer
/// failing, a download client missing, a root folder gone.
class HealthIssue {
  const HealthIssue({
    required this.level,
    required this.message,
    this.source,
    this.wikiUrl,
  });
  factory HealthIssue.fromJson(Map<String, Object?> j) => HealthIssue(
    level: j.str('type', 'warning'),
    message: j.str('message'),
    source: j.strOrNull('source'),
    wikiUrl: j.strOrNull('wikiUrl'),
  );

  /// notice, warning or error.
  final String level;
  final String message;
  final String? source;
  final String? wikiUrl;

  bool get isError => level == 'error';
}

/// A show or movie in the manager's library.
class LibraryItem {
  const LibraryItem({
    required this.id,
    required this.title,
    this.year,
    this.have = 0,
    this.total = 0,
    this.size = 0,
    this.monitored = true,
    this.status,
    this.network,
    this.posterUrl,
  });
  final int id;
  final String title;
  final int? year;

  /// Files on disk out of what's wanted (episodes, or 1 for a movie).
  final int have;
  final int total;
  final int size;
  final bool monitored;

  /// continuing, ended, released, announced…
  final String? status;
  final String? network;
  final String? posterUrl;

  bool get complete => total > 0 && have >= total;
}

/// What Sonarr, Radarr and Prowlarr share: the Servarr API.
/// Lookups go through the arr's metadata servers (TheTVDB, TMDB), which
/// can be slow; Sonarr and Radarr themselves wait up to 100 seconds.
const lookupTimeout = Duration(seconds: 60);

class ArrClient {
  ArrClient(this.api, {this.version = 'v3'});
  final ServiceApi api;
  final String version;

  String p(String path) => '/api/$version/$path';

  Future<Map<String, Object?>> status() async =>
      (await api.get(p('system/status'))).asMap;

  Future<List<HealthIssue>> health() async => [
    for (final h in (await api.get(p('health'))).asList)
      HealthIssue.fromJson(h.asMap),
  ];

  Future<List<Choice>> qualityProfiles() async => [
    for (final q in (await api.get(p('qualityprofile'))).asList)
      Choice(q.asMap.integer('id'), q.asMap.str('name')),
  ];

  Future<List<Choice>> rootFolders() async => [
    for (final f in (await api.get(p('rootfolder'))).asList)
      Choice(
        f.asMap.str('path'),
        f.asMap.str('path'),
        detail: f.asMap['freeSpace'] == null
            ? null
            : '${(f.asMap.number('freeSpace') / (1 << 30)).toStringAsFixed(0)} GB free',
      ),
  ];

  /// Starts a background command (`RssSync`, `MissingEpisodeSearch`…).
  Future<void> command(String name, [Map<String, Object?> extra = const {}]) =>
      api.post(p('command'), body: {'name': name, ...extra});

  Future<List<Map<String, Object?>>> queueRecords(
    Map<String, Object?> include,
  ) async {
    final page = (await api.get(
      p('queue'),
      query: {'page': 1, 'pageSize': 100, ...include},
    )).asMap;
    return [for (final r in page.list('records')) r.asMap];
  }

  Future<int> queueCount() async {
    final page = (await api.get(
      p('queue'),
      query: {'page': 1, 'pageSize': 1},
    )).asMap;
    return page.integer('totalRecords');
  }

  Future<void> removeFromQueue(
    int id, {
    bool removeFromClient = true,
    bool blocklist = false,
  }) => api.delete(
    p('queue/$id'),
    query: {'removeFromClient': removeFromClient, 'blocklist': blocklist},
  );

  /// Turns one queue record into what the screens show. [describe] gives
  /// the title and detail from the series/episode or movie.
  static QueueEntry queueEntry(
    Map<String, Object?> r,
    (String, String?) Function(Map<String, Object?> r) describe,
  ) {
    final size = r.number('size');
    final left = r.number('sizeleft');
    final (title, detail) = describe(r);
    final messages = [
      for (final m in r.list('statusMessages'))
        for (final s in m.asMap.list('messages')) '$s',
      if (r['errorMessage'] != null) r.str('errorMessage'),
    ];
    final tracked = r.str('trackedDownloadStatus', 'ok');
    final state = r.str('trackedDownloadState');
    return QueueEntry(
      id: r.integer('id'),
      title: title,
      detail: detail,
      status: switch (state) {
        'importPending' => 'Waiting to import',
        'importing' => 'Importing',
        'failedPending' => 'Failed',
        _ => _statusWord(r.str('status')),
      },
      progress: size > 0 ? ((size - left) / size).clamp(0, 1).toDouble() : null,
      timeLeft: parseTimeSpan(r.strOrNull('timeleft')),
      client: r.strOrNull('downloadClient'),
      problem: tracked == 'ok' || messages.isEmpty ? null : messages.first,
      size: size.toInt(),
    );
  }

  static String _statusWord(String s) => switch (s.toLowerCase()) {
    'downloading' => 'Downloading',
    'paused' => 'Paused',
    'queued' => 'Queued',
    'completed' => 'Downloaded',
    'delay' => 'Delayed',
    'downloadclientunavailable' => 'Client unavailable',
    'warning' => 'Warning',
    'failed' => 'Failed',
    '' => 'Queued',
    _ => s[0].toUpperCase() + s.substring(1),
  };

  /// The poster from a lookup or library entry: the CDN copy if there is
  /// one (Labrador doesn't proxy images from the server yet).
  static String? poster(Map<String, Object?> j) {
    final remote = j.strOrNull('remotePoster');
    if (remote != null) return remote;
    for (final i in j.list('images')) {
      final m = i.asMap;
      if (m['coverType'] == 'poster' && m['remoteUrl'] != null) {
        return m.str('remoteUrl');
      }
    }
    return null;
  }
}
