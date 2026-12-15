import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/catalog.dart';
import '../net/discovery.dart';
import '../state/providers.dart';

Future<void> openDiscovery(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        const Scaffold(body: SafeArea(child: DiscoverPanel(standalone: true))),
  ),
);

/// Finds services on the lab network and adds the ones the user ticks.
/// Used on its own and as the last onboarding step.
class DiscoverPanel extends ConsumerStatefulWidget {
  const DiscoverPanel({
    super.key,
    this.standalone = false,
    this.onDone,
    this.autoStart = true,
  });
  final bool standalone;

  /// Called after "Add" or "Skip". Defaults to closing the page.
  final VoidCallback? onDone;
  final bool autoStart;

  @override
  ConsumerState<DiscoverPanel> createState() => _DiscoverPanelState();
}

class _DiscoverPanelState extends ConsumerState<DiscoverPanel> {
  final _hosts = TextEditingController();
  List<Discovered>? _found;
  final _picked = <String>{};
  String? _progress;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart) Future.microtask(_scan);
  }

  /// Hosts reached through the tailnet or WireGuard.
  Set<String> _tunnelHosts = {};

  List<String> _targets() {
    final net = ref.read(networkProvider);
    _tunnelHosts = discoveryHosts(
      tailnetPeers: net.tailnet?.running == true
          ? net.tailnet!.peers
          : const [],
      wireGuard: net.wireGuard,
    ).toSet();
    final typed = discoveryHosts(extra: _hosts.text.split(RegExp(r'[\s,]+')));
    return [..._tunnelHosts, ...typed.where((h) => !_tunnelHosts.contains(h))];
  }

  Future<void> _scan() async {
    final hosts = _targets();
    if (hosts.isEmpty) {
      setState(() {
        _found = [];
        _progress = 'No machines to check yet. Connect a tailnet or WireGuard, or type a host below.';
      });
      return;
    }
    setState(() {
      _running = true;
      _found = null;
    });
    final b = ref.read(backendProvider);
    final have = {
      for (final s in ref.read(configProvider).services)
        ...s.addresses.map((a) => a.url),
    };
    try {
      final found = await Discovery(scan: b.scan, clients: b.httpClient).run(
        hosts,
        skipUrls: have,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _found = found;
        _picked
          ..clear()
          ..addAll([
            for (final d in found)
              if (d.manifest.id != webApp.id) d.url,
          ]);
        _progress = found.isEmpty
            ? 'Nothing found on ${hosts.length} ${hosts.length == 1 ? 'machine' : 'machines'}.'
            : 'Found ${found.length} on ${hosts.length} ${hosts.length == 1 ? 'machine' : 'machines'}.';
      });
    } catch (e) {
      if (mounted) setState(() => _progress = 'Scan failed: $e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _add() async {
    final chosen = [
      for (final d in _found ?? <Discovered>[])
        if (_picked.contains(d.url)) d,
    ];
    final counts = <String, int>{};
    for (final d in chosen) {
      counts[d.suggestedName] = (counts[d.suggestedName] ?? 0) + 1;
    }
    final services = [
      for (final d in chosen)
        serviceFrom(
          d,
          tunnelHosts: _tunnelHosts,
          name: counts[d.suggestedName]! > 1
              ? '${d.suggestedName} (${d.host})'
              : null,
        ),
    ];
    await ref.read(configProvider.notifier).addServices(services);
    for (final s in services) {
      ref.read(healthProvider.notifier).check(s);
    }
    _done();
  }

  void _done() {
    if (widget.onDone != null) {
      widget.onDone!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    final c = context.lab;
    final found = _found;
    return ListView(
      padding: const EdgeInsets.all(LabSpace.s4),
      children: [
        Row(
          children: [
            if (widget.standalone) const BackButton(),
            Expanded(child: Text('Find services', style: t.title)),
          ],
        ),
        const SizedBox(height: LabSpace.s2),
        Text(
          'Labrador knocks on the usual ports of ${catalog.length - 1} popular self-hosted apps on every machine it can reach, '
          'and asks what answers. Nothing leaves your network.',
          style: t.body.copyWith(color: c.inkMuted),
        ),
        const SizedBox(height: LabSpace.s4),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('discoverHosts'),
                controller: _hosts,
                decoration: const InputDecoration(
                  labelText: 'Also check these hosts',
                  hintText: '192.168.1.10, nas.local',
                ),
              ),
            ),
            const SizedBox(width: LabSpace.s2),
            OutlinedButton(
              key: const ValueKey('discoverScan'),
              onPressed: _running ? null : _scan,
              child: const Text('Scan'),
            ),
          ],
        ),
        const SizedBox(height: LabSpace.s4),
        if (_running) const LinearProgressIndicator(),
        if (_progress != null) ...[
          const SizedBox(height: LabSpace.s2),
          Text(
            _progress!,
            key: const ValueKey('discoverProgress'),
            style: t.caption,
          ),
        ],
        const SizedBox(height: LabSpace.s3),
        if (found != null)
          for (final d in found)
            Padding(
              padding: const EdgeInsets.only(bottom: LabSpace.s2),
              child: Material(
                color: c.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(LabRadius.md),
                  side: BorderSide(color: c.line),
                ),
                child: CheckboxListTile(
                  key: ValueKey('found-${d.url}'),
                  value: _picked.contains(d.url),
                  onChanged: (v) => setState(
                    () =>
                        v == true ? _picked.add(d.url) : _picked.remove(d.url),
                  ),
                  secondary: ServiceLogo(name: d.suggestedName, size: 32),
                  title: Text(d.suggestedName, style: t.label),
                  subtitle: Text(
                    '${d.manifest.id == webApp.id ? 'Web app' : d.manifest.category.label} · ${d.url}',
                    style: t.caption,
                  ),
                ),
              ),
            ),
        const SizedBox(height: LabSpace.s4),
        Wrap(
          spacing: LabSpace.s3,
          runSpacing: LabSpace.s3,
          children: [
            FilledButton(
              key: const ValueKey('discoverAdd'),
              onPressed: _picked.isEmpty ? null : _add,
              child: Text(
                _picked.isEmpty
                    ? 'Add'
                    : 'Add ${_picked.length} ${_picked.length == 1 ? 'service' : 'services'}',
              ),
            ),
            TextButton(
              key: const ValueKey('discoverSkip'),
              onPressed: _done,
              child: Text(widget.standalone ? 'Close' : 'Skip for now'),
            ),
          ],
        ),
      ],
    );
  }
}
