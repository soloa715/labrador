import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../model/service.dart';
import '../state/services.dart';
import 'integration.dart';
import 'ui.dart';

/// Home tile numbers for an ad blocker.
List<Metric> blockerMetrics(BlockerState s) => [
  Metric(s.blocking ? 'On' : 'Paused', 'Blocking'),
  Metric(compactCount(s.queries), 'Queries'),
  Metric('${(s.blockedShare * 100).toStringAsFixed(1)}%', 'Blocked'),
];

String compactCount(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(1)}M'
    : n >= 10000
    ? '${(n / 1000).round()}k'
    : '$n';

/// Blocking on or paused, pause buttons, today's numbers and the
/// most-blocked domains. Shared by Pi-hole and AdGuard Home.
class BlockerCard extends ConsumerWidget {
  const BlockerCard({
    super.key,
    required this.blocker,
    required this.data,
    required this.service,
  });
  final AdBlocker blocker;
  final FutureProviderFamily<BlockerState, String> data;
  final ServiceInstance service;

  Future<void> _set(
    BuildContext context,
    WidgetRef ref,
    bool on, {
    Duration? pauseFor,
  }) async {
    await runAction(
      context,
      ref,
      service.id,
      (api) => blocker.setBlocking(api, on, pauseFor: pauseFor),
      done: on
          ? 'Blocking is back on'
          : pauseFor == null
          ? 'Blocking paused until you turn it back on'
          : 'Blocking paused for ${formatDuration(pauseFor)}',
    );
    ref.invalidate(data(service.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.lab;
    final t = context.labText;
    final value = ref.watch(data(service.id));
    final now = value.value;
    return AsyncCard<BlockerState>(
      title: 'Blocking',
      value: value,
      trailing: now == null
          ? null
          : StatusPill(
              now.blocking ? Health.healthy : Health.degraded,
              label: now.blocking ? 'On' : 'Paused',
            ),
      builder: (context, s) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!s.blocking)
            Padding(
              padding: const EdgeInsets.only(bottom: LabSpace.s3),
              child: Text(
                s.resumesIn == null
                    ? 'Ads and trackers aren’t being blocked until you turn it back on.'
                    : 'Paused. Blocking comes back in ${formatDuration(s.resumesIn!)}.',
                style: t.body.copyWith(color: c.warn),
              ),
            ),
          Wrap(
            spacing: LabSpace.s2,
            runSpacing: LabSpace.s2,
            children: s.blocking
                ? [
                    for (final (key, label, d) in [
                      ('pause5m', '5 min', const Duration(minutes: 5)),
                      ('pause1h', '1 hour', const Duration(hours: 1)),
                    ])
                      OutlinedButton.icon(
                        key: ValueKey('blocker-$key'),
                        onPressed: () => _set(context, ref, false, pauseFor: d),
                        icon: const Icon(Icons.pause, size: 18),
                        label: Text('Pause $label'),
                      ),
                    TextButton(
                      key: const ValueKey('blocker-off'),
                      onPressed: () => _set(context, ref, false),
                      child: const Text('Turn off'),
                    ),
                  ]
                : [
                    FilledButton.icon(
                      key: const ValueKey('blocker-on'),
                      onPressed: () => _set(context, ref, true),
                      icon: const Icon(Icons.shield_outlined),
                      label: const Text('Resume blocking'),
                    ),
                  ],
          ),
          const SizedBox(height: LabSpace.s4),
          StatRow([
            Metric(compactCount(s.queries), 'Queries'),
            Metric(compactCount(s.blocked), 'Blocked'),
            Metric('${(s.blockedShare * 100).toStringAsFixed(1)}%', 'Share'),
            if (s.listed != null) Metric(compactCount(s.listed!), 'On lists'),
            if (s.clients != null) Metric('${s.clients}', 'Clients'),
          ]),
          if (s.topBlocked.isNotEmpty) ...[
            const SizedBox(height: LabSpace.s4),
            Text('Most blocked', style: t.label.copyWith(color: c.inkMuted)),
            for (final (domain, n) in s.topBlocked)
              ItemRow(title: domain, subtitle: '$n blocked'),
          ],
        ],
      ),
    );
  }
}
