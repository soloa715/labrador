import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/arr/add_media.dart';
import '../integrations/arr/arr_integration.dart';
import '../integrations/integration.dart';
import '../integrations/registry.dart';
import '../integrations/ui.dart';
import '../model/service.dart';
import '../state/services.dart';
import 'service_editor.dart';
import 'shell.dart';

/// Media: one search across every Sonarr, Radarr and Jellyfin, what's
/// coming this week, and everything downloading.
class MediaScreen extends ConsumerStatefulWidget {
  const MediaScreen({super.key});

  @override
  ConsumerState<MediaScreen> createState() => _MediaScreenState();
}

class _SourceResults {
  _SourceResults(this.service, this.future);
  final ServiceInstance service;
  final Future<List<Object>> future;
}

class _MediaScreenState extends ConsumerState<MediaScreen> {
  final _q = TextEditingController();
  List<_SourceResults>? _results;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  List<(ServiceInstance, ArrIntegration)> _managers(
    List<ServiceInstance> all,
  ) => [
    for (final s in all)
      if (integrationFor(s.integrationId) case final ArrIntegration a) (s, a),
  ];

  void _search(List<ServiceInstance> services) {
    final term = _q.text.trim();
    if (term.isEmpty) {
      setState(() => _results = null);
      return;
    }
    // Cards scrolled out of view never listen to their future, so mark
    // failures as handled here; the card still shows them.
    Future<List<Object>> run(
      ServiceInstance s,
      Future<List<Object>> Function(dynamic api) f,
    ) => ref.read(serviceApiProvider(s.id).future).then(f)..ignore();

    setState(() {
      _results = [
        for (final s in services)
          if (integrationFor(s.integrationId) case final MediaLibrary lib)
            _SourceResults(s, run(s, (api) => lib.searchLibrary(api, term))),
        for (final (s, m) in _managers(services))
          _SourceResults(s, run(s, (api) => m.lookup(api, term))),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    final services = servicesOf(ref, {
      'sonarr',
      'radarr',
      'lidarr',
      'jellyfin',
      'emby',
      'plex',
    });
    final managers = _managers(services);
    return PageFrame(
      title: 'Media',
      children: [
        if (services.isEmpty)
          LabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('No media apps yet', style: context.labText.heading),
                const SizedBox(height: LabSpace.s2),
                Text(
                  'Add Sonarr, Radarr or Jellyfin to search for shows and movies, see what\'s airing and follow downloads here.',
                  style: context.labText.body.copyWith(
                    color: context.lab.inkMuted,
                  ),
                ),
                const SizedBox(height: LabSpace.s4),
                OutlinedButton.icon(
                  onPressed: () => openServiceEditor(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Add a service'),
                ),
              ],
            ),
          )
        else ...[
          TextField(
            key: const ValueKey('mediaSearch'),
            controller: _q,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: managers.isEmpty
                  ? 'Search your library'
                  : 'Search shows and movies',
              suffixIcon: _results == null
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _q.clear();
                        setState(() => _results = null);
                      },
                    ),
            ),
            onSubmitted: (_) => _search(services),
          ),
          const SizedBox(height: LabSpace.s4),
          if (_results != null)
            for (final r in _results!) _ResultsCard(results: r),
          if (_results == null) ...[
            _UpcomingAll(managers: managers),
            _QueueAll(managers: managers),
          ],
        ],
      ],
    );
  }
}

class _ResultsCard extends StatelessWidget {
  const _ResultsCard({required this.results});
  final _SourceResults results;

