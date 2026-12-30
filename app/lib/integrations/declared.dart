/// Integrations written as data: a JSON file per app, so anyone can add
/// one without writing Dart. See docs/integrations.md for the format.
///
/// Files come from assets/integrations/ (shipped with the app; add one
/// with a pull request) and from the `integrations` folder in Labrador's
/// app-support directory (your own, no rebuild needed).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/widgets.dart' show Metric;
import '../model/service.dart';
import '../state/services.dart';
import 'api.dart';
import 'catalog.dart';
import 'integration.dart';
import 'registry.dart';
import 'ui.dart';

/// How a number from the API is shown.
enum StatFormat { number, bytes, percent, percent100, seconds, text }

class DeclaredStat {
  const DeclaredStat({
    required this.label,
    required this.path,
    required this.field,
    this.format = StatFormat.number,
  });
  final String label;

  /// Request path, with any fixed query (`/api/v2?cmd=get_activity`).
  final String path;

  /// Dotted path into the JSON; `length` counts a list or object, `sum`
  /// adds up its numbers.
  final String field;
  final StatFormat format;

  factory DeclaredStat.fromJson(Map<String, Object?> j) => DeclaredStat(
    label: _req(j, 'label'),
    path: _path(_req(j, 'path')),
    field: j['field'] as String? ?? '',
    format: StatFormat.values.byName(j['format'] as String? ?? 'number'),
  );
}

class DeclaredAction {
  const DeclaredAction({
    required this.label,
    required this.method,
    required this.path,
    this.body,
    this.confirm,
  });
  final String label;
  final String method;
  final String path;
  final Object? body;

  /// Asked before running, when set.
  final String? confirm;

  factory DeclaredAction.fromJson(Map<String, Object?> j) {
    final method = (j['method'] as String? ?? 'POST').toUpperCase();
    if (!const {'GET', 'POST', 'PUT', 'PATCH', 'DELETE'}.contains(method)) {
      throw FormatException('action method $method');
    }
    return DeclaredAction(
      label: _req(j, 'label'),
      method: method,
      path: _path(_req(j, 'path')),
      body: j['body'],
      confirm: j['confirm'] as String?,
    );
  }
}

String _req(Map<String, Object?> j, String k) {
  final v = j[k];
  if (v is! String || v.isEmpty) throw FormatException('"$k" is required');
  return v;
}

String _path(String p) {
  if (!p.startsWith('/') || p.contains('://')) {
    throw FormatException('paths start with / and stay on the app ($p)');
  }
  return p;
}

/// Reads [field] from decoded JSON: dotted keys, list indexes, and
/// `length` for a list's size.
Object? readField(Object? json, String field) {
  if (field.isEmpty) return json; // the whole body (a bare number or text)
  // Go apps answer `null` for an empty list.
  if (json == null && field == 'length') return 0;
  Object? cur = json;
  for (final part in field.split('.')) {
    // `length` counts a list or an object's keys; `sum` adds up its numbers.
    if ((cur is List || cur is Map) && (part == 'length' || part == 'sum')) {
      if (cur is Map && cur.containsKey(part)) {
        cur = cur[part];
        continue;
      }
      final items = cur is Map ? cur.values : cur as List;
      cur = part == 'length'
          ? items.length
          : items.whereType<num>().fold<num>(0, (a, b) => a + b);
      continue;
    }
    if (cur is List) {
      final i = int.tryParse(part);
      if (i == null || i < 0 || i >= cur.length) return null;
      cur = cur[i];
    } else if (cur is Map) {
      cur = cur[part];
    } else {
      return null;
    }
  }
  return cur;
}

String formatStat(Object? v, StatFormat f) {
  if (v == null) return '–';
  final n = v is num ? v : num.tryParse('$v');
  if (f == StatFormat.text || n == null) return '$v';
  return switch (f) {
    StatFormat.bytes => formatBytes(n),
    StatFormat.percent => '${(n * 100).toStringAsFixed(n < 0.1 ? 1 : 0)}%',
    StatFormat.percent100 => '${n.toStringAsFixed(n < 10 ? 1 : 0)}%',
    StatFormat.seconds => formatDuration(Duration(seconds: n.round())),
    _ =>
      n is int || n == n.roundToDouble()
          ? '${n.round()}'
          : n.toStringAsFixed(1),
  };
}

/// One declared app: its manifest (for discovery, health, the editor and
/// the Labrador server) and its numbers and buttons.
class DeclaredIntegration extends Integration {
  DeclaredIntegration(
    this.manifest, {
    this.stats = const [],
    this.actions = const [],
  });

  final IntegrationManifest manifest;
  final List<DeclaredStat> stats;
  final List<DeclaredAction> actions;

  @override
  String get id => manifest.id;

  late final statsData = serviceData(
    (api) => values(api),
    poll: const Duration(minutes: 1),
  );

