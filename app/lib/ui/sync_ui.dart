import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/ui.dart';
import '../state/providers.dart';
import '../state/sync.dart';
import '../sync/sync.dart' show SyncKey;

/// Settings card: sync this device's own services between the person's
/// devices, encrypted with a passphrase the server never sees.
class SyncCard extends ConsumerWidget {
  const SyncCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(configProvider.select((c) => c.server));
    if (link == null) return const SizedBox.shrink();
    final prefs = ref.watch(configProvider.select((c) => c.sync));
    final status = ref.watch(syncProvider);
    final ctl = ref.read(syncProvider.notifier);
    final t = context.labText;
    final c = context.lab;
    return LabCard(
      key: const ValueKey('syncCard'),
      title: 'Sync between your devices',
      accent: status.error == null ? null : c.warn,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            prefs.on
                ? 'Services you added yourself, their keys and your Wake-on-LAN devices sync through ${link.name}, '
                      'encrypted with your passphrase. ${link.name} only keeps the locked copy.'
                : 'Add a service once and have it on your phone and your computer. Your own services, their keys and your '
                      'Wake-on-LAN devices are locked with a passphrase on this device and kept on ${link.name}, which can\'t open them.',
            style: t.caption,
          ),
          const SizedBox(height: LabSpace.s2),
          if (prefs.on && prefs.updated != null)
            Text(
              'Last synced ${formatDay(prefs.updated!.toLocal())} ${formatTime(prefs.updated!.toLocal())}',
              style: t.caption,
            ),
          if (status.message != null)
            Text(
              status.message!,
              key: const ValueKey('syncMessage'),
              style: t.body,
            ),
          if (status.error != null)
            Text(
              status.error!,
              key: const ValueKey('syncError'),
              style: t.caption.copyWith(color: c.warn),
            ),
          const SizedBox(height: LabSpace.s2),
          Wrap(
            spacing: LabSpace.s2,
            runSpacing: LabSpace.s2,
            children: [
              if (!prefs.on)
                FilledButton.icon(
                  key: const ValueKey('syncOn'),
                  onPressed: status.busy
                      ? null
                      : () async {
                          final p = await _askPassphrase(context);
                          if (p != null) await ctl.turnOn(p);
                        },
                  icon: const Icon(Icons.lock_outline),
                  label: const Text('Turn on'),
                )
              else ...[
                FilledButton.icon(
                  key: const ValueKey('syncNow'),
                  onPressed: status.busy ? null : ctl.syncNow,
                  icon: status.busy
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  label: const Text('Sync now'),
                ),
                TextButton(
                  key: const ValueKey('syncOff'),
                  onPressed: status.busy
                      ? null
                      : () async {
                          final ok = await confirm(
                            context,
                            title: 'Stop syncing this device?',
                            body:
                                'Everything stays on this device. Your other devices keep syncing with the copy on ${link.name}.',
                            action: 'Stop',
                          );
                          if (ok) await ctl.turnOff();
                        },
                  child: const Text('Turn off'),
                ),
              ],
              if (status.busy && !prefs.on)
                const Padding(
                  padding: EdgeInsets.all(LabSpace.s2),
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<String?> _askPassphrase(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => const _PassphraseDialog(),
);

class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog();

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _done() {
    final p = _a.text.trim();
    if (p.length < SyncKey.minLength) {
      setState(
        () => _error =
            'At least ${SyncKey.minLength} characters. A few words work well.',
      );
    } else if (_b.text.trim() != p) {
      setState(() => _error = 'The two don\'t match.');
    } else {
      Navigator.pop(context, p);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Choose a sync passphrase'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Use the same passphrase on each of your devices. Nobody can recover it, the Labrador server included, '
            'so keep it in your password manager. If you have synced before, enter that one.',
            style: context.labText.caption,
          ),
          TextField(
            key: const ValueKey('syncPassphrase'),
            controller: _a,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Passphrase'),
          ),
          TextField(
            key: const ValueKey('syncPassphrase2'),
            controller: _b,
            obscureText: true,
            decoration: InputDecoration(labelText: 'Again', errorText: _error),
            onSubmitted: (_) => _done(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('syncPassphraseOk'),
        onPressed: _done,
        child: const Text('Turn on sync'),
      ),
    ],
  );
}
