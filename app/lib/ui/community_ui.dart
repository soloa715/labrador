import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../community/community.dart';
import '../design/theme.dart';

Future<void> openCommunity(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const CommunityScreen()));

/// Apps other people described in a JSON file, from the community
/// catalogue in the Labrador repository. Adding one downloads its file.
class CommunityScreen extends ConsumerStatefulWidget {
  const CommunityScreen({super.key});

  @override
  ConsumerState<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends ConsumerState<CommunityScreen> {
  String _filter = '';
  final _busy = <String>{};
  final _added = <String>{};

  Future<void> _add(CommunityEntry e) async {
    setState(() => _busy.add(e.id));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(communityCatalogProvider).install(e);
      _added.add(e.id);
      messenger.showSnackBar(
        SnackBar(
          content: Text('${e.name} added. Find it under Add a service.'),
        ),
      );
    } catch (err) {
      messenger.showSnackBar(
        SnackBar(content: Text('Couldn’t add ${e.name}: $err')),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(e.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(communityIndexProvider);
    final t = context.labText;
    final c = context.lab;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Community apps'),
        actions: [
          IconButton(
            tooltip: 'Describe an app',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => launchUrl(
              Uri.parse(
                'https://github.com/soloa715/labrador/blob/main/docs/integrations.md',
              ),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(LabSpace.s4),
        children: [
          Text(
            'Apps people described in a small file. They show status, '
            'numbers and buttons, and open the app’s web page. Files come '
            'from the Labrador repository and are checked before they’re '
            'added.',
            style: t.caption,
          ),
          const SizedBox(height: LabSpace.s3),
          TextField(
            key: const ValueKey('communitySearch'),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search community apps',
            ),
            onChanged: (v) => setState(() => _filter = v.toLowerCase()),
          ),
          const SizedBox(height: LabSpace.s3),
          ...switch (index) {
            AsyncData(:final value) => [
              for (final e in value)
                if (_filter.isEmpty ||
                    e.name.toLowerCase().contains(_filter) ||
                    e.description.toLowerCase().contains(_filter))
                  ListTile(
                    key: ValueKey('community-${e.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(e.name),
                    subtitle: Text(
                      e.description.isEmpty ? e.category : e.description,
                    ),
                    trailing: _added.contains(e.id) || CommunityCatalog.added(e)
                        ? Text('Added', style: t.caption.copyWith(color: c.ok))
                        : _busy.contains(e.id)
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : OutlinedButton(
                            key: ValueKey('communityAdd-${e.id}'),
                            onPressed: () => _add(e),
                            child: const Text('Add'),
                          ),
                  ),
            ],
            AsyncError(:final error) => [
              Text('Couldn’t load the catalogue: $error', style: t.body),
              const SizedBox(height: LabSpace.s2),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: () => ref.invalidate(communityIndexProvider),
                  child: const Text('Try again'),
                ),
              ),
            ],
            _ => [const Center(child: CircularProgressIndicator())],
          },
        ],
      ),
    );
  }
}
