import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../update/controller.dart';

/// Settings card: this version, the newest on GitHub, and Install.
class UpdateCard extends ConsumerWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(updateProvider);
    final ctl = ref.read(updateProvider.notifier);
    final current = ref.watch(currentVersionProvider);
    final text = context.labText;
    final c = context.lab;
    final r = s.release;
    final store = ref.watch(managedByProvider);
    if (store != null) {
      return LabCard(
        key: const ValueKey('updateCard'),
        title: 'Updates',
        child: Text(
          'This is Labrador $current, installed from $store, which keeps it up to date.',
          style: text.body,
        ),
      );
    }
    final line = switch (s.phase) {
      UpdatePhase.idle =>
        current == 'dev'
            ? 'This is a development build, so it doesn’t check for updates by itself.'
            : 'Labrador checks GitHub for new releases on start and twice a day.',
      UpdatePhase.checking => 'Checking GitHub…',
      UpdatePhase.upToDate => 'Up to date (newest is ${r?.version}).',
      UpdatePhase.available => 'Labrador ${r?.version} is out.',
      UpdatePhase.downloading =>
        'Downloading ${r?.version}… ${((s.progress ?? 0) * 100).round()}%',
      UpdatePhase.error => s.error ?? 'Couldn’t check for updates.',
    };
    return LabCard(
      key: const ValueKey('updateCard'),
      title: 'Updates',
      accent: s.phase == UpdatePhase.available ? c.brand : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('This is Labrador $current.', style: text.body),
          const SizedBox(height: LabSpace.s1),
          Text(
            line,
            key: const ValueKey('updateLine'),
            style: text.body.copyWith(color: c.inkMuted),
          ),
          if (s.phase == UpdatePhase.downloading) ...[
            const SizedBox(height: LabSpace.s2),
            LinearProgressIndicator(value: s.progress),
          ],
          if (s.error != null && s.phase != UpdatePhase.error) ...[
            const SizedBox(height: LabSpace.s2),
            Text(s.error!, style: text.caption.copyWith(color: c.warn)),
          ],
          const SizedBox(height: LabSpace.s3),
          Wrap(
            spacing: LabSpace.s2,
            runSpacing: LabSpace.s2,
            children: [
              if (s.phase == UpdatePhase.available)
                FilledButton.icon(
                  key: const ValueKey('installUpdate'),
                  onPressed: ctl.install,
                  icon: const Icon(Icons.system_update_alt),
                  label: Text(
                    ctl.asset == null
                        ? 'Download ${r!.version}'
                        : 'Install ${r!.version}',
                  ),
                ),
              OutlinedButton(
                key: const ValueKey('checkUpdate'),
                onPressed:
                    s.phase == UpdatePhase.checking ||
                        s.phase == UpdatePhase.downloading
                    ? null
                    : ctl.check,
                child: const Text('Check now'),
              ),
              if (r != null)
                TextButton(
                  onPressed: ctl.openReleasePage,
                  child: const Text('What’s new'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shown on Home while a newer release waits to be installed.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(updateProvider);
    if (s.phase != UpdatePhase.available || s.dismissed) {
      return const SizedBox.shrink();
    }
    final ctl = ref.read(updateProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(bottom: LabSpace.s4),
      child: LabCard(
        key: const ValueKey('updateBanner'),
        accent: context.lab.brand,
        child: Row(
          children: [
            Icon(Icons.system_update_alt, color: context.lab.brand),
            const SizedBox(width: LabSpace.s3),
            Expanded(
              child: Text(
                'Labrador ${s.release!.version} is out.',
                style: context.labText.body,
              ),
            ),
            TextButton(
              key: const ValueKey('bannerInstall'),
              onPressed: ctl.install,
              child: Text(ctl.asset == null ? 'Download' : 'Install'),
            ),
            IconButton(
              tooltip: 'Not now',
              icon: const Icon(Icons.close),
              onPressed: ctl.dismiss,
            ),
          ],
        ),
      ),
    );
  }
}
