import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:labrador_core/labrador_core.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../state/providers.dart';
import 'connect_forms.dart';
import 'network_tools.dart';
import 'shell.dart';

/// Network: the built-in tailnet node and WireGuard tunnel, their peers and
/// paths. Tailnet blue lives here.
class NetworkScreen extends ConsumerWidget {
  const NetworkScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final net = ref.watch(networkProvider);
    final cfg = ref.watch(configProvider.select((c) => c.connection));
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final tailnet = _TailnetCard(
      net: net,
      headscale: cfg.controlUrl != null,
      controlUrl: cfg.controlUrl,
    );
    final wg = _WireGuardCard(net: net);
    return PageFrame(
      title: 'Network',
      subtitle: Text(
        'How Labrador reaches your lab, ad blocking for the whole network, and waking sleeping machines. Addresses on your home network and public URLs need no tunnel.',
        style: context.labText.body.copyWith(color: context.lab.inkMuted),
      ),
      children: [
        if (wide) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: tailnet),
              const SizedBox(width: LabSpace.s4),
              Expanded(child: wg),
            ],
          ),
          const SizedBox(height: LabSpace.s4),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: DnsBlockingCard()),
              SizedBox(width: LabSpace.s4),
              Expanded(child: WakeOnLanCard()),
            ],
          ),
        ] else ...[
          tailnet,
          const SizedBox(height: LabSpace.s4),
          wg,
          const SizedBox(height: LabSpace.s4),
          const DnsBlockingCard(),
          const SizedBox(height: LabSpace.s4),
          const WakeOnLanCard(),
        ],
      ],
    );
  }
}

class _TailnetCard extends ConsumerWidget {
  const _TailnetCard({
    required this.net,
    required this.headscale,
    this.controlUrl,
  });
  final NetState net;
  final bool headscale;
  final String? controlUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = net.tailnet;
    final c = context.lab;
    final text = context.labText;
    if (t == null) {
      return LabCard(title: 'Tailnet', child: _ConnectChooser());
    }
    return LabCard(
      title: 'Tailnet',
      trailing: TailnetChip(
        label: t.running ? 'Connected' : t.state,
        connected: t.running,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            controlUrl == null ? 'Tailscale' : 'Headscale · $controlUrl',
            style: text.caption,
          ),
          if (t.self != null) ...[
            const SizedBox(height: LabSpace.s2),
            Text(
              'This device: ${t.self!.name}  ${t.self!.ips.join('  ')}',
              style: text.mono.copyWith(color: c.tailnet),
            ),
          ],
          if (t.needsLogin) ...[
            const SizedBox(height: LabSpace.s3),
            TailnetForm(headscale: headscale),
          ],
          if (t.peers.isNotEmpty) ...[
            const SizedBox(height: LabSpace.s3),
            const Divider(),
            for (final p in t.peers) _PeerRow(peer: p),
          ],
          const SizedBox(height: LabSpace.s3),
          Wrap(
            spacing: LabSpace.s3,
            runSpacing: LabSpace.s2,
            children: [
              OutlinedButton(
                onPressed: net.busy
                    ? null
                    : () => ref.read(networkProvider.notifier).tailnetDown(),
                child: const Text('Disconnect'),
              ),
              DangerButton(
                onPressed: net.busy
                    ? null
                    : () async {
                        final ok = await confirm(
                          context,
                          title: 'Log out of the tailnet?',
                          body: 'This device leaves the tailnet and forgets its keys. You’ll need to sign in again.',
                          action: 'Log out',
                        );
                        if (ok) {
                          await ref
                              .read(networkProvider.notifier)
                              .tailnetDown(logout: true);
                        }
                      },
                child: const Text('Log out'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConnectChooser extends StatefulWidget {
  @override
  State<_ConnectChooser> createState() => _ConnectChooserState();
}

class _ConnectChooserState extends State<_ConnectChooser> {
  bool _headscale = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Not connected. Join with the built-in node: no Tailscale app or VPN permission needed.',
          style: context.labText.caption,
        ),
        const SizedBox(height: LabSpace.s3),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Tailscale')),
            ButtonSegment(value: true, label: Text('Headscale')),
          ],
          selected: {_headscale},
          onSelectionChanged: (v) => setState(() => _headscale = v.first),
        ),
        const SizedBox(height: LabSpace.s3),
        TailnetForm(key: ValueKey(_headscale), headscale: _headscale),
      ],
    );
  }
}

class _PeerRow extends StatelessWidget {
  const _PeerRow({required this.peer});
  final Peer peer;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final text = context.labText;
    final path = peer.path;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            Icons.circle,
            size: 9,
            color: peer.online ? c.tailnet : c.inkMuted,
          ),
          const SizedBox(width: LabSpace.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(peer.name, style: text.label),
                Text(
                  [
                    peer.ips.firstOrNull ?? '',
                    if (peer.os.isNotEmpty) peer.os,
                  ].join(' · '),
                  style: text.caption,
                ),
              ],
            ),
          ),
          Text(
            !peer.online
                ? 'offline'
                : path == null
                ? 'idle'
                : path.startsWith('direct')
                ? 'direct'
                : path.startsWith('derp')
                ? 'relay ${path.substring(5)}'
                : path,
            style: text.caption.copyWith(
              color: peer.online ? c.tailnet : c.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _WireGuardCard extends ConsumerWidget {
  const _WireGuardCard({required this.net});
  final NetState net;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = net.wireGuard;
    final text = context.labText;
    final c = context.lab;
    if (w == null) {
      return const LabCard(title: 'WireGuard', child: WireGuardForm());
    }
    String bytes(int n) => n > 1 << 20
        ? '${(n / (1 << 20)).toStringAsFixed(1)} MB'
        : '${(n / 1024).toStringAsFixed(1)} KB';
    return LabCard(
      title: 'WireGuard',
      trailing: TailnetChip(
        label: w.peers.any((p) => p.lastHandshake != null)
            ? 'Connected'
            : 'Waiting for handshake',
        connected: w.peers.any((p) => p.lastHandshake != null),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'This device: ${w.addresses.join('  ')}',
            style: text.mono.copyWith(color: c.tailnet),
          ),
          const SizedBox(height: LabSpace.s2),
          for (final p in w.peers)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.endpoint ?? 'peer ${p.publicKey.substring(0, 8)}…',
                    style: text.label,
                  ),
                  Text(
                    'Routes ${p.allowedIps.join(', ')}',
                    style: text.caption,
                  ),
                  Text(
                    '${p.lastHandshake == null ? 'No handshake yet' : 'Handshake ${DateTime.now().difference(p.lastHandshake!).inSeconds}s ago'}'
                    ' · ↓ ${bytes(p.rxBytes)} ↑ ${bytes(p.txBytes)}',
                    style: text.caption,
                  ),
                ],
              ),
            ),
          if (w.lastError != null)
            Text(w.lastError!, style: text.body.copyWith(color: c.down)),
          const SizedBox(height: LabSpace.s3),
          Wrap(
            spacing: LabSpace.s3,
            children: [
              OutlinedButton(
                onPressed: () =>
                    ref.read(networkProvider.notifier).wireGuardDown(),
                child: const Text('Disconnect'),
              ),
              DangerButton(
                onPressed: () async {
                  final ok = await confirm(
                    context,
                    title: 'Remove this WireGuard config?',
                    body: 'Labrador deletes the saved config and its private key from the keychain.',
                    action: 'Remove',
                  );
                  if (ok) {
                    await ref
                        .read(networkProvider.notifier)
                        .wireGuardDown(forget: true);
                  }
                },
                child: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