  /// Every stat's value, one request per distinct path.
  Future<List<Metric>> values(ServiceApi api) async {
    final paths = {for (final s in stats) s.path};
    final bodies = Map.fromIterables(
      paths,
      await Future.wait([for (final p in paths) api.get(p)]),
    );
    return [
      for (final s in stats)
        Metric(
          formatStat(readField(bodies[s.path], s.field), s.format),
          s.label,
        ),
    ];
  }

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    if (stats.isEmpty) return const [];
    final shown = DeclaredIntegration(manifest, stats: stats.take(3).toList());
    return shown.values(api);
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    if (actions.isNotEmpty) _Actions(d: this, service: s),
    if (stats.isNotEmpty) _Stats(d: this, serviceId: s.id),
  ];

  /// Parses one file. Throws [FormatException] saying what's wrong.
  factory DeclaredIntegration.fromJson(Map<String, Object?> j) {
    final id = _req(j, 'id');
    if (!RegExp(r'^[a-z0-9][a-z0-9-]*$').hasMatch(id)) {
      throw FormatException('id "$id": lower-case letters, digits and -');
    }
    final auth = (j['auth'] as Map?)?.cast<String, Object?>() ?? const {};
    final kind = switch (auth['type'] as String? ?? 'none') {
      'none' => AuthKind.none,
      'header' => AuthKind.header,
      'bearer' => AuthKind.bearer,
      'apiKeyHeader' => AuthKind.apiKeyHeader,
      'query' => AuthKind.apiKeyQuery,
      'basic' => AuthKind.basic,
      final t => throw FormatException('auth type "$t"'),
    };
    if (kind == AuthKind.header && auth['header'] is! String) {
      throw const FormatException('auth type "header" needs "header"');
    }
    final version = (j['version'] as Map?)?.cast<String, Object?>();
    final m = IntegrationManifest(
      id: id,
      name: _req(j, 'name'),
      category: Category.values.byName(j['category'] as String? ?? 'other'),
      ports: [for (final p in j['ports'] as List? ?? const []) p as int],
      https: j['https'] as bool? ?? false,
      fingerprints: [
        for (final f in (j['fingerprints'] as List? ?? const []).cast<Map>())
          if (f['title'] case final String t)
            Fingerprint.title(t, path: f['path'] as String? ?? '/')
          else
            Fingerprint(
              path: f['path'] as String? ?? '/',
              contains: f['contains'] as String,
              field: FpField.values.byName(f['in'] as String? ?? 'body'),
            ),
      ],
      healthPath: _path(j['health'] as String? ?? '/'),
      version: version == null
          ? null
          : VersionProbe(
              _path(_req(version, 'path')),
              _req(version, 'field'),
              needsAuth: version['needsAuth'] as bool? ?? false,
            ),
      auth: kind,
      authHeader: auth['header'] as String?,
      authPrefix: auth['prefix'] as String? ?? '',
      authQuery: auth['query'] as String? ?? 'apikey',
      usernameLabel: kind == AuthKind.basic
          ? auth['usernameLabel'] as String? ?? 'User name'
          : null,
      secretLabel: auth['label'] as String? ?? 'API key',
      authHint: auth['hint'] as String?,
      // `"web": false` for an API with no web page (Ollama).
      webPath: j['web'] is String ? _path(j['web'] as String) : '/',
      hasWebUi: j['web'] != false,
      level: (j['actions'] as List?)?.isNotEmpty == true ? 3 : 2,
    );
    return DeclaredIntegration(
      m,
      stats: [
        for (final s in (j['stats'] as List? ?? const []).cast<Map>())
          DeclaredStat.fromJson(s.cast()),
      ],
      actions: [
        for (final a in (j['actions'] as List? ?? const []).cast<Map>())
          DeclaredAction.fromJson(a.cast()),
      ],
    );
  }
}

/// Loads every declared integration and adds it to the catalogue and the
/// registry. A broken file is skipped and reported in [problems].
Future<List<String>> loadDeclared({
  required Future<List<(String, String)>> Function() files,
}) async {
  final problems = <String>[];
  final found = <DeclaredIntegration>[];
  for (final (name, text) in await files()) {
    try {
      found.add(
        DeclaredIntegration.fromJson(
          (jsonDecode(text) as Map).cast<String, Object?>(),
        ),
      );
    } catch (e) {
      problems.add('$name: $e');
    }
  }
  addToCatalog(found.map((d) => d.manifest));
  for (final d in found) {
    if (catalog.contains(d.manifest)) register(d);
  }
  return problems;
}

/// The JSON files in [dir], if it exists.
Future<List<(String, String)>> filesIn(Directory dir) async => [
  if (await dir.exists())
    await for (final f in dir.list())
      if (f is File && f.path.endsWith('.json'))
        (f.uri.pathSegments.last, await f.readAsString()),
];

class _Stats extends ConsumerWidget {
  const _Stats({required this.d, required this.serviceId});
  final DeclaredIntegration d;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard<List<Metric>>(
    title: 'Numbers',
    value: ref.watch(d.statsData(serviceId)),
    builder: (context, m) => StatRow(m),
  );
}

class _Actions extends ConsumerWidget {
  const _Actions({required this.d, required this.service});
  final DeclaredIntegration d;
  final ServiceInstance service;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ActionBar(
    children: [
      for (final (i, a) in d.actions.indexed)
        OutlinedButton(
          key: ValueKey('declared-${d.id}-$i'),
          onPressed: () async {
            if (a.confirm != null) {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text(a.label),
                  content: Text(a.confirm!),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: Text(a.label),
                    ),
                  ],
                ),
              );
              if (ok != true || !context.mounted) return;
            }
            await runAction(
              context,
              ref,
              service.id,
              (api) => api
                  .send(
                    a.method,
                    a.path,
                    text: a.body == null ? null : jsonEncode(a.body),
                    contentType: a.body == null ? null : 'application/json',
                  )
                  .then(ServiceApi.check),
              done: '${a.label}: done',
            );
            ref.invalidate(d.statsData(service.id));
          },
          child: Text(a.label),
        ),
    ],
  );
}
