import 'package:material_ui/material_ui.dart';

import '../design/widgets.dart' show Metric;
import '../model/service.dart';
import 'api.dart';

/// Code for one service type, above L1 (see ADR 0003): live numbers for
/// its Home tile (L2), actions (L3) and native screens (L4).
///
/// Integrations are compiled in. Each one lives in
/// `lib/integrations/<id>/` and is listed in `lib/integrations/registry.dart`.
abstract class Integration {
  const Integration();

  /// The catalogue id this code serves (`sonarr`, `jellyfin`…).
  String get id;

  /// L2: a few live numbers for the Home tile, most important first.
  Future<List<Metric>> dashboard(ServiceApi api) async => const [];

  /// L3/L4: the native sections of the service's detail screen, shown
  /// above its status and addresses.
  List<Widget> sections(ServiceInstance s) => const [];

  /// An optional card on Home under the attention card, e.g. pinned Home
  /// Assistant entities. Null when there is nothing to show.
  Widget? homeCard(ServiceInstance s) => null;
}

/// What the Media tab shows: shows and movies, upcoming releases, the
/// download queue, and adding new titles. Sonarr and Radarr implement it.
abstract interface class MediaManager {
  MediaKind get kind;
  Future<List<MediaHit>> lookup(ServiceApi api, String term);
  Future<AddChoices> addChoices(ServiceApi api);
  Future<void> add(ServiceApi api, MediaHit hit, AddRequest request);
  Future<List<Upcoming>> upcoming(ServiceApi api, DateTime from, DateTime to);
  Future<List<QueueEntry>> queue(ServiceApi api);
  Future<void> removeFromQueue(
    ServiceApi api,
    int id, {
    bool removeFromClient = true,
    bool blocklist = false,
  });
}

/// A media server's library (Jellyfin today): search what's already there.
abstract interface class MediaLibrary {
  Future<List<LibraryHit>> searchLibrary(ServiceApi api, String term);
}

enum MediaKind {
  show('Show', 'Shows'),
  movie('Movie', 'Movies'),
  artist('Artist', 'Artists');

  const MediaKind(this.label, this.plural);
  final String label, plural;
}

/// A title found by a lookup (from the manager's metadata source).
class MediaHit {
  const MediaHit({
    required this.kind,
    required this.title,
    this.year,
    this.overview,
    this.posterUrl,
    this.libraryId,
    this.network,
    this.raw = const {},
  });
  final MediaKind kind;
  final String title;
  final int? year;
  final String? overview;
  final String? posterUrl;

  /// Set when the title is already in the manager's library.
  final int? libraryId;

  /// TV network or studio.
  final String? network;

  /// The lookup result as the API returned it; sent back when adding.
  final Map<String, Object?> raw;

  bool get inLibrary => libraryId != null;
}

class LibraryHit {
  const LibraryHit({required this.title, this.year, required this.type});
  final String title;
  final int? year;
  final String type;
}

class Choice {
  const Choice(this.id, this.name, {this.detail});
  final Object id;
  final String name;
  final String? detail;
}

/// Quality profiles and root folders to pick from when adding.
class AddChoices {
  const AddChoices({required this.profiles, required this.folders});
  final List<Choice> profiles;
  final List<Choice> folders;
}

class AddRequest {
  const AddRequest({
    required this.profileId,
    required this.rootFolder,
    this.monitored = true,
    this.searchNow = true,
  });
  final int profileId;
  final String rootFolder;
  final bool monitored;
  final bool searchNow;
}

/// An episode airing or a movie releasing.
class Upcoming {
  const Upcoming({
    required this.kind,
    required this.title,
    required this.when,
    this.detail,
    this.hasFile = false,
  });
  final MediaKind kind;

  /// Show or movie title.
  final String title;
  final DateTime when;

  /// "S02E05 · Episode title" or "Digital release".
  final String? detail;
  final bool hasFile;
}

/// One item in a manager's download queue.
class QueueEntry {
  const QueueEntry({
    required this.id,
    required this.title,
    this.detail,
    this.status = '',
    this.progress,
    this.timeLeft,
    this.client,
    this.problem,
    this.size = 0,
  });
  final int id;
  final String title;
  final String? detail;

  /// downloading, paused, queued, completed…
  final String status;

  /// 0–1, or null when unknown.
  final double? progress;
  final Duration? timeLeft;
  final String? client;

  /// A warning or error the manager reports for this item.
  final String? problem;
  final int size;
}

