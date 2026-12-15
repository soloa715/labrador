import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/theme.dart';
import '../data/secrets.dart';
import '../design/widgets.dart';
import '../state/providers.dart';

String defaultHostname() => 'labrador-${Platform.operatingSystem}';

/// Join a tailnet with the built-in node: Tailscale, or Headscale when
/// [headscale] (asks for the server URL). Shows the sign-in link when the
/// control server wants one.
class TailnetForm extends ConsumerStatefulWidget {
  const TailnetForm({super.key, this.headscale = false, this.onConnected});
  final bool headscale;
  final VoidCallback? onConnected;

  @override
  ConsumerState<TailnetForm> createState() => _TailnetFormState();
}

class _TailnetFormState extends ConsumerState<TailnetForm> {
  late final _control = TextEditingController(
    text: ref.read(configProvider).connection.controlUrl ?? '',
  );
  final _authKey = TextEditingController();
  final _hostname = TextEditingController(text: defaultHostname());
  bool _showKey = false;
  String? _openedUrl;

  Future<void> _connect() async {
    if (widget.headscale && _control.text.trim().isEmpty) return;
    await ref
        .read(networkProvider.notifier)
        .tailnetUp(
          controlUrl: widget.headscale ? _control.text : null,
          authKey: _authKey.text,
          hostname: _hostname.text.trim().isEmpty
              ? defaultHostname()
              : _hostname.text.trim(),
        );
  }

  @override
  Widget build(BuildContext context) {
    final net = ref.watch(networkProvider);
    final t = net.tailnet;
    final c = context.lab;
    final text = context.labText;

    ref.listen(networkProvider.select((n) => n.tailnet?.loginUrl), (_, url) {
      // Open the sign-in page once, in the system browser.
      if (url != null && url != _openedUrl) {
        _openedUrl = url;
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      }
    });
    ref.listen(networkProvider.select((n) => n.tailnetRunning), (was, now) {
      if (now && was != true) widget.onConnected?.call();
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.headscale) ...[
          TextField(
            key: const ValueKey('controlUrl'),
            controller: _control,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Headscale server',
              hintText: 'https://headscale.example.com',
            ),
          ),
          const SizedBox(height: LabSpace.s3),
        ],
        TextField(
          key: const ValueKey('hostname'),
          controller: _hostname,
          decoration: const InputDecoration(
            labelText: 'This device’s name on the tailnet',
          ),
        ),
        const SizedBox(height: LabSpace.s2),
        if (!_showKey)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _showKey = true),
              child: const Text('Use an auth key instead of signing in'),
            ),
          )
        else ...[
          const SizedBox(height: LabSpace.s2),
          TextField(
            key: const ValueKey('authKey'),
            controller: _authKey,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Auth key',
              helperText: 'Used once to join; not stored.',
            ),
          ),
        ],
        const SizedBox(height: LabSpace.s4),
        Row(
          children: [
            FilledButton(
              key: const ValueKey('tailnetConnect'),
              onPressed: net.busy ? null : _connect,
              child: Text(t == null ? 'Connect' : 'Reconnect'),
            ),
            const SizedBox(width: LabSpace.s3),
            if (net.busy)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        if (t != null) ...[
          const SizedBox(height: LabSpace.s4),
          Row(
            children: [
              TailnetChip(label: net.summary, connected: t.running),
              if (t.self != null) ...[
                const SizedBox(width: LabSpace.s3),
                Expanded(
                  child: Text(
                    '${t.self!.name} · ${t.self!.ips.firstOrNull ?? ''}',
                    style: text.mono.copyWith(color: c.tailnet),
                  ),
                ),
              ],
            ],
          ),
          if (t.needsLogin && t.loginUrl != null) ...[
            const SizedBox(height: LabSpace.s3),
            Text(
              'Sign in to approve this device. The page opened in your browser; if it didn’t, use this link:',
              style: text.caption,
            ),
            const SizedBox(height: LabSpace.s1),
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    t.loginUrl!,
                    style: text.mono.copyWith(color: c.tailnet),
                  ),
                ),
                OutlinedButton(
                  onPressed: () => launchUrl(
                    Uri.parse(t.loginUrl!),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: const Text('Open'),
                ),
              ],
            ),
          ],
          if (t.error != null) ...[
            const SizedBox(height: LabSpace.s2),
            Text(t.error!, style: text.body.copyWith(color: c.down)),
          ],
        ],
        if (net.error != null) ...[
          const SizedBox(height: LabSpace.s2),
          Text(net.error!, style: text.body.copyWith(color: c.down)),
        ],
      ],
    );
  }
}

/// Paste a WireGuard config (wg-easy, PiVPN, a router export). It goes to
/// the keychain, not the config file.
class WireGuardForm extends ConsumerStatefulWidget {
  const WireGuardForm({super.key, this.onConnected});
  final VoidCallback? onConnected;

  @override
  ConsumerState<WireGuardForm> createState() => _WireGuardFormState();
}

class _WireGuardFormState extends ConsumerState<WireGuardForm> {
  final _conf = TextEditingController();
  String? _saved;

  @override
  void initState() {
    super.initState();
    ref.read(secretsProvider).read(SecretKeys.wireGuardConfig).then((v) {
      if (mounted) setState(() => _saved = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final net = ref.watch(networkProvider);
    final text = context.labText;
    final c = context.lab;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('wgConf'),
          controller: _conf,
          minLines: 6,
          maxLines: 12,
          autocorrect: false,
          style: text.mono,
          decoration: const InputDecoration(
            labelText: 'WireGuard config',
            hintText: '[Interface]\nPrivateKey = …\nAddress = 10.8.0.2/32\n\n[Peer]\nPublicKey = …\nEndpoint = home.example.com:51820\nAllowedIPs = 10.8.0.0/24, 192.168.1.0/24',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: LabSpace.s2),
        Text(
          'Only Labrador’s own traffic uses this tunnel. The config is kept in the system keychain.',
          style: text.caption,
        ),
        const SizedBox(height: LabSpace.s4),
        Row(
          children: [
            FilledButton(
              key: const ValueKey('wgConnect'),
              onPressed: net.busy
                  ? null
                  : () async {
                      await ref
                          .read(networkProvider.notifier)
                          .wireGuardUp(_conf.text);
                      if (ref.read(networkProvider).wireGuard != null) {
                        widget.onConnected?.call();
                      }
                    },
              child: const Text('Connect'),
            ),
            if (_saved != null) ...[
              const SizedBox(width: LabSpace.s3),
              OutlinedButton(
                onPressed: net.busy
                    ? null
                    : () => ref
                          .read(networkProvider.notifier)
                          .wireGuardUp(_saved!),
                child: const Text('Use saved config'),
              ),
            ],
          ],
        ),
        if (net.error != null) ...[
          const SizedBox(height: LabSpace.s2),
          Text(net.error!, style: text.body.copyWith(color: c.down)),
        ],
      ],
    );
  }
}
