import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../diagnostics/controller.dart';
import '../diagnostics/screen.dart';
import '../integrations/catalog.dart';
import '../model/service.dart';
import '../state/providers.dart';
import '../update/updater.dart' show appVersion;
import 'community_ui.dart';
import 'lab_server_ui.dart';
import 'notify_ui.dart';
import 'privacy_ui.dart';
import 'shell.dart';
import 'sync_ui.dart';
import 'update_ui.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.watch(configProvider);
    final secrets = ref.watch(secretsProvider);
    final text = context.labText;
    final c = context.lab;
    return PageFrame(
      title: 'Settings',
      children: [
        LabCard(
          title: 'Appearance',
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<ThemePref>(
              segments: const [
                ButtonSegment(value: ThemePref.dark, label: Text('Dark')),
                ButtonSegment(value: ThemePref.light, label: Text('Light')),
                ButtonSegment(value: ThemePref.system, label: Text('System')),
              ],
              selected: {cfg.theme},
              onSelectionChanged: (v) =>
                  ref.read(configProvider.notifier).setTheme(v.first),
            ),
          ),
        ),
        const SizedBox(height: LabSpace.s4),
        const LabServerCard(),
        const SizedBox(height: LabSpace.s4),
        if (cfg.server != null) ...[
          const NotificationsCard(),
          const SizedBox(height: LabSpace.s4),
          const SyncCard(),
          const SizedBox(height: LabSpace.s4),
        ],
        const PrivacyCard(),
        const SizedBox(height: LabSpace.s4),
        const UpdateCard(),
        const SizedBox(height: LabSpace.s4),
        LabCard(
          title: 'Keys and passwords',
          accent: secrets.persistent ? null : c.warn,
          child: Text(
            secrets.persistent
                ? 'API keys, the WireGuard config and the key that encrypts this device’s tailnet identity are kept in the system keychain. Nothing is sent anywhere.'
                : 'No system keychain was found (on Linux, install and unlock GNOME Keyring or KWallet). Keys you enter last until Labrador quits, and the tailnet identity is protected by file permissions only.',
            style: text.body.copyWith(color: c.inkMuted),
          ),
        ),
        const SizedBox(height: LabSpace.s4),
        LabCard(
          title: 'Integrations',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Every app opens over your lab connection with a health check. Native screens for these come next, '
                'in order of how many self-hosters run them. Anything else works as a web app.',
                style: text.caption,
              ),
              const SizedBox(height: LabSpace.s3),
              Wrap(
                spacing: LabSpace.s2,
                runSpacing: LabSpace.s2,
                children: [
                  for (final m in catalog.where((m) => m.id != webApp.id))
                    Chip(
                      label: Text(m.name),
                      backgroundColor: c.surfaceRaised,
                      side: BorderSide(color: c.line),
                      labelStyle: text.caption.copyWith(color: c.ink),
                    ),
                ],
              ),
              const SizedBox(height: LabSpace.s3),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('openCommunity'),
                  icon: const Icon(Icons.travel_explore),
                  label: const Text('Browse community apps'),
                  onPressed: () => openCommunity(context),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: LabSpace.s4),
        LabCard(
          title: 'Troubleshooting',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('Diagnostics'),
                subtitle: const Text(
                  'Fetch any URL through the lab connection, see routes, memory and logs.',
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Theme(
                      data: labTheme(Brightness.dark),
                      child: SpikeScreen(controller: SpikeController()),
                    ),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('reportProblem'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.feedback_outlined),
                title: const Text('Report a problem or ask for an app'),
                subtitle: const Text(
                  'Opens a form on GitHub with this version filled in. Reports are public, so leave out passwords and addresses.',
                ),
                onTap: () => launchUrl(
                  reportUri(),
                  mode: LaunchMode.externalApplication,
                ),
              ),
              const SizedBox(height: LabSpace.s2),
              Align(
                alignment: Alignment.centerLeft,
                child: DangerButton(
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      title: 'Reset Labrador?',
                      body: 'Removes every service, saved key and connection from this device. Your servers are not touched.',
                      action: 'Reset',
                    );
                    if (!ok) return;
                    final net = ref.read(networkProvider.notifier);
                    if (ref.read(networkProvider).tailnet != null) {
                      await net.tailnetDown(logout: true);
                    }
                    if (ref.read(networkProvider).wireGuard != null) {
                      await net.wireGuardDown(forget: true);
                    }
                    await ref.read(configProvider.notifier).reset();
                  },
                  child: const Text('Reset app'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: LabSpace.s4),
        LabCard(
          title: 'About',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Labrador $appVersion · free and open source (MIT)',
                style: text.body,
              ),
              const SizedBox(height: LabSpace.s1),
              Text(
                'Works with Tailscale and Headscale through Tailscale’s open-source tsnet. '
                'No account, no telemetry, no Labrador cloud. Fonts: Bricolage Grotesque, Inter and JetBrains Mono (SIL OFL).',
                style: text.caption,
              ),
              const SizedBox(height: LabSpace.s2),
              Wrap(
                spacing: LabSpace.s2,
                children: [
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse('https://github.com/soloa715/labrador'),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('Source code'),
                  ),
                  TextButton(
                    onPressed: () => showLicensePage(
                      context: context,
                      applicationName: 'Labrador',
                      applicationVersion: appVersion,
                    ),
                    child: const Text('Licences'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (MediaQuery.sizeOf(context).width < desktopBreakpoint)
          const SizedBox(height: LabSpace.s8),
      ],
    );
  }
}

/// A new GitHub issue from the bug form, with this build filled in.
Uri reportUri() => Uri.https('github.com', '/soloa715/labrador/issues/new', {
  'template': 'bug.yml',
  'version': appVersion,
  'platform': switch (Platform.operatingSystem) {
    'android' => 'Android',
    'macos' => 'macOS',
    'windows' => 'Windows',
    'linux' => 'Linux',
    final o => o,
  },
});
