import 'package:flutter/services.dart';
import 'package:labrador_core/labrador_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import 'controller.dart';
import 'web_tab.dart';

/// The Phase 0 test bench: connect by tailnet or WireGuard, see peers, fetch
/// a URL through the proxy, open a web UI, and read runtime numbers.
class SpikeScreen extends StatefulWidget {
  const SpikeScreen({super.key, required this.controller});
  final SpikeController controller;

  @override
  State<SpikeScreen> createState() => _SpikeScreenState();
}

class _SpikeScreenState extends State<SpikeScreen> {
  SpikeController get c => widget.controller;
  final _controlUrl = TextEditingController();
  final _authKey = TextEditingController();
  final _hostname = TextEditingController(text: 'labrador');
  final _wgConf = TextEditingController();
  final _url = TextEditingController(text: 'http://');

  @override
  void initState() {
    super.initState();
    c.start();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.status;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: Lab.bg,
            title: const Text('Labrador · connectivity spike'),
            actions: [
              IconButton(
                tooltip: 'Copy diagnostics',
                icon: const Icon(Icons.bug_report_outlined),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: c.diagnostics()));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Diagnostics copied')),
                  );
                },
              ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth > 900;
              final left = [
                _tailnetCard(s?.tailnet),
                _wireGuardCard(s?.wireGuard),
              ];
              final right = [_fetchCard(), _runtimeCard(s)];
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (c.error != null) _errorBanner(c.error!),
                  if (c.busy) const LinearProgressIndicator(),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _column(left)),
                        const SizedBox(width: 16),
                        Expanded(child: _column(right)),
                      ],
                    )
                  else
                    _column([...left, ...right]),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _column(List<Widget> cards) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final w in cards)
        Padding(padding: const EdgeInsets.only(bottom: 16), child: w),
    ],
  );

  Widget _errorBanner(String e) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Card(
      color: Lab.bad.withValues(alpha: 0.15),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SelectableText(e, style: const TextStyle(color: Lab.bad)),
      ),
    ),
  );

  Widget _card(
    String title, {
    Widget? trailing,
    required List<Widget> children,
  }) => Card(
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: Lab.line),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );

  Widget _pill(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );

  Widget _gap() => const SizedBox(height: 8);

  Widget _tailnetCard(TailnetStatus? t) {
    final running = t?.running ?? false;
    return _card(
      'Tailscale / Headscale',
      trailing: t == null
          ? _pill('Off', Lab.muted)
          : _pill(t.state, running ? Lab.tailnet : Lab.gold),
      children: [
        if (t == null) ...[
          TextField(
            key: const ValueKey('controlUrl'),
            controller: _controlUrl,
            decoration: const InputDecoration(
              labelText:
                  'Control server (blank for Tailscale, or your Headscale URL)',
            ),
          ),
          _gap(),
          TextField(
            controller: _authKey,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Auth key (optional)'),
          ),
          _gap(),
          TextField(
            controller: _hostname,
            decoration: const InputDecoration(
              labelText: 'Device name on the tailnet',
            ),
          ),
          _gap(),
          FilledButton(
            key: const ValueKey('tailnetConnect'),
            onPressed: c.busy
                ? null
                : () => c.tailnetUp(
                    controlUrl: _controlUrl.text,
                    authKey: _authKey.text,
                    hostname: _hostname.text,
                  ),
            child: const Text('Connect'),
          ),
        ] else ...[
          if (t.loginUrl != null && t.loginUrl!.isNotEmpty) ...[
            const Text('Sign in to add this device to your tailnet:'),
            _gap(),
            SelectableText(
              t.loginUrl!,
              style: const TextStyle(color: Lab.tailnet),
            ),
            _gap(),
            FilledButton(
              onPressed: () => launchUrl(
                Uri.parse(t.loginUrl!),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Open sign-in page'),
            ),
            _gap(),
          ],
          if (t.error != null && t.error!.isNotEmpty)
            Text(t.error!, style: const TextStyle(color: Lab.bad)),
          if (t.self != null)
            Text(
              'This device: ${t.self!.dnsName}  ${t.self!.ips.join(', ')}',
              style: const TextStyle(color: Lab.muted),
            ),
          if (t.peers.isNotEmpty) ...[
            _gap(),
            for (final p in t.peers) _peerTile(p),
          ],
          _gap(),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: c.busy ? null : () => c.tailnetDown(),
                child: const Text('Disconnect'),
              ),
              TextButton(
                onPressed: c.busy ? null : () => c.tailnetDown(logout: true),
                child: const Text('Log out'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _peerTile(Peer p) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    leading: Icon(Icons.circle, size: 10, color: p.online ? Lab.ok : Lab.muted),
    title: Text(p.name),
    subtitle: Text(
      [
        p.ips.isEmpty ? '' : p.ips.first,
        p.os,
        p.path ?? '',
      ].where((s) => s.isNotEmpty).join(' · '),
      style: const TextStyle(color: Lab.muted),
    ),
    onTap: () => setState(() => _url.text = 'http://${p.name}:'),
  );

  Widget _wireGuardCard(WireGuardStatus? w) => _card(
    'WireGuard',
    trailing: w == null
        ? _pill('Off', Lab.muted)
        : _pill(
            w.peers.any((p) => p.lastHandshake != null)
                ? 'Handshake OK'
                : 'Waiting for handshake',
            w.peers.any((p) => p.lastHandshake != null)
                ? Lab.tailnet
                : Lab.gold,
          ),
    children: [
      if (w == null) ...[
        TextField(
          key: const ValueKey('wgConf'),
          controller: _wgConf,
          minLines: 4,
          maxLines: 10,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: const InputDecoration(
            labelText:
                'Paste a wg-quick config (wg-easy, PiVPN, router export)',
          ),
        ),
        _gap(),
        FilledButton(
          key: const ValueKey('wgConnect'),
          onPressed: c.busy ? null : () => c.wireGuardUp(_wgConf.text),
          child: const Text('Connect'),
        ),
      ] else ...[
        Text(
          'Addresses: ${w.addresses.join(', ')}',
          style: const TextStyle(color: Lab.muted),
        ),
        for (final p in w.peers)
          Text(
            '${p.endpoint ?? 'no endpoint'} · ${p.allowedIps.join(', ')} · '
            '${p.lastHandshake == null ? 'no handshake yet' : 'handshake ${DateTime.now().toUtc().difference(p.lastHandshake!).inSeconds}s ago'}'
            ' · ↓${p.rxBytes} ↑${p.txBytes}',
            style: const TextStyle(color: Lab.muted),
          ),
        if (w.lastError != null)
          Text(w.lastError!, style: const TextStyle(color: Lab.bad)),
        _gap(),
        OutlinedButton(
          onPressed: c.busy ? null : c.wireGuardDown,
          child: const Text('Disconnect'),
        ),
      ],
    ],
  );

  Widget _fetchCard() {
    final f = c.lastFetch;
    final p = c.lastProbe;
    return _card(
      'Reach a service',
      children: [
        TextField(
          key: const ValueKey('url'),
          controller: _url,
          decoration: const InputDecoration(
            labelText: 'URL, e.g. http://nas:8989 or http://192.168.1.10:8096',
          ),
        ),
        _gap(),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const ValueKey('fetch'),
              onPressed: c.busy ? null : () => c.fetch(_url.text),
              child: const Text('Fetch'),
            ),
            OutlinedButton(
              onPressed: c.busy
                  ? null
                  : () async {
                      try {
                        final fwd = c.forward(_url.text);
                        await openWebTab(
                          context,
                          title: fwd.target,
                          url: fwd.url,
                        );
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('$e')));
                      }
                    },
              child: const Text('Open web UI'),
            ),
          ],
        ),
        if (f != null) ...[
          _gap(),
          _resultLine(
            'Dart via proxy',
            f.error == null,
            '${f.route ?? '?'} · ${f.status ?? '-'} · ${f.bytes} B · ${f.elapsedMs} ms${f.error == null ? '' : '\n${f.error}'}',
          ),
        ],
        if (p != null)
          _resultLine(
            'Core probe',
            p.ok,
            '${p.route} · ${p.status ?? '-'} · ${p.elapsedMs} ms${p.server == null || p.server!.isEmpty ? '' : ' · ${p.server}'}${p.error == null ? '' : '\n${p.error}'}',
          ),
      ],
    );
  }

  Widget _resultLine(String label, bool ok, String detail) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          ok ? Icons.check_circle : Icons.error,
          size: 18,
          color: ok ? Lab.ok : Lab.bad,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SelectableText(
            '$label: $detail',
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ],
    ),
  );

  Widget _runtimeCard(CoreStatus? s) {
    String mb(int b) => '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    final r = s?.runtime;
    return _card(
      'Core',
      children: [
        if (s == null)
          const Text('Starting…')
        else ...[
          Text(
            'labrador-core ${s.version} · ${r!.platform}',
            style: const TextStyle(color: Lab.muted),
          ),
          Text(
            'Go heap ${mb(r.heapBytes)} · reserved ${mb(r.sysBytes)} · ${r.goroutines} goroutines · up ${r.uptimeSec}s',
            style: const TextStyle(color: Lab.muted),
          ),
          Text(
            'Proxy 127.0.0.1:${s.proxy?.port ?? '-'} (token-guarded) · telemetry ${s.telemetryCompiledIn ? 'compiled in' : 'off'}',
            style: const TextStyle(color: Lab.muted),
          ),
          if (s.forwards.isNotEmpty)
            Text(
              'Web tabs: ${s.forwards.map((f) => f.target).join(', ')}',
              style: const TextStyle(color: Lab.muted),
            ),
        ],
      ],
    );
  }
}
