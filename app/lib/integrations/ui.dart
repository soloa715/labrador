import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../state/services.dart';
import 'api.dart';

/// A card for data that loads from a service: spinner while loading, the
/// reason in words when it fails, [builder] when it arrives.
class AsyncCard<T> extends StatelessWidget {
  const AsyncCard({
    super.key,
    required this.title,
    required this.value,
    required this.builder,
    this.trailing,
    this.hideWhen,
  });
  final String title;
  final AsyncValue<T> value;
  final Widget Function(BuildContext context, T data) builder;
  final Widget? trailing;

  /// Hide the whole card when the data says there's nothing to show
  /// (e.g. no health warnings).
  final bool Function(T data)? hideWhen;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v.hasValue && hideWhen != null && hideWhen!(v.requireValue)) {
      return const SizedBox.shrink();
    }
    final Widget child;
    if (v.hasValue) {
      child = builder(context, v.requireValue);
    } else if (v.hasError) {
      child = ErrorText(v.error!);
    } else {
      child = const Padding(
        padding: EdgeInsets.symmetric(vertical: LabSpace.s2),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: LabSpace.s4),
      child: LabCard(title: title, trailing: trailing, child: child),
    );
  }
}

/// An [AsyncCard] over one of an integration's `serviceData` providers.
class DataCard<T> extends ConsumerWidget {
  const DataCard({
    super.key,
    required this.title,
    required this.data,
    required this.serviceId,
    required this.builder,
    this.hideWhen,
  });
  final String title;
  final FutureProviderFamily<T, String> data;
  final String serviceId;
  final Widget Function(BuildContext context, WidgetRef ref, T data) builder;
  final bool Function(T data)? hideWhen;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard<T>(
    title: title,
    value: ref.watch(data(serviceId)),
    hideWhen: hideWhen,
    builder: (context, d) => builder(context, ref, d),
  );
}

/// Rows in a card, or [empty] in words when there are none.
class ItemList extends StatelessWidget {
  const ItemList({super.key, required this.rows, required this.empty});
  final List<Widget> rows;
  final String empty;

  @override
  Widget build(BuildContext context) => rows.isEmpty
      ? EmptyNote(empty)
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
}

/// "5 min ago", "Yesterday 14:05", "3 Dec".
String formatAgo(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final ago = n.difference(d);
  if (ago.inMinutes < 1) return 'just now';
  if (ago.inHours < 6) return '${formatDuration(ago)} ago';
  return '${formatDay(d, now: n)} ${formatTime(d)}';
}

/// Why something couldn't load, in the user's terms.
class ErrorText extends StatelessWidget {
  const ErrorText(this.error, {super.key});
  final Object error;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final notReady = error is NotReady;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          notReady ? Icons.key_outlined : Icons.error_outline,
          size: 18,
          color: notReady ? c.inkMuted : c.warn,
        ),
        const SizedBox(width: LabSpace.s2),
        Expanded(
          child: Text(
            describeError(error),
            style: context.labText.body.copyWith(color: c.inkMuted),
          ),
        ),
      ],
    );
  }
}

String describeError(Object e) => switch (e) {
  ApiException(:final message) => message,
  NotReady(:final message) => message,
  _ => '$e',
};

/// A thin progress bar in the brand colour.
class ThinProgress extends StatelessWidget {
  const ThinProgress(this.value, {super.key, this.color});
  final double? value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    return ClipRRect(
      borderRadius: BorderRadius.circular(LabRadius.pill),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 4,
        backgroundColor: c.surfaceRaised,
        color: color ?? c.brand,
      ),
    );
  }
}

/// "Memory ▬▬▬ 62%": how full something is, 0 to 1. Turns amber from 80%
/// and red from 95%.
class UsageBar extends StatelessWidget {
  const UsageBar(this.label, this.value, {super.key, this.text});
  final String label;
  final double value;

