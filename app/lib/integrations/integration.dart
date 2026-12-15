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
  movie('Movie', 'Movies');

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
