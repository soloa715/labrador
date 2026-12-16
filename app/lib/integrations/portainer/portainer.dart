import 'package:material_ui/material_ui.dart';

import '../../design/widgets.dart' show Metric;
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../docker/docker.dart';
import '../integration.dart';
import '../workloads_ui.dart';

class PortainerEnvironment {
  const PortainerEnvironment({
    required this.id,
    required this.name,
    required this.docker,
    required this.up,
    this.running = 0,
    this.stopped = 0,
  });
  final int id;
  final String name;

  /// A Docker environment (local, agent or edge), not Kubernetes.
  final bool docker;
  final bool up;
  final int running, stopped;
}

class PortainerClient {
  PortainerClient(this.api);
  final ServiceApi api;

  Future<List<PortainerEnvironment>> environments() async => [
    for (final e in (await api.get('/api/endpoints')).asList)
      () {
        final j = e.asMap;
        final snap = j.list('Snapshots').isEmpty
            ? const <String, Object?>{}
            : j.list('Snapshots').first.asMap;
        return PortainerEnvironment(
          id: j.integer('Id'),
          name: j.str('Name'),
          // 1 local Docker, 2 agent, 4 edge agent.
          docker: const {1, 2, 4}.contains(j.integer('Type')),
          up: j.integer('Status') == 1,
          running: snap.integer('RunningContainerCount'),
          stopped: snap.integer('StoppedContainerCount'),
        );
      }(),
  ];

  DockerClient docker(PortainerEnvironment e) =>
      DockerClient(api, prefix: '/api/endpoints/${e.id}/docker', group: e.name);

  DockerClient dockerById(int id) =>
      DockerClient(api, prefix: '/api/endpoints/$id/docker');
}

/// Portainer: the containers of every Docker environment it manages.
class PortainerIntegration extends Integration implements WorkloadHost {
  PortainerIntegration();

  @override
  String get id => 'portainer';

  late final workloadsData = serviceData(
    workloads,
    poll: const Duration(seconds: 10),
  );

  @override
  Future<List<Workload>> workloads(ServiceApi api) async {
    final p = PortainerClient(api);
    final envs = (await p.environments()).where((e) => e.docker && e.up);
    final lists = await Future.wait([
      for (final e in envs) p.docker(e).containers(ref: {'endpoint': e.id}),
    ]);
    return [for (final l in lists) ...l];
  }

  @override
  Future<void> act(ServiceApi api, Workload w, WorkloadAction a) =>
      PortainerClient(api).dockerById(w.ref['endpoint']! as int).act(w.id, a);

  @override
  Future<String?> logs(ServiceApi api, Workload w) =>
      PortainerClient(api).dockerById(w.ref['endpoint']! as int).logs(w.id);

  /// From Portainer's own snapshots: one request, however many hosts.
  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final envs = await PortainerClient(api).environments();
    final down = envs.where((e) => !e.up).length;
    return [
      Metric('${envs.fold<int>(0, (a, e) => a + e.running)}', 'Running'),
      Metric('${envs.fold<int>(0, (a, e) => a + e.stopped)}', 'Stopped'),
      if (down > 0)
        Metric('$down', 'Env. down')
      else
        Metric(
          '${envs.length}',
          envs.length == 1 ? 'Environment' : 'Environments',
        ),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    WorkloadsCard(host: this, data: workloadsData, service: s),
  ];
}