  @override
  Widget build(BuildContext context) {
    final s = results.service;
    final integration = integrationFor(s.integrationId);
    return FutureBuilder<List<Object>>(
      future: results.future,
      builder: (context, snap) => AsyncCard<List<Object>>(
        title: integration is MediaLibrary ? 'On ${s.name}' : s.name,
        value: snap.hasError
            ? AsyncValue.error(snap.error!, snap.stackTrace ?? StackTrace.empty)
            : snap.hasData
            ? AsyncValue.data(snap.data!)
            : const AsyncValue.loading(),
        builder: (context, hits) => hits.isEmpty
            ? const EmptyNote('No matches.')
            : Column(
                children: [
                  for (final h in hits.take(10))
                    switch (h) {
                      final MediaHit hit => HitRow(
                        hit: hit,
                        onAdd: () => showAddSheet(
                          context,
                          service: s,
                          manager: integration! as MediaManager,
                          hit: hit,
                        ),
                      ),
                      final LibraryHit l => ItemRow(
                        leading: Icon(
                          l.type == 'Show' ? Icons.tv : Icons.movie_outlined,
                          size: 18,
                          color: context.lab.inkMuted,
                        ),
                        title: l.year == null || l.title.contains('(${l.year})')
                            ? l.title
                            : '${l.title} (${l.year})',
                        subtitle: l.type,
                        trailing: const StatusPill(
                          Health.healthy,
                          label: 'Available',
                        ),
                      ),
                      _ => const SizedBox.shrink(),
                    },
                ],
              ),
      ),
    );
  }
}

/// Merges several per-service loads into one card value: data once all
/// have loaded (the failed ones are reported by name).
AsyncValue<(List<T>, List<String>)> _merge<T>(
  List<(String, AsyncValue<List<T>>)> parts,
) {
  if (parts.any((p) => p.$2.isLoading && !p.$2.hasValue)) {
    return const AsyncValue.loading();
  }
  final ok = <T>[];
  final failed = <String>[];
  for (final (name, v) in parts) {
    if (v.hasValue) {
      ok.addAll(v.requireValue);
    } else if (v.hasError) {
      failed.add('$name: ${describeError(v.error!)}');
    }
  }
  if (ok.isEmpty && failed.length == parts.length && failed.isNotEmpty) {
    return AsyncValue.error(failed.join('\n'), StackTrace.empty);
  }
  return AsyncValue.data((ok, failed));
}

class _UpcomingAll extends ConsumerWidget {
  const _UpcomingAll({required this.managers});
  final List<(ServiceInstance, ArrIntegration)> managers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (managers.isEmpty) return const SizedBox.shrink();
    final v = _merge<Upcoming>([
      for (final (s, m) in managers) (s.name, ref.watch(m.upcomingData(s.id))),
    ]);
    return AsyncCard<(List<Upcoming>, List<String>)>(
      key: const ValueKey('mediaUpcoming'),
      title: 'This week',
      value: v,
      builder: (context, d) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (d.$1.isEmpty)
            const EmptyNote('Nothing airing or releasing in the next 7 days.')
          else
            UpcomingList(items: d.$1),
          for (final f in d.$2) ErrorText(f),
        ],
      ),
    );
  }
}

class _QueueAll extends ConsumerWidget {
  const _QueueAll({required this.managers});
  final List<(ServiceInstance, ArrIntegration)> managers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (managers.isEmpty) return const SizedBox.shrink();
    final parts =
        <
          (
            String,
            AsyncValue<List<(ServiceInstance, ArrIntegration, QueueEntry)>>,
          )
        >[
          for (final (s, m) in managers)
            (
              s.name,
              ref
                  .watch(m.queueData(s.id))
                  .whenData((l) => [for (final q in l) (s, m, q)]),
            ),
        ];
    return AsyncCard<
      (List<(ServiceInstance, ArrIntegration, QueueEntry)>, List<String>)
    >(
      key: const ValueKey('mediaQueue'),
      title: 'Downloading',
      value: _merge<(ServiceInstance, ArrIntegration, QueueEntry)>(parts),
      builder: (context, d) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (d.$1.isEmpty) const EmptyNote('Nothing downloading.'),
          for (final (s, _, q) in d.$1)
            QueueRow(entry: q, source: managers.length > 1 ? s.name : null),
          for (final f in d.$2) ErrorText(f),
        ],
      ),
    );
  }
}