/// What the Downloads tab shows and controls: qBittorrent and SABnzbd.
abstract interface class DownloadClient {
  Future<DownloadState> downloads(ServiceApi api);
  Future<void> pauseAll(ServiceApi api);
  Future<void> resumeAll(ServiceApi api);
  Future<void> pause(ServiceApi api, DownloadItem item);
  Future<void> resume(ServiceApi api, DownloadItem item);
  Future<void> remove(
    ServiceApi api,
    DownloadItem item, {
    bool deleteFiles = false,
  });

  /// Sets the download speed limit; null removes it.
  Future<void> setLimit(ServiceApi api, int? bytesPerSecond);
}

class DownloadState {
  const DownloadState({
    required this.items,
    this.downSpeed = 0,
    this.upSpeed,
    this.paused = false,
    this.limit,
    this.history = const [],
    this.note,
  });
  final List<DownloadItem> items;

  /// Bytes per second.
  final int downSpeed;
  final int? upSpeed;

  /// The whole client is paused.
  final bool paused;

  /// Download limit in bytes per second; null for none.
  final int? limit;

  /// Recently finished or failed (SABnzbd).
  final List<DownloadItem> history;

  /// A connection warning, e.g. "Firewalled".
  final String? note;
}

class DownloadItem {
  const DownloadItem({
    required this.id,
    required this.name,
    this.progress = 0,
    this.state = '',
    this.paused = false,
    this.failed = false,
    this.done = false,
    this.speed = 0,
    this.eta,
    this.size = 0,
    this.category,
    this.detail,
  });
  final String id;
  final String name;

  /// 0–1.
  final double progress;

  /// In words: Downloading, Stalled, Seeding, Queued…
  final String state;
  final bool paused;
  final bool failed;
  final bool done;
  final int speed;
  final Duration? eta;
  final int size;
  final String? category;

  /// Why it failed, seeds and peers…
  final String? detail;
}

/// What the Servers tab shows and controls: containers, VMs, LXCs.
abstract interface class WorkloadHost {
  Future<List<Workload>> workloads(ServiceApi api);
  Future<void> act(ServiceApi api, Workload w, WorkloadAction action);

  /// The last lines of a workload's log, oldest first; null if the host
  /// can't show logs.
  Future<String?> logs(ServiceApi api, Workload w);
}

enum WorkloadAction {
  start('Start', destructive: false),
  stop('Stop'),
  shutdown('Shut down'),
  restart('Restart'),
  reboot('Reboot'),

  /// Pulls and starts again from its definition (Komodo).
  redeploy('Redeploy');

  const WorkloadAction(this.label, {this.destructive = true});
  final String label;

  /// Asks first: it interrupts what's running.
  final bool destructive;
}

enum WorkloadKind {
  container('Container'),
  vm('VM'),
  lxc('LXC'),
  node('Node'),
  stack('Stack'),
  game('Game server');

  const WorkloadKind(this.label);
  final String label;
}

class Workload {
  const Workload({
    required this.id,
    required this.name,
    required this.kind,
    required this.running,
    this.state = '',
    this.group,
    this.detail,
    this.health,
    this.cpu,
    this.memory,
    this.memoryMax,
    this.actions = const {},
    this.ref = const {},
  });
  final String id;
  final String name;
  final WorkloadKind kind;
  final bool running;

  /// In words: Running, Exited (0), Stopped, Paused…
  final String state;

  /// Docker host, Portainer environment or Proxmox node.
  final String? group;

  /// Image, uptime, OS…
  final String? detail;

  /// Container health check: healthy, unhealthy, starting.
  final String? health;

  /// CPU use 0–1, memory in bytes.
  final double? cpu;
  final int? memory;
  final int? memoryMax;
  final Set<WorkloadAction> actions;

  /// Whatever the host needs to act on it (node, endpoint id…).
  final Map<String, Object?> ref;
}

/// A network-wide ad blocker (Pi-hole, AdGuard Home): today's numbers,
/// and pausing or resuming blocking.
abstract interface class AdBlocker {
  Future<BlockerState> blocker(ServiceApi api);

  /// Turns blocking on, or off for [pauseFor] (null: until turned on).
  Future<void> setBlocking(ServiceApi api, bool on, {Duration? pauseFor});
}

class BlockerState {
  const BlockerState({
    required this.blocking,
    this.resumesIn,
    this.queries = 0,
    this.blocked = 0,
    this.listed,
    this.clients,
    this.topBlocked = const [],
  });
  final bool blocking;

  /// When paused with a timer: how long until blocking comes back.
  final Duration? resumesIn;

  /// Today's (AdGuard: the stats window's) queries and how many were blocked.
  final int queries, blocked;

  /// Domains on the block lists.
  final int? listed;
  final int? clients;

  /// Most-blocked domains with their counts.
  final List<(String, int)> topBlocked;

  double get blockedShare => queries == 0 ? 0 : blocked / queries;
}