  /// Instead of the percentage, e.g. "1.2 TB of 4 TB".
  final String? text;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final t = context.labText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(width: 64, child: Text(label, style: t.caption)),
          Expanded(
            child: ThinProgress(
              value.clamp(0, 1).toDouble(),
              color: value >= .95
                  ? c.down
                  : value >= .8
                  ? c.warn
                  : null,
            ),
          ),
          const SizedBox(width: LabSpace.s2),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 40),
            child: Text(
              text ?? '${(value * 100).round()}%',
              style: t.caption,
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}

/// A list row inside a card: title, caption, trailing widget.
class ItemRow extends StatelessWidget {
  const ItemRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.below,
    this.onTap,
  });
  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;

  /// Under the text, e.g. a progress bar.
  final Widget? below;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: LabSpace.s2),
      child: Row(
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: LabSpace.s3),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: t.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(
                    subtitle!,
                    style: t.caption,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (below != null) ...[
                  const SizedBox(height: LabSpace.s2),
                  below!,
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: LabSpace.s2),
            trailing!,
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      borderRadius: BorderRadius.circular(LabRadius.sm),
      onTap: onTap,
      child: row,
    );
  }
}

/// Muted sentence for an empty list.
class EmptyNote extends StatelessWidget {
  const EmptyNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.labText.body.copyWith(color: context.lab.inkMuted),
  );
}

/// Big numbers in a row (library counts and the like).
class StatRow extends StatelessWidget {
  const StatRow(this.metrics, {super.key});
  final List<Metric> metrics;

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    return Wrap(
      spacing: LabSpace.s6,
      runSpacing: LabSpace.s3,
      children: [
        for (final m in metrics)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(m.value, style: t.metric),
              Text(m.label, style: t.caption),
            ],
          ),
      ],
    );
  }
}

/// A row of action buttons at the top of a service's sections.
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: LabSpace.s4),
    child: Wrap(
      spacing: LabSpace.s2,
      runSpacing: LabSpace.s2,
      children: children,
    ),
  );
}

/// A poster image from a public metadata CDN, with a quiet fallback.
class Poster extends StatelessWidget {
  const Poster(this.url, {super.key, this.width = 44});
  final String? url;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final h = width * 1.5;
    final fallback = Container(
      width: width,
      height: h,
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(LabRadius.sm),
      ),
      child: Icon(Icons.movie_outlined, size: width * .45, color: c.inkMuted),
    );
    final u = url;
    if (u == null || !u.startsWith('https://')) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(LabRadius.sm),
      child: Image.network(
        u,
        width: width,
        height: h,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
        loadingBuilder: (_, child, p) => p == null ? child : fallback,
      ),
    );
  }
}

String formatBytes(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return i == 0
      ? '${v.toInt()} B'
      : '${v.toStringAsFixed(v >= 100 ? 0 : 1)} ${units[i]}';
}

String formatDuration(Duration d) {
  if (d.inDays > 0) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours > 0) {
    final m = d.inMinutes % 60;
    return m == 0 ? '${d.inHours} h' : '${d.inHours} h $m min';
  }
  if (d.inMinutes > 0) return '${d.inMinutes} min';
  return '${d.inSeconds} s';
}

/// "Today", "Tomorrow", "Wed 17 Dec".
String formatDay(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = day.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const mo = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${wd[d.weekday - 1]} ${d.day} ${mo[d.month - 1]}';
}

String formatTime(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Parses .NET "TimeSpan" text like `01:02:03` or `1.02:03:04`.
Duration? parseTimeSpan(String? s) {
  if (s == null || s.isEmpty) return null;
  final m = RegExp(r'^(?:(\d+)\.)?(\d+):(\d+):(\d+)').firstMatch(s);
  if (m == null) return null;
  return Duration(
    days: int.parse(m[1] ?? '0'),
    hours: int.parse(m[2]!),
    minutes: int.parse(m[3]!),
    seconds: int.parse(m[4]!),
  );
}
