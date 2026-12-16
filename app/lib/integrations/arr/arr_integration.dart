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
import 'add_media.dart';
import 'arr_client.dart';

/// Sonarr and Radarr: the same screens over slightly different APIs.
abstract class ArrIntegration extends Integration implements MediaManager {
  ArrIntegration();

  /// "series" or "movie", as the API names it.
  String get noun;
  String get missingSearchCommand;

  ArrClient client(ServiceApi api) => ArrClient(api);

  Future<List<LibraryItem>> library(ServiceApi api);
  Future<int> missingCount(ServiceApi api);
  Future<void> searchItem(ServiceApi api, int id);
  Future<void> refreshItem(ServiceApi api, int id);

  late final healthData = serviceData(
    (api) => client(api).health(),
    poll: const Duration(minutes: 1),
  );
  late final queueData = serviceData(queue, poll: const Duration(seconds: 5));
  late final upcomingData = serviceData((api) {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day);
    return upcoming(api, from, from.add(const Duration(days: 7)));
  });
  late final libraryData = serviceData(library);
  late final missingData = serviceData(missingCount);
  late final choicesData = serviceData(addChoices);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final c = client(api);
    final (queued, missing, issues) = await all3(
      c.queueCount(),
      missingCount(api),
      c.health(),
    );
    final problems = issues.where((i) => i.level != 'notice').length;
    return [
      Metric('$queued', 'Downloading'),
      Metric('$missing', 'Missing'),
      if (problems > 0) Metric('$problems', problems == 1 ? 'Issue' : 'Issues'),
    ];
  }

  @override
  Future<AddChoices> addChoices(ServiceApi api) async {
    final c = client(api);
    final (profiles, folders) = await both(
      c.qualityProfiles(),
      c.rootFolders(),
    );
    return AddChoices(profiles: profiles, folders: folders);
  }

  @override
  Future<void> removeFromQueue(
    ServiceApi api,
    int id, {
    bool removeFromClient = true,
    bool blocklist = false,
  }) => client(api).removeFromQueue(
    id,
    removeFromClient: removeFromClient,
    blocklist: blocklist,
  );

  @override
  List<Widget> sections(ServiceInstance s) => [
    _ArrActions(arr: this, service: s),
    HealthIssuesCard(data: healthData, serviceId: s.id),
    QueueCard(manager: this, data: queueData, serviceId: s.id),
    _UpcomingCard(arr: this, serviceId: s.id),
    _LibraryCard(arr: this, service: s),
  ];
}

class _ArrActions extends ConsumerWidget {
  const _ArrActions({required this.arr, required this.service});
  final ArrIntegration arr;
  final ServiceInstance service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kind = arr.kind;
    return ActionBar(
      children: [
        FilledButton.icon(
          key: ValueKey('add-${arr.id}'),
          onPressed: () =>
              openAddMedia(context, service: service, manager: arr),
          icon: const Icon(Icons.add),
          label: Text('Add ${kind.label.toLowerCase()}'),
        ),
        OutlinedButton.icon(
          onPressed: () => runAction(
            context,
            ref,
            service.id,
            (api) => arr.client(api).command(arr.missingSearchCommand),
            done: 'Searching for everything missing',
          ),
          icon: const Icon(Icons.manage_search),
          label: const Text('Search missing'),
        ),
        OutlinedButton.icon(
          onPressed: () => runAction(
            context,
            ref,
            service.id,
            (api) => arr.client(api).command('RssSync'),
            done: 'Checking indexers for new releases',
          ),
          icon: const Icon(Icons.rss_feed),
          label: const Text('RSS sync'),
        ),
      ],
    );
  }
}

/// The app's own health warnings; hidden when there are none.
class HealthIssuesCard extends ConsumerWidget {
  const HealthIssuesCard({
    super.key,
    required this.data,
    required this.serviceId,
  });
  final FutureProviderFamily<List<HealthIssue>, String> data;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.lab;
    final v = ref.watch(data(serviceId));
    // Load errors show in the other cards; this one only lists issues.
    if (!v.hasValue) return const SizedBox.shrink();
    final issues = v.requireValue.where((i) => i.level != 'notice').toList();
    if (issues.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: LabSpace.s4),
      child: LabCard(
        key: const ValueKey('arrHealth'),
        title: 'Health',
        accent: (issues.any((i) => i.isError) ? c.down : c.warn).withValues(
          alpha: .5,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final i in issues)
              ItemRow(
                leading: Icon(
                  i.isError ? Icons.error_outline : Icons.warning_amber_rounded,
                  size: 18,
                  color: i.isError ? c.down : c.warn,
                ),
                title: i.message,
                subtitle: i.source,
              ),
          ],
        ),
      ),
    );
  }
}

