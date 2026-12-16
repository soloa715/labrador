import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/ui.dart';
import '../model/lab_event.dart';
import '../state/events.dart';
import '../state/lab_server.dart';
import '../state/providers.dart';

IconData eventIcon(EventKind k) => switch (k) {
  EventKind.down => Icons.error_outline,
  EventKind.up => Icons.check_circle_outline,
  EventKind.imported => Icons.movie_outlined,
  EventKind.downloaded => Icons.download_done,
  EventKind.failed => Icons.cancel_outlined,
  EventKind.test => Icons.notifications_outlined,
};

/// Settings card: what this device hears from its Labrador server.
class NotificationsCard extends ConsumerWidget {
  const NotificationsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(configProvider.select((c) => c.server));
    if (link == null) return const SizedBox.shrink();
    final prefs = ref.watch(configProvider.select((c) => c.notify));
    final events = ref.watch(eventsProvider);
    final push = ref.watch(pushChannelProvider);
    final ctl = ref.read(eventsProvider.notifier);
    final t = context.labText;
    final c = context.lab;
    return LabCard(
      key: const ValueKey('notificationsCard'),
      title: 'Notifications',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${link.name} watches the shared services and tells this device when one goes down or comes back, '
            'a download finishes or fails, and new episodes and movies arrive.',
            style: t.caption,
          ),
          SwitchListTile(
            key: const ValueKey('notifyEnabled'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Show notifications on this device'),
            value: prefs.enabled,
            onChanged: ctl.setEnabled,
          ),
          if (prefs.enabled) ...[
            Wrap(
              spacing: LabSpace.s2,
              runSpacing: LabSpace.s2,
              children: [
                for (final k in EventKind.choosable)
                  FilterChip(
                    key: ValueKey('notifyKind-${k.name}'),
                    label: Text(k.label),
                    selected: prefs.kinds.contains(k),
                    onSelected: (on) => ctl.setKinds(
                      on ? {...prefs.kinds, k} : ({...prefs.kinds}..remove(k)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: LabSpace.s3),
            if (push.supported) const _WhileClosed(),
          ],
          if (events.error != null) ...[
            const SizedBox(height: LabSpace.s2),
            Text(
              'Can\'t reach ${link.name} for notifications right now: ${events.error}',
              style: t.caption.copyWith(color: c.warn),
            ),
          ],
          const SizedBox(height: LabSpace.s3),
          Text('Recent', style: t.label),
          if (events.recent.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: LabSpace.s2),
              child: Text(
                events.following
                    ? 'Nothing yet. ${link.name} checks every minute.'
                    : 'Loading…',
                style: t.caption,
              ),
            ),
          for (final e in events.recent.take(5)) EventRow(e),
          const SizedBox(height: LabSpace.s2),
          Wrap(
            spacing: LabSpace.s2,
            runSpacing: LabSpace.s2,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('notifyTest'),
                onPressed: () => _test(context, ref),
                icon: const Icon(Icons.notifications_active_outlined),
                label: const Text('Send a test'),
              ),
              if (events.recent.length > 5)
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const EventsScreen(),
                    ),
                  ),
                  child: const Text('All recent'),
                ),
              if (link.isAdmin)
                TextButton.icon(
                  key: const ValueKey('serverNotifiers'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const NotifiersScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.campaign_outlined),
                  label: const Text('ntfy, Gotify and webhooks'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _test(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final c = await ref.read(labServerProvider.notifier).client();
      final problems = await c!.testNotify();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            problems.isEmpty
                ? 'Test sent. It shows here in a few seconds.'
                : 'Test sent, but: ${problems.join('; ')}',
          ),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(describeError(e))));
    }
  }
}

/// Android: UnifiedPush through a distributor app such as ntfy.
class _WhileClosed extends ConsumerStatefulWidget {
  const _WhileClosed();

  @override
  ConsumerState<_WhileClosed> createState() => _WhileClosedState();
}

class _WhileClosedState extends ConsumerState<_WhileClosed> {
  bool _busy = false;
  String? _note;

