import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/providers.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

/// One Home Assistant entity, from `/api/states`.
class HaEntity {
  const HaEntity({
    required this.id,
    required this.state,
    this.attributes = const {},
  });
  factory HaEntity.fromJson(Map<String, Object?> j) => HaEntity(
    id: j.str('entity_id'),
    state: j.str('state'),
    attributes: j.obj('attributes'),
  );

  final String id;
  final String state;
  final Map<String, Object?> attributes;

  String get domain => id.split('.').first;
  String get name => attributes.strOrNull('friendly_name') ?? id;
  bool get unavailable => state == 'unavailable' || state == 'unknown';

  /// Domains with an on/off switch.
  static const toggles = {
    'light',
    'switch',
    'fan',
    'input_boolean',
    'automation',
    'siren',
    'humidifier',
    'remote',
  };

  /// Domains Labrador can control, in the order the entity list shows them.
  static const controllable = [
    'light',
    'switch',
    'fan',
    'cover',
    'lock',
    'climate',
    'media_player',
    'scene',
    'script',
    'button',
    'input_boolean',
    'automation',
    'siren',
    'humidifier',
    'remote',
  ];

  bool get isOn => state == 'on' || state == 'open' || state == 'unlocked';

  /// The state in words, with its unit.
  String get stateText {
    if (unavailable) return 'Unavailable';
    final unit = attributes.strOrNull('unit_of_measurement');
    return switch (domain) {
      'climate' => [
        _cap(state),
        if (attributes['current_temperature'] != null)
          'now ${attributes['current_temperature']}°',
        if (attributes['temperature'] != null)
          'set ${attributes['temperature']}°',
      ].join(' · '),
      'scene' ||
      'script' ||
      'button' => domain == 'script' && state == 'on' ? 'Running' : '',
      _ => unit == null ? _cap(state.replaceAll('_', ' ')) : '$state $unit',
    };
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

class HomeAssistantClient {
  HomeAssistantClient(this.api);
  final ServiceApi api;

  Future<Map<String, Object?>> config() async =>
      (await api.get('/api/config')).asMap;

  Future<List<HaEntity>> states() async => [
    for (final e in (await api.get('/api/states')).asList)
      HaEntity.fromJson(e.asMap),
  ];

  /// Calls a service, e.g. `light.turn_on`, on one entity.
  Future<void> call(
    String domain,
    String service,
    String entityId, [
    Map<String, Object?> data = const {},
  ]) => api.post(
    '/api/services/$domain/$service',
    body: {'entity_id': entityId, ...data},
  );
}

/// Home Assistant: entities with controls, pinned to Home.
class HomeAssistantIntegration extends Integration {
  HomeAssistantIntegration();

  @override
  String get id => 'home-assistant';

  static const pinKey = 'pinnedEntities';

  late final statesData = serviceData(
    (api) => HomeAssistantClient(api).states(),
    poll: const Duration(seconds: 10),
  );
  late final configData = serviceData(
    (api) => HomeAssistantClient(api).config(),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final all = await HomeAssistantClient(api).states();
    int count(bool Function(HaEntity) f) => all.where(f).length;
    final unlocked = count((e) => e.domain == 'lock' && e.state == 'unlocked');
    return [
      Metric(
        '${count((e) => e.domain == 'light' && e.state == 'on')}',
        'Lights on',
      ),
      if (unlocked > 0) Metric('$unlocked', 'Unlocked'),
      Metric('${all.length}', 'Entities'),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    ActionBar(
      children: [
        Builder(
          builder: (context) => FilledButton.icon(
            key: const ValueKey('haAllEntities'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EntitiesScreen(ha: this, serviceId: s.id),
              ),
            ),
            icon: const Icon(Icons.list),
            label: const Text('All entities'),
          ),
        ),
      ],
    ),
    PinnedEntitiesCard(ha: this, serviceId: s.id, title: 'Pinned'),
    _SummaryCard(ha: this, serviceId: s.id),
  ];

  @override
  Widget? homeCard(ServiceInstance s) => s.stringList(pinKey).isEmpty
      ? null
      : PinnedEntitiesCard(
          key: ValueKey('haPinned-${s.id}'),
          ha: this,
          serviceId: s.id,
          title: s.name,
        );
}

/// Pins and unpins an entity for Home.
Future<void> togglePin(WidgetRef ref, String serviceId, String entityId) async {
  final s = ref
      .read(configProvider)
      .services
      .firstWhere((e) => e.id == serviceId);
  final pins = s.stringList(HomeAssistantIntegration.pinKey);
  final next = pins.contains(entityId)
      ? (pins..remove(entityId))
      : [...pins, entityId];
  await ref
      .read(configProvider.notifier)
      .upsertService(
        s.copyWith(
          options: {...s.options, HomeAssistantIntegration.pinKey: next},
        ),
      );
}

class PinnedEntitiesCard extends ConsumerWidget {
  const PinnedEntitiesCard({
    super.key,
    required this.ha,
    required this.serviceId,
    required this.title,
  });
  final HomeAssistantIntegration ha;
  final String serviceId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pins = ref.watch(
      configProvider.select(
        (c) =>
            c.services
                .where((s) => s.id == serviceId)
                .firstOrNull
                ?.stringList(HomeAssistantIntegration.pinKey) ??
            const <String>[],
      ),
    );
    return AsyncCard<List<HaEntity>>(
      title: title,
      value: ref.watch(ha.statesData(serviceId)),
      builder: (context, all) {
        if (pins.isEmpty) {
          return const EmptyNote(
            'Pin lights, switches, locks and scenes from All entities to control them here and on Home.',
          );
        }
        final byId = {for (final e in all) e.id: e};
        return Column(
          children: [
            for (final id in pins)
              if (byId[id] case final e?)
                EntityRow(entity: e, serviceId: serviceId)
              else
                ItemRow(title: id, subtitle: 'Not found in Home Assistant'),
          ],
        );
      },
    );
  }
}

class _SummaryCard extends ConsumerWidget {
  const _SummaryCard({required this.ha, required this.serviceId});
  final HomeAssistantIntegration ha;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.watch(ha.configData(serviceId)).value;
    return AsyncCard<List<HaEntity>>(
      title: cfg?.strOrNull('location_name') ?? 'Home',
      value: ref.watch(ha.statesData(serviceId)),
      builder: (context, all) {
        int n(bool Function(HaEntity) f) => all.where(f).length;
        final unavailable = n((e) => e.unavailable && e.domain != 'scene');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StatRow([
              Metric(
                '${n((e) => e.domain == 'light' && e.state == 'on')}',
                'Lights on',
              ),
              Metric(
                '${n((e) => e.domain == 'lock' && e.state == 'unlocked')}',
                'Unlocked',
              ),
              Metric(
                '${n((e) => e.domain == 'cover' && e.state == 'open')}',
                'Open covers',
              ),
              Metric('${all.length}', 'Entities'),
            ]),
            if (unavailable > 0 || cfg != null) ...[
              const SizedBox(height: LabSpace.s3),
              Text(
                [
                  if (cfg != null) 'Home Assistant ${cfg.str('version')}',
                  if (unavailable > 0) '$unavailable unavailable',
                ].join(' · '),
                style: context.labText.caption,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// One entity with the control that fits its domain.
class EntityRow extends ConsumerWidget {
  const EntityRow({
    super.key,
    required this.entity,
    required this.serviceId,
    this.pinned,
  });
  final HaEntity entity;
  final String serviceId;

  /// Shows a pin button when not null.
  final bool? pinned;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = entity;
    final c = context.lab;
    Future<void> call(
      String service, {
      String? done,
      Map<String, Object?> data = const {},
      String? domain,
    }) => runAction(
      context,
      ref,
      serviceId,
      (api) =>
          HomeAssistantClient(api)
              .call(domain ?? e.domain, service, e.id, data),
      done: done ?? '${e.name}: done',
    );

    final Widget? control = e.unavailable
        ? null
        : switch (e.domain) {
            _ when HaEntity.toggles.contains(e.domain) => Switch(
              key: ValueKey('ha-${e.id}'),
              value: e.state == 'on',
              onChanged: (v) => call(
                v ? 'turn_on' : 'turn_off',
                done: '${e.name} ${v ? 'on' : 'off'}',
              ),
            ),
            'cover' => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Open',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: () =>
                      call('open_cover', done: 'Opening ${e.name}'),
                ),
                IconButton(
                  tooltip: 'Stop',
                  icon: const Icon(Icons.stop),
                  onPressed: () =>
                      call('stop_cover', done: 'Stopped ${e.name}'),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.arrow_downward),
                  onPressed: () =>
                      call('close_cover', done: 'Closing ${e.name}'),
                ),
              ],
            ),
            'lock' =>
              e.state == 'locked'
                  ? OutlinedButton(
                      key: ValueKey('ha-${e.id}'),
                      onPressed: () async {
                        final ok = await confirm(
                          context,
                          title: 'Unlock ${e.name}?',
                          body: 'The lock opens right away.',
                          action: 'Unlock',
                        );
                        if (ok && context.mounted) {
                          await call('unlock', done: '${e.name} unlocked');
                        }
                      },
                      child: const Text('Unlock'),
                    )
                  : FilledButton(
                      key: ValueKey('ha-${e.id}'),
                      onPressed: () => call('lock', done: '${e.name} locked'),
                      child: const Text('Lock'),
                    ),
            'scene' || 'script' => FilledButton(
              key: ValueKey('ha-${e.id}'),
              onPressed: () => call('turn_on', done: '${e.name} started'),
              child: Text(e.domain == 'scene' ? 'Activate' : 'Run'),
            ),
            'button' => FilledButton(
              key: ValueKey('ha-${e.id}'),
              onPressed: () => call('press', done: '${e.name} pressed'),
              child: const Text('Press'),
            ),
            'media_player' when e.state != 'off' => IconButton(
              tooltip: e.state == 'playing' ? 'Pause' : 'Play',
              icon: Icon(e.state == 'playing' ? Icons.pause : Icons.play_arrow),
              onPressed: () => call('media_play_pause', done: e.name),
            ),
            'climate' when e.attributes['temperature'] is num => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (delta, icon) in const [
                  (-0.5, Icons.remove),
                  (0.5, Icons.add),
                ])
                  IconButton(
                    tooltip: delta < 0 ? 'Cooler' : 'Warmer',
                    icon: Icon(icon),
                    onPressed: () {
                      final t = (e.attributes['temperature'] as num) + delta;
                      call(
                        'set_temperature',
                        data: {'temperature': t},
                        done: '${e.name} set to $t°',
                      );
                    },
                  ),
              ],
            ),
            _ => null,
          };

    return ItemRow(
      leading: Icon(
        _icon(e),
        size: 20,
        color: e.isOn && !e.unavailable ? c.brandText : c.inkMuted,
      ),
      title: e.name,
      subtitle: e.stateText,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?control,
          if (pinned != null)
            IconButton(
              key: ValueKey('pin-${e.id}'),
              tooltip: pinned! ? 'Unpin from Home' : 'Pin to Home',
              icon: Icon(pinned! ? Icons.push_pin : Icons.push_pin_outlined),
              color: pinned! ? c.brandText : c.inkMuted,
              onPressed: () => togglePin(ref, serviceId, e.id),
            ),
        ],
      ),
    );
  }

  static IconData _icon(HaEntity e) => switch (e.domain) {
    'light' => Icons.lightbulb_outline,
    'switch' => Icons.toggle_on_outlined,
    'fan' => Icons.air,
    'cover' => Icons.blinds_outlined,
    'lock' => e.state == 'locked' ? Icons.lock_outline : Icons.lock_open,
    'climate' => Icons.thermostat,
    'media_player' => Icons.speaker_outlined,
    'scene' => Icons.palette_outlined,
    'script' => Icons.play_circle_outline,
    'automation' => Icons.auto_mode,
    'button' => Icons.radio_button_checked,
    'sensor' => Icons.sensors,
    'binary_sensor' => Icons.sensors,
    'person' || 'device_tracker' => Icons.person_outline,
    'camera' => Icons.videocam_outlined,
    'vacuum' => Icons.cleaning_services_outlined,
    'weather' => Icons.cloud_outlined,
    _ => Icons.circle_outlined,
  };
}

