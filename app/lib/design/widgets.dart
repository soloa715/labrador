import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A service's health as the design system states it: icon plus word,
/// never colour alone.
enum Health { healthy, degraded, down, unknown }

/// StatusPill (design/system/components/StatusPill).
class StatusPill extends StatelessWidget {
  const StatusPill(this.health, {super.key, this.label});
  final Health health;

  /// Overrides the word (e.g. "Needs key"). The icon and colour stay.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final (color, icon, word) = switch (health) {
      Health.healthy => (c.ok, Icons.check_rounded, 'Healthy'),
      Health.degraded => (c.warn, Icons.warning_amber_rounded, 'Degraded'),
      Health.down => (c.down, Icons.close_rounded, 'Down'),
      Health.unknown => (c.inkMuted, Icons.remove_rounded, 'Unknown'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(LabRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: LabSpace.s1),
          Text(
            label ?? word,
            style: context.labText.caption.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// The tailnet chip: the only place besides the Network screen that uses
/// tailnet blue. Shows how the app reaches the lab right now.
class TailnetChip extends StatelessWidget {
  const TailnetChip({
    super.key,
    required this.label,
    required this.connected,
    this.onTap,
  });
  final String label;
  final bool connected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final color = connected ? c.tailnet : c.inkMuted;
    final chip = DecoratedBox(
      decoration: ShapeDecoration(
        color: c.surfaceRaised,
        shape: StadiumBorder(
          side: BorderSide(
            color: connected ? c.tailnet.withValues(alpha: .4) : c.line,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: connected ? color : Colors.transparent,
                shape: BoxShape.circle,
                border: Border.all(color: color, width: 1.5),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: context.labText.label.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return chip;
    // The chip stays small; the area you can tap is 48 high, as touch
    // guidelines ask.
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: chip,
          ),
        ),
      ),
    );
  }
}

/// A square badge with the service's initials, until integrations ship
/// logos (Phase 2).
class ServiceLogo extends StatelessWidget {
  const ServiceLogo({super.key, required this.name, this.size = 24});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final words = name
        .trim()
        .split(RegExp(r'[\s\-_]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final initials = words.isEmpty
        ? '?'
        : words.length == 1
        ? words.first.substring(0, words.first.length.clamp(1, 2))
        : '${words[0][0]}${words[1][0]}';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(LabRadius.sm),
        border: Border.all(color: c.line),
      ),
      child: Text(
        initials.toUpperCase(),
        style: context.labText.caption.copyWith(
          color: c.ink,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.42,
          height: 1,
        ),
      ),
    );
  }
}

/// One live number on a tile: metric in mono, caption under it.
class Metric {
  const Metric(this.value, this.label);
  final String value;
  final String label;
}

/// ServiceTile (design/system/components/ServiceTile).
class ServiceTile extends StatefulWidget {
  const ServiceTile({
    super.key,
    required this.name,
    required this.health,
    this.healthLabel,
    this.subtitle,
    this.metrics = const [],
    this.action,
    this.onTap,
    this.onSecondary,
  });
  final String name;
  final Health health;
  final String? healthLabel;
  final String? subtitle;
  final List<Metric> metrics;

  /// The one quick action, e.g. an "Open" button.
  final Widget? action;
  final VoidCallback? onTap;

  /// Long-press or right-click: the menu with "Open web UI", "Edit"…
  final void Function(Offset globalPosition)? onSecondary;

  @override
  State<ServiceTile> createState() => _ServiceTileState();
}

class _ServiceTileState extends State<ServiceTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    final t = context.labText;
    Offset last = Offset.zero;
    // Screen readers hear the name and state on the tile, which also
    // carries the long-press menu.
    return Semantics(
      container: true,
      label: '${widget.name}, ${widget.healthLabel ?? widget.health.name}',
      onLongPressHint: widget.onSecondary == null ? null : 'More actions',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onSecondaryTapUp: widget.onSecondary == null
              ? null
              : (d) => widget.onSecondary!(d.globalPosition),
          onLongPressStart: widget.onSecondary == null
              ? null
              : (d) => last = d.globalPosition,
          onLongPress: widget.onSecondary == null
              ? null
              : () => widget.onSecondary!(last),
          child: Material(
            color: _hover ? c.surfaceRaised : c.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(LabRadius.md),
              side: BorderSide(color: c.line),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(LabRadius.md),
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.all(LabSpace.s4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        ServiceLogo(name: widget.name),
                        const SizedBox(width: LabSpace.s2),
                        Expanded(
                          child: Text(
                            widget.name,
                            style: t.label,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: LabSpace.s2),
                        StatusPill(widget.health, label: widget.healthLabel),
                      ],
                    ),
                    if (widget.subtitle != null) ...[
                      const SizedBox(height: LabSpace.s2),
                      Text(
                        widget.subtitle!,
                        style: t.caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (widget.metrics.isNotEmpty) ...[
                      const SizedBox(height: LabSpace.s3),
                      Row(
                        children: [
                          for (final m in widget.metrics)
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    m.value,
                                    style: t.metric,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(m.label, style: t.caption),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (widget.action != null) ...[
                      const SizedBox(height: LabSpace.s3),
                      widget.action!,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A plain surface card with a title row, used for sections.
class LabCard extends StatelessWidget {
  const LabCard({
    super.key,
    this.title,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(LabSpace.s4),
    this.accent,
  });
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;

  /// Border colour for a card that needs attention (e.g. down).
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    // Material (not a decorated box) so list tiles and ink inside paint.
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(LabRadius.md),
        side: BorderSide(color: accent ?? c.line),
      ),
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title != null) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title!,
                      style: context.labText.label.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
              const SizedBox(height: LabSpace.s3),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

/// Danger button: `down` text on surface. Use behind a confirmation.
class DangerButton extends StatelessWidget {
  const DangerButton({super.key, required this.onPressed, required this.child});
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        backgroundColor: c.surface,
        foregroundColor: c.down,
        side: BorderSide(color: c.line),
      ),
      onPressed: onPressed,
      child: child,
    );
  }
}

/// Asks before anything that stops, deletes or forgets.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        DangerButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// The Labrador mark: a gold rounded square with an "L" cut, drawn in code
/// so it scales on every platform.
class LabradorMark extends StatelessWidget {
  const LabradorMark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.lab;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.brand,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Text(
        'L',
        style: TextStyle(
          fontFamily: LabFonts.display,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.62,
          height: 1,
          color: c.onBrand,
        ),
      ),
    );
  }
}
