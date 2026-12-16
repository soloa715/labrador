import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/catalog.dart';
import '../integrations/ui.dart';
import '../server/lab_server.dart';
import '../state/lab_server.dart';
import '../state/providers.dart';

/// Settings card: join a Labrador server, or manage the one joined.
class LabServerCard extends ConsumerWidget {
  const LabServerCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(configProvider.select((c) => c.server));
    final status = ref.watch(labServerProvider);
    final t = context.labText;
    final c = context.lab;
    if (link == null) {
      return LabCard(
        key: const ValueKey('labServerCard'),
        title: 'Labrador server',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A Labrador server keeps your services and their keys in one place at home. '
              'Set it up once, then everyone in the household joins with an invite code and gets every app, '
              'without seeing the keys.',
              style: t.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: LabSpace.s3),
            Wrap(
              spacing: LabSpace.s2,
              runSpacing: LabSpace.s2,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('joinServer'),
                  onPressed: () => showJoinServer(context),
                  icon: const Icon(Icons.group_add_outlined),
                  label: const Text('Join or set up a server'),
                ),
                TextButton.icon(
                  key: const ValueKey('agentSetup'),
                  onPressed: () => showAgentSetup(context),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('Set up with an AI agent'),
                ),
              ],
            ),
          ],
        ),
      );
    }
    final shared =
        status.onServer ??
        ref.watch(
          configProvider.select(
            (cfg) => cfg.services.where((s) => s.shared).length,
          ),
        );
    return LabCard(
      key: const ValueKey('labServerCard'),
      title: 'Labrador server',
      accent: status.error == null ? null : c.warn,
      trailing: IconButton(
        key: const ValueKey('serverSync'),
        tooltip: 'Sync now',
        icon: status.syncing
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.sync),
        onPressed: status.syncing
            ? null
            : () => ref.read(labServerProvider.notifier).sync(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(link.name, style: t.heading),
          const SizedBox(height: LabSpace.s1),
          Text(
            '${link.url} · ${_roleWord(link.role)} · $shared shared '
            '${shared == 1 ? 'service' : 'services'}',
            style: t.caption,
          ),
          if (status.error != null) ...[
            const SizedBox(height: LabSpace.s2),
            Text(status.error!, style: t.caption.copyWith(color: c.warn)),
          ],
          const SizedBox(height: LabSpace.s3),
          Wrap(
            spacing: LabSpace.s2,
            runSpacing: LabSpace.s2,
            children: [
              if (link.isAdmin) ...[
                FilledButton.icon(
                  key: const ValueKey('shareServices'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ShareServicesScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.ios_share),
                  label: const Text('Share services'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('inviteMember'),
                  onPressed: () => showInvite(context, ref),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Invite someone'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('serverMembers'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ServerMembersScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.group_outlined),
                  label: const Text('Members'),
                ),
              ],
              TextButton(
                key: const ValueKey('leaveServer'),
                onPressed: () async {
                  final ok = await confirm(
                    context,
                    title: 'Leave ${link.name}?',
                    body: 'The services it shares disappear from this device. You can join again with a new invite.',
                    action: 'Leave',
                  );
                  if (ok) await ref.read(labServerProvider.notifier).leave();
                },
                child: const Text('Leave server'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _roleWord(String role) => switch (role) {
  'admin' => 'Admin',
  'viewer' => 'View only',
  _ => 'Member',
};

/// Asks for the server's address and a code, then joins (or claims it).
Future<bool> showJoinServer(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => const _JoinDialog(),
  );
  return ok ?? false;
}

class _JoinDialog extends ConsumerStatefulWidget {
  const _JoinDialog();

  @override
  ConsumerState<_JoinDialog> createState() => _JoinDialogState();
}

class _JoinDialogState extends ConsumerState<_JoinDialog> {
  final _url = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_url.text.trim().isEmpty || _code.text.trim().isEmpty) {
      setState(() => _error = 'Enter the server address and the code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final link = await ref
          .read(labServerProvider.notifier)
          .connect(_url.text, _code.text);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Joined ${link.name}')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    return AlertDialog(
      title: const Text('Join a Labrador server'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('serverUrl'),
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Server address',
                hintText: 'http://labrador:8470',
              ),
            ),
            const SizedBox(height: LabSpace.s3),
            TextField(
              key: const ValueKey('serverCode'),
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Invite code',
                hintText: 'XXXX-XXXX-XXXX',
              ),
              onSubmitted: (_) => _join(),
            ),
            const SizedBox(height: LabSpace.s2),
            Text(
              'Setting up a new server? Use the setup code from its log instead; you become its admin.',
              style: t.caption,
            ),
            if (_error != null) ...[
              const SizedBox(height: LabSpace.s3),
              ErrorText(_error!),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('serverJoin'),
          onPressed: _busy ? null : _join,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Join'),
        ),
      ],
    );
  }
}

/// Admin: pick which of this device's services everyone gets.
class ShareServicesScreen extends ConsumerStatefulWidget {
  const ShareServicesScreen({super.key});

  @override
  ConsumerState<ShareServicesScreen> createState() =>
      _ShareServicesScreenState();
}

class _ShareServicesScreenState extends ConsumerState<ShareServicesScreen> {
  Set<String>? _picked;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final cfg = ref.watch(configProvider);
    final own = [
      for (final s in cfg.services)
        if (!s.shared) s,
    ];
    // Start from what the server has now (or everything, the first time).
    final onServer = {
      for (final s in cfg.services)
        if (s.shared) s.id,
    };
    final sharedBefore = {
      for (final s in own)
        if (onServer.contains(s.id)) s.id,
    };
    final picked = _picked ??= sharedBefore.isEmpty
        ? {for (final s in own) s.id}
        : sharedBefore;
    final t = context.labText;
    return Scaffold(
      appBar: AppBar(title: const Text('Share services')),
      body: ListView(
        padding: const EdgeInsets.all(LabSpace.s4),
        children: [
          Text(
            'Everyone on ${cfg.server?.name ?? 'the server'} gets the services you tick, ready to use. '
            'Their keys go to the server only; members\' devices never see them.',
            style: t.body.copyWith(color: context.lab.inkMuted),
          ),
          const SizedBox(height: LabSpace.s4),
          if (own.isEmpty)
            const EmptyNote(
              'Add services on this device first, then share them.',
            )
          else
            for (final s in own)
              CheckboxListTile(
                key: ValueKey('share-${s.id}'),
                value: picked.contains(s.id),
                onChanged: (v) => setState(() {
                  v == true ? picked.add(s.id) : picked.remove(s.id);
                }),
                title: Text(s.name),
                subtitle: Text(
                  [
                    manifestFor(s.integrationId).name,
                    s.addresses.firstOrNull?.url ?? '',
                  ].join(' · '),
                ),
                contentPadding: EdgeInsets.zero,
              ),
          const SizedBox(height: LabSpace.s4),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              key: const ValueKey('shareSave'),
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      final messenger = ScaffoldMessenger.maybeOf(context);
                      final nav = Navigator.of(context);
                      try {
                        await ref.read(labServerProvider.notifier).share([
                          for (final s in own)
                            if (picked.contains(s.id)) s,
                        ]);
                        messenger?.showSnackBar(
                          SnackBar(
                            content: Text(
                              'Shared ${picked.length} ${picked.length == 1 ? 'service' : 'services'}',
                            ),
                          ),
                        );
                        nav.pop();
                      } catch (e) {
                        messenger?.showSnackBar(
                          SnackBar(content: Text(describeError(e))),
                        );
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              child: Text(_busy ? 'Sharing…' : 'Share'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Admin: makes an invite code and shows it to pass on.
Future<void> showInvite(BuildContext context, WidgetRef ref) async {
  final role = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('What can they do?'),
      children: [
        for (final (r, what) in const [
          ('member', 'Use and control every shared app'),
          ('viewer', 'Look only: no starting, stopping or changing'),
          ('admin', 'Everything, including sharing and inviting'),
        ])
          SimpleDialogOption(
            key: ValueKey('inviteRole-$r'),
            onPressed: () => Navigator.pop(ctx, r),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_roleWord(r)),
              subtitle: Text(what),
            ),
          ),
      ],
    ),
  );
  if (role == null || !context.mounted) return;
  final link = ref.read(configProvider).server!;
  try {
    final c = (await ref.read(labServerProvider.notifier).client())!;
    final inv = await c.createInvite(role: role);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Invite code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              inv.code!,
              key: const ValueKey('inviteCode'),
              style: ctx.labText.metric,
            ),
            const SizedBox(height: LabSpace.s3),
            Text(
              'In Labrador, they open Settings, Join or set up a server, and enter '
              '${link.url} and this code. It works once and expires ${formatDay(inv.expires)}.',
              style: ctx.labText.body,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(
              ClipboardData(
                text: 'Labrador server: ${link.url}\nInvite code: ${inv.code}',
              ),
            ),
            child: const Text('Copy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(describeError(e))));
    }
  }
}

/// Admin: who joined, their role, and removing them.
class ServerMembersScreen extends ConsumerStatefulWidget {
  const ServerMembersScreen({super.key});

  @override
  ConsumerState<ServerMembersScreen> createState() =>
      _ServerMembersScreenState();
}

class _ServerMembersScreenState extends ConsumerState<ServerMembersScreen> {
  late Future<(List<ServerMember>, List<ServerInvite>)> _data = _load();

  Future<(List<ServerMember>, List<ServerInvite>)> _load() async {
    final c = (await ref.read(labServerProvider.notifier).client())!;
    return (await c.members(), await c.invites());
  }

  Future<void> _do(Future<void> Function(LabServerClient c) f) async {
    try {
      await f((await ref.read(labServerProvider.notifier).client())!);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    }
    if (mounted) setState(() => _data = _load());
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(configProvider.select((c) => c.server?.memberId));
    return Scaffold(
      appBar: AppBar(title: const Text('Members')),
      body: FutureBuilder(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) {
            return Padding(
              padding: const EdgeInsets.all(LabSpace.s4),
              child: ErrorText(snap.error!),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final (members, invites) = snap.data!;
          return ListView(
            padding: const EdgeInsets.all(LabSpace.s4),
            children: [
              for (final m in members)
                ItemRow(
                  key: ValueKey('member-${m.id}'),
                  leading: const Icon(Icons.devices_outlined, size: 18),
                  title: m.id == me ? '${m.name} (this device)' : m.name,
                  subtitle: [
                    _roleWord(m.role),
                    if (m.lastSeen != null) 'seen ${formatDay(m.lastSeen!)}',
                  ].join(' · '),
                  trailing: m.id == me
                      ? null
                      : PopupMenuButton<String>(
                          key: ValueKey('memberMenu-${m.id}'),
                          onSelected: (v) async {
                            if (v == 'remove') {
                              final ok = await confirm(
                                context,
                                title: 'Remove ${m.name}?',
                                body: 'That device loses every shared service at once. They can join again only with a new invite.',
                                action: 'Remove',
                              );
                              if (ok) await _do((c) => c.removeMember(m.id));
                            } else {
                              await _do((c) => c.setRole(m.id, v));
                            }
                          },
                          itemBuilder: (_) => [
                            for (final r in const ['admin', 'member', 'viewer'])
                              if (r != m.role)
                                PopupMenuItem(
                                  value: r,
                                  child: Text(
                                    'Make ${_roleWord(r).toLowerCase()}',
                                  ),
                                ),
                            PopupMenuItem(
                              key: ValueKey('memberRemove-${m.id}'),
                              value: 'remove',
                              child: const Text('Remove'),
                            ),
                          ],
                        ),
                ),
              if (invites.isNotEmpty) ...[
                const SizedBox(height: LabSpace.s4),
                Text('Open invites', style: context.labText.heading),
                for (final i in invites)
                  ItemRow(
                    title: '${_roleWord(i.role)} invite',
                    subtitle: 'Expires ${formatDay(i.expires)}',
                    trailing: TextButton(
                      onPressed: () => _do((c) => c.revokeInvite(i.id)),
                      child: const Text('Cancel'),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The prompt that has a coding agent (Claude Code, Codex, Antigravity…)
/// install, claim and fill a Labrador server. Same text as
/// docs/agent-setup-prompt.md.
Future<String> agentSetupPrompt() =>
    rootBundle.loadString('assets/agent-setup-prompt.md');

Future<void> showAgentSetup(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) {
    final t = context.labText;
    return AlertDialog(
      title: const Text('Set up a server with an AI agent'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Text(
          'Open Claude Code, Codex, Antigravity or any coding agent on the machine that runs your apps '
          '(over SSH is fine), and paste this prompt. The agent installs the Labrador server, finds your apps '
          'and their API keys, shares them, and gives you an admin invite code to join with here.\n\n'
          'It asks before anything it can’t undo and for keys only you can get. Your keys go to the server on '
          'your machine, not to Labrador.',
          style: t.body,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton.icon(
          key: const ValueKey('copyAgentPrompt'),
          icon: const Icon(Icons.copy),
          label: const Text('Copy prompt'),
          onPressed: () async {
            await Clipboard.setData(
              ClipboardData(text: await agentSetupPrompt()),
            );
            if (context.mounted) {
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Prompt copied. Paste it into your agent.'),
                ),
              );
            }
          },
        ),
      ],
    );
  },
);