/// A manager's download queue with progress and a remove action.
class QueueCard extends ConsumerWidget {
  const QueueCard({
    super.key,
    required this.manager,
    required this.data,
    required this.serviceId,
    this.title = 'Queue',
  });
  final MediaManager manager;
  final FutureProviderFamily<List<QueueEntry>, String> data;
  final String serviceId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncCard<List<QueueEntry>>(
      title: title,
      value: ref.watch(data(serviceId)),
      builder: (context, items) => items.isEmpty
          ? const EmptyNote('Nothing downloading.')
          : Column(
              children: [
                for (final q in items)
                  QueueRow(entry: q, onRemove: () => _remove(context, ref, q)),
              ],
            ),
    );
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    QueueEntry q,
  ) async {
    final blocklist = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${q.title}?'),
        content: const Text(
          'The download is removed from the queue and from the download client. '
          'Blocklisting also stops this release being grabbed again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove and blocklist'),
          ),
          DangerButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (blocklist == null || !context.mounted) return;
    await runAction(
      context,
      ref,
      serviceId,
      (api) => manager.removeFromQueue(api, q.id, blocklist: blocklist),
      done: 'Removed ${q.title}',
    );
  }
}

class QueueRow extends StatelessWidget {
  const QueueRow({super.key, required this.entry, this.onRemove, this.source});
  final QueueEntry entry;
  final VoidCallback? onRemove;

  /// Which service it's from, on the Media tab.
  final String? source;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final q = entry;
    final bits = [
      q.status,
      if (q.progress != null) '${(q.progress! * 100).round()}%',
      if (q.timeLeft != null && q.status == 'Downloading')
        '${formatDuration(q.timeLeft!)} left',
      if (q.size > 0) formatBytes(q.size),
      ?source,
    ];
    return ItemRow(
      title: q.title,
      subtitle: [
        if (q.detail != null) q.detail!,
        bits.join(' · '),
        if (q.problem != null) q.problem!,
      ].join('\n'),
      below: q.progress == null
          ? null
          : ThinProgress(q.progress, color: q.problem != null ? c.warn : null),
      trailing: onRemove == null
          ? null
          : IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close),
              onPressed: onRemove,
            ),
    );
  }
}

class _UpcomingCard extends ConsumerWidget {
  const _UpcomingCard({required this.arr, required this.serviceId});
  final ArrIntegration arr;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncCard<List<Upcoming>>(
      title: 'Next 7 days',
      value: ref.watch(arr.upcomingData(serviceId)),
      builder: (context, items) => items.isEmpty
          ? EmptyNote(
              switch (arr.kind) {
                MediaKind.show => 'No episodes airing this week.',
                MediaKind.artist => 'No albums out this week.',
                MediaKind.movie => 'No releases this week.',
              },
            )
          : UpcomingList(items: items),
    );
  }
}