/// Every entity, grouped by domain (controllable first), with a filter
/// and pins.
class EntitiesScreen extends ConsumerStatefulWidget {
  const EntitiesScreen({super.key, required this.ha, required this.serviceId});
  final HomeAssistantIntegration ha;
  final String serviceId;

  @override
  ConsumerState<EntitiesScreen> createState() => _EntitiesScreenState();
}

class _EntitiesScreenState extends ConsumerState<EntitiesScreen> {
  String _filter = '';
  bool _controllableOnly = true;

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(widget.ha.statesData(widget.serviceId));
    final pins = ref.watch(
      configProvider.select(
        (c) =>
            c.services
                .where((s) => s.id == widget.serviceId)
                .firstOrNull
                ?.stringList(HomeAssistantIntegration.pinKey) ??
            const <String>[],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Entities')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(LabSpace.s4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('haFilter'),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Filter by name or entity id',
                    ),
                    onChanged: (t) => setState(() => _filter = t.toLowerCase()),
                  ),
                ),
                const SizedBox(width: LabSpace.s3),
                FilterChip(
                  label: const Text('Controls'),
                  selected: _controllableOnly,
                  onSelected: (v) => setState(() => _controllableOnly = v),
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (v) {
              AsyncValue(:final value?) => _list(value, pins),
              AsyncValue(:final error?) => Padding(
                padding: const EdgeInsets.all(LabSpace.s4),
                child: ErrorText(error),
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }

  Widget _list(List<HaEntity> all, List<String> pins) {
    final t = context.labText;
    final shown = all.where((e) {
      if (_controllableOnly && !HaEntity.controllable.contains(e.domain)) {
        return false;
      }
      return _filter.isEmpty ||
          e.name.toLowerCase().contains(_filter) ||
          e.id.contains(_filter);
    }).toList();
    int rank(String d) {
      final i = HaEntity.controllable.indexOf(d);
      return i < 0 ? 100 : i;
    }

    shown.sort((a, b) {
      final r = rank(a.domain).compareTo(rank(b.domain));
      if (r != 0) return r;
      final d = a.domain.compareTo(b.domain);
      return d != 0 ? d : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    if (shown.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(LabSpace.s4),
        child: EmptyNote('No entities match.'),
      );
    }
    final rows = <Widget>[];
    String? domain;
    for (final e in shown) {
      if (e.domain != domain) {
        domain = e.domain;
        rows.add(
          Padding(
            padding: const EdgeInsets.only(
              top: LabSpace.s4,
              bottom: LabSpace.s1,
            ),
            child: Text(
              domain.replaceAll('_', ' ').toUpperCase(),
              style: t.caption.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        );
      }
      rows.add(
        EntityRow(
          entity: e,
          serviceId: widget.serviceId,
          pinned: pins.contains(e.id),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        LabSpace.s4,
        0,
        LabSpace.s4,
        LabSpace.s6,
      ),
      children: rows,
    );
  }
}
