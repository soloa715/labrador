import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../integrations/registry.dart';
import '../state/services.dart';
import 'service_detail.dart';
import 'service_editor.dart';
import 'shell.dart';

/// A tab that gathers the screens of every service of some kinds, one
/// after the other under the service's name (Downloads, Servers).
class ServiceTab extends ConsumerWidget {
  const ServiceTab({
    super.key,
    required this.title,
    required this.integrationIds,
    required this.emptyTitle,
    required this.emptyBody,
  });
  final String title;
  final Set<String> integrationIds;
  final String emptyTitle, emptyBody;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = servicesOf(ref, integrationIds);
    return PageFrame(
      title: title,
      children: [
        if (services.isEmpty)
          LabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(emptyTitle, style: context.labText.heading),
                const SizedBox(height: LabSpace.s2),
                Text(
                  emptyBody,
                  style: context.labText.body.copyWith(
                    color: context.lab.inkMuted,
                  ),
                ),
                const SizedBox(height: LabSpace.s4),
                OutlinedButton.icon(
                  onPressed: () => openServiceEditor(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Add a service'),
                ),
              ],
            ),
          )
        else
          for (final s in services) ...[
            InkWell(
              key: ValueKey('tabService-${s.id}'),
              borderRadius: BorderRadius.circular(LabRadius.sm),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ServiceDetailScreen(serviceId: s.id),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: LabSpace.s2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(s.name, style: context.labText.heading),
                    ),
                    Icon(Icons.chevron_right, color: context.lab.inkMuted),
                  ],
                ),
              ),
            ),
            ...?integrationFor(s.integrationId)?.sections(s),
            const SizedBox(height: LabSpace.s4),
          ],
      ],
    );
  }
}
