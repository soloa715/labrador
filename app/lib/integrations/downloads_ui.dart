import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../state/services.dart';
import 'integration.dart';
import 'ui.dart';

/// One download client: speeds, pause or resume all, speed limit, and every
/// item with its own pause, resume and remove.
class DownloadsCard extends ConsumerWidget {
  const DownloadsCard({
    super.key,
    required this.client,
    required this.data,
    required this.serviceId,
    this.title = 'Downloads',
  });
  final DownloadClient client;
  final FutureProviderFamily<DownloadState, String> data;
  final String serviceId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(data(serviceId));
    final s = v.value;
    Future<void> act(Future<void> Function(dynamic api) f, String done) =>
        runAction(context, ref, serviceId, (api) => f(api), done: done);
    return AsyncCard<DownloadState>(
      key: ValueKey('downloads-$serviceId'),
      title: title,
      value: v,
      trailing: s == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: ValueKey('limit-$serviceId'),
                  tooltip: s.limit == null
                      ? 'Set a speed limit'
                      : 'Limited to ${formatBytes(s.limit!)}/s',
                  icon: Icon(
                    s.limit == null ? Icons.speed : Icons.slow_motion_video,
                    color: s.limit == null ? null : context.lab.brandText,
                  ),
                  onPressed: () => _limit(context, ref, s.limit),
                ),
                IconButton(
                  key: ValueKey('pauseAll-$serviceId'),
                  tooltip: s.paused ? 'Resume all' : 'Pause all',
                  icon: Icon(s.paused ? Icons.play_arrow : Icons.pause),
                  onPressed: () => s.paused
                      ? act((api) => client.resumeAll(api), 'Resumed')
                      : act((api) => client.pauseAll(api), 'Paused'),
                ),
              ],
            ),
      builder: (context, s) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatRow([
            Metric('${formatBytes(s.downSpeed)}/s', 'Down'),
            if (s.upSpeed != null) Metric('${formatBytes(s.upSpeed!)}/s', 'Up'),
            Metric(
              s.limit == null ? 'None' : '${formatBytes(s.limit!)}/s',
              'Limit',
            ),
          ]),
          if (s.paused || s.note != null) ...[
            const SizedBox(height: LabSpace.s2),
            Text(
              [if (s.paused) 'Paused', ?s.note].join(' · '),
              style: context.labText.caption.copyWith(color: context.lab.warn),
            ),
          ],
          const SizedBox(height: LabSpace.s3),
          if (s.items.isEmpty)
            const EmptyNote('Nothing in the queue.')
          else
            for (final d in s.items)
              DownloadRow(
                item: d,
                onToggle: () => d.paused
                    ? act((api) => client.resume(api, d), 'Resumed ${d.name}')
                    : act((api) => client.pause(api, d), 'Paused ${d.name}'),
                onRemove: () =>
                    removeDownload(context, ref, serviceId, client, d),
              ),
        ],
      ),
    );
  }

  Future<void> _limit(BuildContext context, WidgetRef ref, int? current) async {
    final r = await showDialog<(bool, double?)>(
      context: context,
      builder: (_) => _LimitDialog(current: current),
    );
    if (r == null || !context.mounted) return;
    final bytes = r.$2 == null || r.$2! <= 0
        ? null
        : (r.$2! * 1024 * 1024).round();
    await runAction(
      context,
      ref,
      serviceId,
      (api) => client.setLimit(api, bytes),
      done: bytes == null
          ? 'Speed limit removed'
          : 'Limited to ${formatBytes(bytes)}/s',
    );
  }
}