  Future<void> _turnOn() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    final push = ref.read(pushChannelProvider);
    final ctl = ref.read(eventsProvider.notifier);
    try {
      final list = await push.distributors();
      String? pick;
      if (list.length > 1 && mounted) {
        pick = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Deliver through'),
            children: [
              for (final d in list)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, d),
                  child: Text(d),
                ),
            ],
          ),
        );
        if (pick == null) return;
      } else if (list.length == 1) {
        pick = list.first;
      }
      if (list.isEmpty || !await ctl.enablePush(pick)) {
        _note = 'Install a UnifiedPush app such as ntfy first, then try again.';
      }
    } catch (e) {
      _note = describeError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final on =
        ref.watch(configProvider.select((c) => c.notify.pushUrl)) != null;
    final t = context.labText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ItemRow(
          key: const ValueKey('notifyWhileClosed'),
          leading: Icon(
            on ? Icons.notifications_active : Icons.notifications_paused,
            size: 18,
          ),
          title: on
              ? 'Also while Labrador is closed'
              : 'Only while Labrador is open',
          subtitle: on
              ? 'Delivered through your UnifiedPush app, end-to-end encrypted.'
              : 'Get them while it\'s closed through a UnifiedPush app such as ntfy, without Google.',
          trailing: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : on
              ? TextButton(
                  onPressed: () =>
                      ref.read(eventsProvider.notifier).disablePush(),
                  child: const Text('Turn off'),
                )
              : TextButton(
                  key: const ValueKey('notifyPushOn'),
                  onPressed: _turnOn,
                  child: const Text('Turn on'),
                ),
        ),
        if (_note != null) ...[
          Text(_note!, style: t.caption.copyWith(color: context.lab.warn)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => launchUrl(
                Uri.parse('https://unifiedpush.org/users/distributors/'),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Which app?'),
            ),
          ),
        ],
      ],
    );
  }
}

class EventRow extends StatelessWidget {
  const EventRow(this.e, {super.key});
  final LabEvent e;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    return ItemRow(
      key: ValueKey('event-${e.id}'),
      leading: Icon(
        eventIcon(e.kind),
        size: 18,
        color: switch (e.kind) {
          EventKind.down || EventKind.failed => c.down,
          EventKind.up => c.ok,
          _ => c.inkMuted,
        },
      ),
      title: e.title,
      subtitle: [
        '${formatDay(e.time)} ${formatTime(e.time)}',
        if (e.body.isNotEmpty) e.body,
      ].join(' · '),
    );
  }
}

class EventsScreen extends ConsumerWidget {
  const EventsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(eventsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Recent')),
      body: ListView(
        padding: const EdgeInsets.all(LabSpace.s4),
        children: [for (final e in events.recent) EventRow(e)],
      ),
    );
  }
}

/// Admins: server-wide targets every event also goes to.
class NotifiersScreen extends ConsumerStatefulWidget {
  const NotifiersScreen({super.key});

  @override
  ConsumerState<NotifiersScreen> createState() => _NotifiersScreenState();
}

