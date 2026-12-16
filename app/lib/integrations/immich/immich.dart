import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class ImmichStats {
  const ImmichStats({
    this.photos,
    this.videos,
    this.usage,
    this.diskUse = 0,
    this.diskSize = 0,
  });

  /// Null when the key isn't an admin's (statistics are admin-only).
  final int? photos, videos, usage;
  final int diskUse, diskSize;

  double get diskShare => diskSize == 0 ? 0 : diskUse / diskSize;
}

class ImmichJob {
  const ImmichJob({
    required this.name,
    this.active = 0,
    this.waiting = 0,
    this.failed = 0,
    this.paused = false,
  });
  final String name;
  final int active, waiting, failed;
  final bool paused;

  bool get busy => active + waiting > 0;

  String get label => switch (name) {
    'thumbnailGeneration' => 'Thumbnails',
    'metadataExtraction' => 'Metadata',
    'videoConversion' => 'Video conversion',
    'faceDetection' => 'Face detection',
    'facialRecognition' => 'Face recognition',
    'smartSearch' => 'Smart search',
    'duplicateDetection' => 'Duplicates',
    'backgroundTask' => 'Background tasks',
    'storageTemplateMigration' => 'Storage template',
    'migration' => 'Migration',
    'search' => 'Search',
    'sidecar' => 'Sidecar files',
    'library' => 'External libraries',
    'notifications' => 'Notifications',
    'ocr' => 'Text recognition',
    _ => name,
  };
}

/// Immich's API with an API key (x-api-key).
class ImmichClient {
  ImmichClient(this.api);
  final ServiceApi api;

  Future<ImmichStats> stats() async {
    final storage = (await api.get('/api/server/storage')).asMap;
    Map<String, Object?> s = const {};
    try {
      s = (await api.get('/api/server/statistics')).asMap;
    } on ApiException catch (e) {
      if (!e.unauthorized) rethrow;
    }
    return ImmichStats(
      photos: s['photos'] == null ? null : s.integer('photos'),
      videos: s['videos'] == null ? null : s.integer('videos'),
      usage: s['usage'] == null ? null : s.integer('usage'),
      diskUse: storage.integer('diskUseRaw'),
      diskSize: storage.integer('diskSizeRaw'),
    );
  }

  /// Background jobs (admin keys only).
  Future<List<ImmichJob>> jobs() async => [
    for (final e in (await api.get('/api/jobs')).asMap.entries)
      ImmichJob(
        name: e.key,
        active: e.value.asMap.obj('jobCounts').integer('active'),
        waiting: e.value.asMap.obj('jobCounts').integer('waiting'),
        failed: e.value.asMap.obj('jobCounts').integer('failed'),
        paused: e.value.asMap.obj('queueStatus').boolean('isPaused'),
      ),
  ];

  Future<void> setPaused(String job, bool paused) => api.put(
    '/api/jobs/$job',
    body: {'command': paused ? 'pause' : 'resume', 'force': false},
  );
}

/// Immich: photo and video counts, disk use, and background jobs.
class ImmichIntegration extends Integration {
  ImmichIntegration();

  @override
  String get id => 'immich';

  late final statsData = serviceData(
    (api) => ImmichClient(api).stats(),
    poll: const Duration(minutes: 5),
  );
  late final jobsData = serviceData(
    (api) => ImmichClient(api).jobs(),
    poll: const Duration(seconds: 20),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final s = await ImmichClient(api).stats();
    return [
      if (s.photos != null) Metric(_n(s.photos!), 'Photos'),
      if (s.videos != null) Metric(_n(s.videos!), 'Videos'),
      Metric('${(s.diskShare * 100).round()}%', 'Disk used'),
    ];
  }

  static String _n(int n) =>
      n >= 10000 ? '${(n / 1000).toStringAsFixed(n >= 100000 ? 0 : 1)}k' : '$n';

  @override
  List<Widget> sections(ServiceInstance s) => [
    _Library(p: this, serviceId: s.id),
    _Jobs(p: this, serviceId: s.id),
  ];
}

class _Library extends ConsumerWidget {
  const _Library({required this.p, required this.serviceId});
  final ImmichIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncCard<ImmichStats>(
    title: 'Library',
    value: ref.watch(p.statsData(serviceId)),
    builder: (context, s) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StatRow([
          if (s.photos != null) Metric('${s.photos}', 'Photos'),
          if (s.videos != null) Metric('${s.videos}', 'Videos'),
          if (s.usage != null) Metric(formatBytes(s.usage!), 'In Immich'),
        ]),
        const SizedBox(height: LabSpace.s4),
        Text(
          'Disk: ${formatBytes(s.diskUse)} of ${formatBytes(s.diskSize)} used',
          style: context.labText.body,
        ),
        const SizedBox(height: LabSpace.s2),
        ThinProgress(
          s.diskShare,
          color: s.diskShare > 0.9 ? context.lab.warn : null,
        ),
        if (s.photos == null) ...[
          const SizedBox(height: LabSpace.s3),
          const EmptyNote(
            'Counts need an admin’s API key with the server.statistics permission.',
          ),
        ],
      ],
    ),
  );
}

class _Jobs extends ConsumerWidget {
  const _Jobs({required this.p, required this.serviceId});
  final ImmichIntegration p;
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AsyncCard<List<ImmichJob>>(
        title: 'Background jobs',
        value: ref.watch(p.jobsData(serviceId)),
        builder: (context, jobs) {
          final shown = jobs
              .where((j) => j.busy || j.paused || j.failed > 0)
              .toList();
          if (shown.isEmpty) return const EmptyNote('All caught up.');
          return Column(
            children: [
              for (final j in shown)
                ItemRow(
                  title: j.label,
                  subtitle: [
                    if (j.paused) 'Paused',
                    if (j.active > 0) '${j.active} running',
                    if (j.waiting > 0) '${j.waiting} waiting',
                    if (j.failed > 0) '${j.failed} failed',
                  ].join(' · '),
                  trailing: IconButton(
                    key: ValueKey('immichJob-${j.name}'),
                    tooltip: j.paused ? 'Resume' : 'Pause',
                    icon: Icon(j.paused ? Icons.play_arrow : Icons.pause),
                    onPressed: () async {
                      await runAction(
                        context,
                        ref,
                        serviceId,
                        (api) => ImmichClient(api).setPaused(j.name, !j.paused),
                        done: '${j.label} ${j.paused ? 'resumed' : 'paused'}',
                      );
                      ref.invalidate(p.jobsData(serviceId));
                    },
                  ),
                ),
            ],
          );
        },
      );
}