class _LimitDialog extends StatefulWidget {
  const _LimitDialog({this.current});
  final int? current;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  late final _ctl = TextEditingController(
    text: widget.current == null
        ? ''
        : (widget.current! / 1024 / 1024).toStringAsFixed(1),
  );

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Download speed limit'),
    content: TextField(
      key: const ValueKey('limitField'),
      controller: _ctl,
      autofocus: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: const InputDecoration(
        suffixText: 'MB/s',
        hintText: 'No limit',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, (true, null)),
        child: const Text('No limit'),
      ),
      FilledButton(
        key: const ValueKey('limitSave'),
        onPressed: () =>
            Navigator.pop(context, (true, double.tryParse(_ctl.text.trim()))),
        child: const Text('Set'),
      ),
    ],
  );
}

/// Asks whether to delete the files too, then removes.
Future<void> removeDownload(
  BuildContext context,
  WidgetRef ref,
  String serviceId,
  DownloadClient client,
  DownloadItem d,
) async {
  final deleteFiles = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Remove ${d.name}?'),
      content: const Text('Keep the downloaded files, or delete them too?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const ValueKey('removeKeepFiles'),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Remove, keep files'),
        ),
        DangerButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Delete files too'),
        ),
      ],
    ),
  );
  if (deleteFiles == null || !context.mounted) return;
  await runAction(
    context,
    ref,
    serviceId,
    (api) => client.remove(api, d, deleteFiles: deleteFiles),
    done: 'Removed ${d.name}',
  );
}

class DownloadRow extends StatelessWidget {
  const DownloadRow({
    super.key,
    required this.item,
    this.onToggle,
    this.onRemove,
  });
  final DownloadItem item;
  final VoidCallback? onToggle;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final d = item;
    return ItemRow(
      key: ValueKey('dl-${d.id}'),
      title: d.name,
      subtitle: [
        [
          d.state,
          if (!d.done)
            '${(d.progress * 100).toStringAsFixed(d.progress < .1 && d.progress > 0 ? 1 : 0)}%',
          if (d.speed > 0) '${formatBytes(d.speed)}/s',
          if (d.eta != null) '${formatDuration(d.eta!)} left',
          if (d.size > 0) formatBytes(d.size),
          ?d.category,
        ].join(' · '),
        ?d.detail,
      ].join('\n'),
      below: d.done || d.failed
          ? null
          : ThinProgress(d.progress, color: d.paused ? c.inkMuted : null),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggle != null && !d.done && !d.failed)
            IconButton(
              tooltip: d.paused ? 'Resume' : 'Pause',
              icon: Icon(d.paused ? Icons.play_arrow : Icons.pause),
              onPressed: onToggle,
            ),
          if (onRemove != null)
            IconButton(
              key: ValueKey('remove-${d.id}'),
              tooltip: 'Remove',
              icon: const Icon(Icons.close),
              onPressed: onRemove,
            ),
        ],
      ),
    );
  }
}

/// Recently finished and failed downloads (SABnzbd).
class DownloadHistoryCard extends ConsumerWidget {
  const DownloadHistoryCard({
    super.key,
    required this.data,
    required this.serviceId,
    required this.client,
  });
  final FutureProviderFamily<DownloadState, String> data;
  final String serviceId;
  final DownloadClient client;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.lab;
    return AsyncCard<DownloadState>(
      title: 'History',
      value: ref.watch(data(serviceId)),
      builder: (context, s) => s.history.isEmpty
          ? const EmptyNote('Nothing finished yet.')
          : Column(
              children: [
                for (final h in s.history)
                  ItemRow(
                    leading: Icon(
                      h.failed
                          ? Icons.error_outline
                          : Icons.check_circle_outline,
                      size: 18,
                      color: h.failed ? c.down : c.ok,
                    ),
                    title: h.name,
                    subtitle: [
                      h.state,
                      if (h.size > 0) formatBytes(h.size),
                      ?h.detail,
                    ].join(' · '),
                    trailing: IconButton(
                      tooltip: 'Remove from history',
                      icon: const Icon(Icons.close),
                      onPressed: () => runAction(
                        context,
                        ref,
                        serviceId,
                        (api) => client.remove(api, h),
                        done: 'Removed ${h.name}',
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
