import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../integration.dart';
import '../ui.dart';

Future<void> openAddMedia(
  BuildContext context, {
  required ServiceInstance service,
  required MediaManager manager,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => AddMediaScreen(service: service, manager: manager),
  ),
);

/// Search one Sonarr or Radarr for a title and add it.
class AddMediaScreen extends ConsumerStatefulWidget {
  const AddMediaScreen({
    super.key,
    required this.service,
    required this.manager,
  });
  final ServiceInstance service;
  final MediaManager manager;

  @override
  ConsumerState<AddMediaScreen> createState() => _AddMediaScreenState();
}

class _AddMediaScreenState extends ConsumerState<AddMediaScreen> {
  final _q = TextEditingController();
  Future<List<MediaHit>>? _results;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _search() {
    final term = _q.text.trim();
    if (term.isEmpty) return;
    setState(() {
      _results =
          ref
              .read(serviceApiProvider(widget.service.id).future)
              .then((api) => widget.manager.lookup(api, term))
            ..ignore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.manager.kind;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Add ${kind.label.toLowerCase()} to ${widget.service.name}',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(LabSpace.s4),
        children: [
          TextField(
            key: const ValueKey('addSearch'),
            controller: _q,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: switch (kind) {
                MediaKind.show => 'Show name or tvdb:12345',
                MediaKind.artist => 'Artist name or lidarr:<MusicBrainz id>',
                MediaKind.movie => 'Movie name or tmdb:12345',
              },
            ),
            onSubmitted: (_) => _search(),
          ),
          const SizedBox(height: LabSpace.s4),
          if (_results != null)
            FutureBuilder<List<MediaHit>>(
              future: _results,
              builder: (context, snap) {
                if (snap.hasError) return ErrorText(snap.error!);
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final hits = snap.data!;
                if (hits.isEmpty) return const EmptyNote('No matches.');
                return Column(
                  children: [
                    for (final h in hits)
                      HitRow(
                        hit: h,
                        onAdd: () => showAddSheet(
                          context,
                          service: widget.service,
                          manager: widget.manager,
                          hit: h,
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

/// One lookup result: poster, title, overview, and Add or "In library".
class HitRow extends StatelessWidget {
  const HitRow({super.key, required this.hit, this.onAdd, this.source});
  final MediaHit hit;
  final VoidCallback? onAdd;

  /// The service it would go to, on the Media tab.
  final String? source;

  @override
  Widget build(BuildContext context) {
    return ItemRow(
      leading: Poster(hit.posterUrl),
      title: hit.year == null ? hit.title : '${hit.title} (${hit.year})',
      subtitle: [
        [hit.kind.label, ?hit.network, ?source].join(' · '),
        if (hit.overview != null) hit.overview!,
      ].join('\n'),
      trailing: hit.inLibrary
          ? const StatusPill(Health.healthy, label: 'In library')
          : FilledButton(
              key: ValueKey('addHit-${hit.title}'),
              onPressed: onAdd,
              child: const Text('Add'),
            ),
    );
  }
}

/// Asks for quality profile, folder and whether to search now, then adds.
Future<void> showAddSheet(
  BuildContext context, {
  required ServiceInstance service,
  required MediaManager manager,
  required MediaHit hit,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _AddSheet(service: service, manager: manager, hit: hit),
);

class _AddSheet extends ConsumerStatefulWidget {
  const _AddSheet({
    required this.service,
    required this.manager,
    required this.hit,
  });
  final ServiceInstance service;
  final MediaManager manager;
  final MediaHit hit;

  @override
  ConsumerState<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends ConsumerState<_AddSheet> {
  late final Future<AddChoices> _choices;
  int? _profile;
  String? _folder;
  bool _monitored = true;
  bool _searchNow = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _choices = ref
        .read(serviceApiProvider(widget.service.id).future)
        .then(widget.manager.addChoices)
        .then((c) {
          if (mounted) {
            setState(() {
              _profile = c.profiles.firstOrNull?.id as int?;
              _folder = c.folders.firstOrNull?.id as String?;
            });
          }
          return c;
        });
  }

  Future<void> _add() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = await ref.read(serviceApiProvider(widget.service.id).future);
      await widget.manager.add(
        api,
        widget.hit,
        AddRequest(
          profileId: _profile!,
          rootFolder: _folder!,
          monitored: _monitored,
          searchNow: _searchNow,
        ),
      );
      ref.read(refreshProvider(widget.service.id).notifier).bump();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Added ${widget.hit.title} to ${widget.service.name}'
            '${_searchNow ? ' and started searching' : ''}',
          ),
        ),
      );
    } catch (e) {
      setState(() {
        _busy = false;
        _error = describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    final hit = widget.hit;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        LabSpace.s4,
        0,
        LabSpace.s4,
        LabSpace.s4 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: FutureBuilder<AddChoices>(
        future: _choices,
        builder: (context, snap) {
          if (snap.hasError) return ErrorText(snap.error!);
          if (!snap.hasData) {
            return const Padding(
              padding: EdgeInsets.all(LabSpace.s6),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final c = snap.data!;
          if (c.folders.isEmpty) {
            return Padding(
              padding: const EdgeInsets.only(bottom: LabSpace.s4),
              child: ErrorText(
                '${widget.service.name} has no root folder yet. Add one under Settings > Media Management first.',
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                hit.year == null ? hit.title : '${hit.title} (${hit.year})',
                style: t.heading,
              ),
              const SizedBox(height: LabSpace.s4),
              DropdownButtonFormField<int>(
                key: const ValueKey('addProfile'),
                initialValue: _profile,
                decoration: const InputDecoration(labelText: 'Quality profile'),
                items: [
                  for (final p in c.profiles)
                    DropdownMenuItem(value: p.id as int, child: Text(p.name)),
                ],
                onChanged: (v) => setState(() => _profile = v),
              ),
              const SizedBox(height: LabSpace.s3),
              DropdownButtonFormField<String>(
                key: const ValueKey('addFolder'),
                initialValue: _folder,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Root folder'),
                items: [
                  for (final f in c.folders)
                    DropdownMenuItem(
                      value: f.id as String,
                      child: Text(
                        f.detail == null ? f.name : '${f.name}  (${f.detail})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _folder = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Monitor'),
                value: _monitored,
                onChanged: (v) => setState(() => _monitored = v),
              ),
              SwitchListTile(
                key: const ValueKey('addSearchNow'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Start searching now'),
                value: _searchNow,
                onChanged: (v) => setState(() => _searchNow = v),
              ),
              if (_error != null) ...[
                ErrorText(_error!),
                const SizedBox(height: LabSpace.s3),
              ],
              FilledButton(
                key: const ValueKey('addConfirm'),
                onPressed: _busy || _profile == null || _folder == null
                    ? null
                    : _add,
                child: Text(_busy ? 'Adding…' : 'Add'),
              ),
            ],
          );
        },
      ),
    );
  }
}
