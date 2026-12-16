import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/catalog.dart';
import '../integrations/registry.dart';
import '../state/providers.dart';
import '../state/services.dart';
import 'open_web.dart';
import 'service_editor.dart';

Future<void> openServiceDetail(BuildContext context, String id) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServiceDetailScreen(serviceId: id),
      ),
    );

/// One service: health, its native sections (where the integration has
/// them), the address in use, its web UI, edit and remove.
class ServiceDetailScreen extends ConsumerWidget {
  const ServiceDetailScreen({super.key, required this.serviceId});
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(
      configProvider.select(
        (c) => c.services.where((e) => e.id == serviceId).firstOrNull,
      ),
    );
    if (s == null) return const Scaffold(body: SizedBox.shrink());
    final r = ref.watch(healthProvider.select((h) => h[serviceId]));
    final m = manifestFor(s.integrationId);
    final integration = integrationFor(s.integrationId);
    final c = context.lab;
    final t = context.labText;

    Widget row(String k, String v, {bool mono = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 120, child: Text(k, style: t.caption)),
          Expanded(child: SelectableText(v, style: mono ? t.mono : t.body)),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(s.name),
        actions: [
          if (!s.shared)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => openServiceEditor(context, existing: s),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.read(refreshProvider(s.id).notifier).bump();
          await ref.read(healthProvider.notifier).check(s);
        },
        child: ListView(
          padding: const EdgeInsets.all(LabSpace.s4),
          children: [
            Row(
              children: [
                ServiceLogo(name: s.name, size: 40),
                const SizedBox(width: LabSpace.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, style: t.heading),
                      Text('${m.name} · ${m.category.label}', style: t.caption),
                    ],
                  ),
                ),
                StatusPill(
                  r?.health ?? Health.unknown,
                  label: r == null ? 'Checking' : r.label,
                ),
              ],
            ),
            const SizedBox(height: LabSpace.s4),
            Wrap(
              spacing: LabSpace.s3,
              runSpacing: LabSpace.s3,
              children: [
                if (m.hasWebUi)
                  FilledButton.icon(
                    key: const ValueKey('openWebUi'),
                    onPressed: () => openWebUi(context, ref, s),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open web UI'),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('checkNow'),
                  onPressed: () {
                    ref.read(refreshProvider(s.id).notifier).bump();
                    ref.read(healthProvider.notifier).check(s);
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            const SizedBox(height: LabSpace.s4),
            ...?integration?.sections(s),
            LabCard(
              title: 'Status',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (r?.address != null)
                    row(
                      'Reached at',
                      '${r!.address!.url}  (${r.address!.kind.label})',
                      mono: true,
                    ),
                  if (r?.latency != null)
                    row('Response', '${r!.latency!.inMilliseconds} ms'),
                  if (r?.version != null)
                    row('Version', r!.version!, mono: true),
                  if (r != null) row('Checked', _ago(r.checkedAt)),
                  if (r?.detail != null) row('Details', r!.detail!),
                  if (r == null) Text('Checking…', style: t.caption),
                ],
              ),
            ),
            const SizedBox(height: LabSpace.s4),
            LabCard(
              title: 'Addresses',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Tried in this order; the first that answers is used.',
                    style: t.caption,
                  ),
                  const SizedBox(height: LabSpace.s2),
                  for (final a in s.addresses)
                    row(a.kind.label, a.url, mono: true),
                  if (s.trustSelfSigned)
                    row('TLS', 'Self-signed certificate trusted'),
                ],
              ),
            ),
            const SizedBox(height: LabSpace.s4),
            LabCard(
              title: 'Capability',
              child: Text(switch (m.level) {
                >= 4 => 'Native screens, controls and live numbers on Home, plus the web UI.',
                3 => 'Controls and live numbers on Home, plus the web UI.',
                2 => 'Live numbers on Home, plus the web UI.',
                1 =>
                  'Web UI and health check. Native screens for ${m.name} are planned.',
                _ => 'Web UI.',
              }, style: t.body.copyWith(color: c.inkMuted)),
            ),
            const SizedBox(height: LabSpace.s6),
            if (s.shared)
              Text(
                'Shared by ${ref.watch(configProvider.select((c) => c.server?.name)) ?? 'a Labrador server'}. '
                'Its key stays on the server; an admin there can change or remove it.',
                key: const ValueKey('sharedNote'),
                style: t.caption,
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: DangerButton(
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      title: 'Remove ${s.name}?',
                      body: 'Labrador forgets this service and its saved key. Nothing changes on the server.',
                      action: 'Remove',
                    );
                    if (!ok || !context.mounted) return;
                    Navigator.of(context).pop();
                    await ref.read(configProvider.notifier).removeService(s.id);
                    ref.read(healthProvider.notifier).forget(s.id);
                  },
                  child: const Text('Remove service'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    return '${d.inHours} h ago';
  }
}