class _NotifiersScreenState extends ConsumerState<NotifiersScreen> {
  List<LabNotifier>? _list;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await ref.read(labServerProvider.notifier).client();
      final list = await c!.notifiers();
      if (mounted) {
        setState(() {
          _list = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(List<LabNotifier> list) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final c = await ref.read(labServerProvider.notifier).client();
      await c!.setNotifiers(list);
      if (mounted) setState(() => _list = list);
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(describeError(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([int? i]) async {
    final list = _list ?? const <LabNotifier>[];
    final n = await showDialog<LabNotifier>(
      context: context,
      builder: (_) => _NotifierDialog(start: i == null ? null : list[i]),
    );
    if (n == null) return;
    await _save([
      for (var j = 0; j < list.length; j++) j == i ? n : list[j],
      if (i == null) n,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    final list = _list;
    return Scaffold(
      appBar: AppBar(title: const Text('ntfy, Gotify and webhooks')),
      floatingActionButton: list == null
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('addNotifier'),
              onPressed: _busy ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
      body: ListView(
        padding: const EdgeInsets.all(LabSpace.s4),
        children: [
          Text(
            'Every event also goes to these, for everyone in the household: an ntfy topic, a Gotify app, '
            'or any webhook (Home Assistant, Discord through a bridge, your own script) as JSON.',
            style: t.caption,
          ),
          const SizedBox(height: LabSpace.s3),
          if (_error != null) ErrorText(_error!),
          if (list == null && _error == null)
            const Center(child: CircularProgressIndicator()),
          if (list != null && list.isEmpty) Text('None yet.', style: t.body),
          for (final (i, n) in (list ?? const <LabNotifier>[]).indexed)
            ItemRow(
              key: ValueKey('notifier-$i'),
              leading: const Icon(Icons.campaign_outlined, size: 18),
              title: LabNotifier.types[n.type] ?? n.type,
              subtitle: [
                n.url,
                n.kinds.isEmpty
                    ? 'Everything'
                    : n.kinds.map((k) => k.label).join(', '),
              ].join(' · '),
              onTap: () => _edit(i),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _save([...list!]..removeAt(i)),
              ),
            ),
        ],
      ),
    );
  }
}

class _NotifierDialog extends StatefulWidget {
  const _NotifierDialog({this.start});
  final LabNotifier? start;

  @override
  State<_NotifierDialog> createState() => _NotifierDialogState();
}

class _NotifierDialogState extends State<_NotifierDialog> {
  late String _type = widget.start?.type ?? 'ntfy';
  late final _url = TextEditingController(text: widget.start?.url);
  late final _token = TextEditingController(text: widget.start?.token);
  late Set<EventKind> _kinds = {...?widget.start?.kinds};
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  void _done() {
    final u = Uri.tryParse(_url.text.trim());
    if (u == null ||
        !u.hasScheme ||
        !u.scheme.startsWith('http') ||
        u.host.isEmpty) {
      setState(() => _error = 'Enter an http or https address.');
      return;
    }
    Navigator.pop(
      context,
      LabNotifier(
        type: _type,
        url: _url.text.trim(),
        token: _token.text.trim(),
        kinds: _kinds,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.start == null ? 'Add a target' : 'Edit target'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('notifierType'),
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Kind'),
                items: [
                  for (final e in LabNotifier.types.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _type = v ?? _type),
              ),
              TextField(
                key: const ValueKey('notifierUrl'),
                controller: _url,
                decoration: InputDecoration(
                  labelText: switch (_type) {
                    'ntfy' => 'Topic address',
                    'gotify' => 'Gotify server',
                    _ => 'Webhook address',
                  },
                  hintText: switch (_type) {
                    'ntfy' => 'https://ntfy.sh/my-homelab-alerts',
                    'gotify' => 'https://gotify.example.com',
                    _ => 'https://example.com/hook',
                  },
                  errorText: _error,
                ),
              ),
              TextField(
                key: const ValueKey('notifierToken'),
                controller: _token,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: switch (_type) {
                    'gotify' => 'App token',
                    'ntfy' => 'Access token (optional)',
                    _ => 'Bearer token (optional)',
                  },
                ),
              ),
              const SizedBox(height: LabSpace.s3),
              Text('Send', style: context.labText.label),
              const SizedBox(height: LabSpace.s2),
              Wrap(
                spacing: LabSpace.s2,
                runSpacing: LabSpace.s2,
                children: [
                  for (final k in EventKind.choosable)
                    FilterChip(
                      label: Text(k.label),
                      selected: _kinds.isEmpty || _kinds.contains(k),
                      onSelected: (on) => setState(() {
                        final all = _kinds.isEmpty
                            ? {...EventKind.choosable}
                            : {..._kinds};
                        on ? all.add(k) : all.remove(k);
                        if (all.isEmpty) return; // at least one
                        _kinds = all.length == EventKind.choosable.length
                            ? {}
                            : all;
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('notifierSave'),
          onPressed: _done,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
