import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../workloads_ui.dart';

/// Docker Engine API: containers, start/stop/restart, logs. Used directly
/// (through a socket proxy) and through Portainer, which forwards the same
/// API under `/api/endpoints/<id>/docker`.
class DockerClient {
  DockerClient(this.api, {this.prefix = '', this.group});
  final ServiceApi api;
  final String prefix;

  /// Shown as the workload's group when there's no compose project.
  final String? group;

  Future<List<Workload>> containers({
    Map<String, Object?> ref = const {},
  }) async => [
    for (final c in (await api.get(
      '$prefix/containers/json',
      query: {'all': 1},
    )).asList)
      _workload(c.asMap, ref),
  ];

  Workload _workload(Map<String, Object?> c, Map<String, Object?> ref) {
    final names = c.list('Names');
    final name = names.isEmpty
        ? c.str('Id').substring(0, 12)
        : '${names.first}'.replaceFirst('/', '');
    final state = c.str('State');
    final status = c.str('Status');
    final running = state == 'running';
    final health = RegExp(r'\((healthy|unhealthy|health: starting)\)')
        .firstMatch(status)?[1]
        ?.replaceFirst('health: ', '');
    final project = c.obj('Labels').strOrNull('com.docker.compose.project');
    return Workload(
      id: c.str('Id'),
      name: name,
      kind: WorkloadKind.container,
      running: running,
      state: status.isEmpty ? state : status,
      group: [?group, ?project].join(' · ').isEmpty
          ? null
          : [?group, ?project].join(' · '),
      detail: c.str('Image'),
      health: health,
      actions: running
          ? {WorkloadAction.restart, WorkloadAction.stop}
          : {WorkloadAction.start},
      ref: ref,
    );
  }

  Future<void> act(String id, WorkloadAction a) async {
    final verb = switch (a) {
      WorkloadAction.start => 'start',
      WorkloadAction.stop || WorkloadAction.shutdown => 'stop',
      WorkloadAction.restart ||
      WorkloadAction.reboot ||
      WorkloadAction.redeploy => 'restart',
    };
    try {
      await api.post('$prefix/containers/$id/$verb');
    } on ApiException catch (e) {
      // 304: already in that state.
      if (e.status != 304) rethrow;
    }
  }

  Future<String> logs(String id, {int tail = 300}) async {
    final bytes = await api.getBytes(
      '$prefix/containers/$id/logs',
      query: {'stdout': 1, 'stderr': 1, 'tail': tail},
    );
    return demux(bytes);
  }

  /// Docker multiplexes stdout and stderr into frames with an 8-byte
  /// header (stream, 0, 0, 0, size as big-endian u32) unless the container
  /// has a TTY, in which case the log is plain text.
  static String demux(List<int> b) {
    final framed =
        b.length >= 8 && b[0] <= 2 && b[1] == 0 && b[2] == 0 && b[3] == 0;
    if (!framed) return utf8.decode(b, allowMalformed: true);
    final out = <int>[];
    var i = 0;
    while (i + 8 <= b.length) {
      final size =
          (b[i + 4] << 24) | (b[i + 5] << 16) | (b[i + 6] << 8) | b[i + 7];
      final end = (i + 8 + size).clamp(0, b.length);
      out.addAll(b.sublist(i + 8, end));
      i = end;
    }
    return utf8.decode(out, allowMalformed: true);
  }
}

/// Docker Engine, reached through a socket proxy.
class DockerIntegration extends Integration implements WorkloadHost {
  DockerIntegration();

  @override
  String get id => 'docker';

  late final workloadsData = serviceData(
    workloads,
    poll: const Duration(seconds: 10),
  );

  @override
  Future<List<Workload>> workloads(ServiceApi api) =>
      DockerClient(api).containers();

  @override
  Future<void> act(ServiceApi api, Workload w, WorkloadAction a) =>
      DockerClient(api).act(w.id, a);

  @override
  Future<String?> logs(ServiceApi api, Workload w) =>
      DockerClient(api).logs(w.id);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async =>
      containerMetrics(await workloads(api));

  @override
  List<Widget> sections(ServiceInstance s) => [
    WorkloadsCard(host: this, data: workloadsData, service: s),
  ];
}

/// Running, stopped and unhealthy counts for a Home tile.
List<Metric> containerMetrics(List<Workload> all) {
  final running = all.where((w) => w.running).length;
  final unhealthy = all.where((w) => w.health == 'unhealthy').length;
  return [
    Metric('$running', 'Running'),
    Metric('${all.length - running}', 'Stopped'),
    if (unhealthy > 0) Metric('$unhealthy', 'Unhealthy'),
  ];
}