/// Upcoming items grouped by day.
class UpcomingList extends StatelessWidget {
  const UpcomingList({super.key, required this.items, this.showKind = false});
  final List<Upcoming> items;
  final bool showKind;

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    final c = context.lab;
    final sorted = [...items]..sort((a, b) => a.when.compareTo(b.when));
    final children = <Widget>[];
    String? day;
    for (final u in sorted) {
      final d = formatDay(u.when);
      if (d != day) {
        day = d;
        children.add(
          Padding(
            padding: EdgeInsets.only(
              top: children.isEmpty ? 0 : LabSpace.s3,
              bottom: LabSpace.s1,
            ),
            child: Text(
              d,
              style: t.caption.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        );
      }
      children.add(
        ItemRow(
          leading: Icon(
            switch (u.kind) {
              MediaKind.show => Icons.tv,
              MediaKind.artist => Icons.album_outlined,
              MediaKind.movie => Icons.movie_outlined,
            },
            size: 18,
            color: c.inkMuted,
          ),
          title: u.title,
          subtitle: [
            if (u.kind == MediaKind.show) formatTime(u.when),
            ?u.detail,
          ].join(' · '),
          trailing: u.hasFile
              ? const StatusPill(Health.healthy, label: 'Downloaded')
              : null,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _LibraryCard extends ConsumerWidget {
  const _LibraryCard({required this.arr, required this.service});
  final ArrIntegration arr;
  final ServiceInstance service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final missing = ref.watch(arr.missingData(service.id)).value;
    return AsyncCard<List<LibraryItem>>(
      title: 'Library',
      value: ref.watch(arr.libraryData(service.id)),
      trailing: TextButton(
        key: ValueKey('browse-${arr.id}'),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => LibraryScreen(arr: arr, service: service),
          ),
        ),
        child: const Text('Browse'),
      ),
      builder: (context, items) {
        final size = items.fold<int>(0, (a, i) => a + i.size);
        return StatRow([
          Metric('${items.length}', arr.kind.plural),
          if (missing != null) Metric('$missing', 'Missing'),
          Metric(formatBytes(size), 'On disk'),
        ]);
      },
    );
  }
}

/// Every show or movie, filterable, with search and refresh per title.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key, required this.arr, required this.service});
  final ArrIntegration arr;
  final ServiceInstance service;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  String _filter = '';
  bool _missingOnly = false;

  @override
  Widget build(BuildContext context) {
    final arr = widget.arr;
    final v = ref.watch(arr.libraryData(widget.service.id));
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.service.name} · ${arr.kind.plural}'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(LabSpace.s4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('libraryFilter'),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Filter',
                    ),
                    onChanged: (t) => setState(() => _filter = t.toLowerCase()),
                  ),
                ),
                const SizedBox(width: LabSpace.s3),
                FilterChip(
                  label: const Text('Missing'),
                  selected: _missingOnly,
                  onSelected: (v) => setState(() => _missingOnly = v),
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (v) {
              AsyncValue(:final value?) => _list(value),
              AsyncValue(:final error?) => Padding(
                padding: const EdgeInsets.all(LabSpace.s4),
                child: ErrorText(error),
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }

  Widget _list(List<LibraryItem> all) {
    final items =
        all
            .where(
              (i) =>
                  (_filter.isEmpty ||
                      i.title.toLowerCase().contains(_filter)) &&
                  (!_missingOnly || (i.monitored && !i.complete)),
            )
            .toList()
          ..sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
    if (items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(LabSpace.s4),
        child: EmptyNote('Nothing here.'),
      );
    }
    final arr = widget.arr;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: LabSpace.s4),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final it = items[i];
        final c = context.lab;
        return ItemRow(
          leading: Poster(it.posterUrl, width: 36),
          title: it.year == null ? it.title : '${it.title} (${it.year})',
          subtitle: [
            if (arr.kind == MediaKind.show)
              '${it.have}/${it.total} episodes'
            else if (arr.kind == MediaKind.artist)
              '${it.have}/${it.total} tracks'
            else
              it.have > 0 ? 'Downloaded' : 'Missing',
            if (it.size > 0) formatBytes(it.size),
            if (!it.monitored) 'Not monitored',
            ?it.network,
          ].join(' · '),
          below: arr.kind != MediaKind.movie && it.total > 0
              ? ThinProgress(
                  it.have / it.total,
                  color: it.complete ? c.ok : c.brand,
                )
              : null,
          trailing: PopupMenuButton<String>(
            tooltip: 'Actions',
            onSelected: (a) => _act(a, it),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'search', child: Text('Search for missing')),
              PopupMenuItem(value: 'refresh', child: Text('Refresh and scan')),
            ],
          ),
        );
      },
    );
  }

  Future<void> _act(String a, LibraryItem it) => runAction(
    context,
    ref,
    widget.service.id,
    (api) => a == 'search'
        ? widget.arr.searchItem(api, it.id)
        : widget.arr.refreshItem(api, it.id),
    done: a == 'search'
        ? 'Searching for ${it.title}'
        : 'Refreshing ${it.title}',
  );
}
