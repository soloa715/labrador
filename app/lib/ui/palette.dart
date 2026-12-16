import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../integrations/catalog.dart';
import '../l10n/app_localizations.dart';
import '../state/providers.dart';
import 'community_ui.dart';
import 'discover.dart';
import 'service_detail.dart';
import 'service_editor.dart';

/// Something the command palette can do.
class PaletteItem {
  const PaletteItem(this.label, this.icon, this.run, {this.detail = ''});
  final String label;
  final String detail;
  final IconData icon;
  final void Function(BuildContext context) run;
}

/// How well [query] matches [text]: higher is better, null is no match.
/// Whole-word starts beat letters scattered through the name.
int? paletteScore(String query, String text) {
  final q = query.toLowerCase().trim();
  final t = text.toLowerCase();
  if (q.isEmpty) return 0;
  if (t.startsWith(q)) return 300 - t.length;
  final word = t.indexOf(' $q');
  if (word >= 0) return 200 - word;
  final at = t.indexOf(q);
  if (at >= 0) return 100 - at;
  var i = 0;
  for (final ch in t.split('')) {
    if (i < q.length && ch == q[i]) i++;
  }
  return i == q.length ? 10 : null;
}

/// The keys that open the palette: Ctrl K, and Cmd K on a Mac.
const paletteShortcuts = [
  SingleActivator(LogicalKeyboardKey.keyK, control: true),
  SingleActivator(LogicalKeyboardKey.keyK, meta: true),
];

/// Tabs by name, for the palette. Set by the shell.
typedef GoToTab = void Function(int index);

List<PaletteItem> paletteItems(
  WidgetRef ref, {
  String Function(String tab) goToLabel = _goTo,
  required GoToTab go,
  required List<(String, IconData)> tabs,
  List<PaletteItem> extra = const [],
}) {
  final cfg = ref.read(configProvider);
  final health = ref.read(healthProvider);
  return [
    for (final s in cfg.services)
      PaletteItem(
        s.name,
        Icons.apps,
        (c) => openServiceDetail(c, s.id),
        detail: [
          manifestFor(s.integrationId).name,
          if (health[s.id] case final h?) h.health.name,
        ].join(' · '),
      ),
    for (final (i, (label, icon)) in tabs.indexed)
      PaletteItem(goToLabel(label), icon, (_) => go(i), detail: 'Tab'),
    PaletteItem(
      'Add a service',
      Icons.add,
      (c) => openServiceEditor(c),
      detail: 'Action',
    ),
    PaletteItem(
      'Find services on my network',
      Icons.radar,
      openDiscovery,
      detail: 'Action',
    ),
    PaletteItem(
      'Browse community apps',
      Icons.travel_explore,
      openCommunity,
      detail: 'Action',
    ),
    ...extra,
  ];
}

String _goTo(String tab) => 'Go to $tab';

/// Ctrl/Cmd K: type to find a service, tab or action and press Enter.
Future<void> showCommandPalette(
  BuildContext context,
  List<PaletteItem> items,
) async {
  final chosen = await showDialog<PaletteItem>(
    context: context,
    builder: (_) => _Palette(items: items),
  );
  if (chosen != null && context.mounted) chosen.run(context);
}

class _Palette extends StatefulWidget {
  const _Palette({required this.items});
  final List<PaletteItem> items;

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  String _q = '';
  int _sel = 0;

  List<PaletteItem> get _shown {
    final scored = [
      for (final (i, it) in widget.items.indexed)
        if (paletteScore(_q, '${it.label} ${it.detail}') case final s?)
          (s, i, it),
    ]..sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2 - b.$2);
    return [for (final (_, _, it) in scored.take(12)) it];
  }

  void _move(int by) {
    final n = _shown.length;
    if (n == 0) return;
    setState(() => _sel = (_sel + by) % n);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final t = context.labText;
    final c = context.lab;
    return Dialog(
      alignment: const Alignment(0, -0.6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(LabSpace.s3),
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      _move(1),
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      _move(-1),
                },
                child: TextField(
                  key: const ValueKey('paletteField'),
                  autofocus: true,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: L.of(context).searchHint,
                  ),
                  onChanged: (v) => setState(() {
                    _q = v;
                    _sel = 0;
                  }),
                  onSubmitted: (_) {
                    if (shown.isNotEmpty) {
                      Navigator.of(context).pop(shown[_sel]);
                    }
                  },
                ),
              ),
            ),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(LabSpace.s4),
                child: Text(L.of(context).searchNothing(_q), style: t.caption),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final (i, it) in shown.indexed)
                    ListTile(
                      key: ValueKey('palette-${it.label}'),
                      selected: i == _sel,
                      selectedTileColor: c.surfaceRaised,
                      leading: Icon(it.icon),
                      title: Text(it.label),
                      subtitle: it.detail.isEmpty ? null : Text(it.detail),
                      onTap: () => Navigator.of(context).pop(it),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
