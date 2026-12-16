import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../state/providers.dart';
import 'connect_forms.dart';
import 'discover.dart';
import 'lab_server_ui.dart';

enum ConnectMethod { tailscale, headscale, wireGuard, direct }

/// First run: welcome, how you reach your lab, find services.
class Onboarding extends ConsumerStatefulWidget {
  const Onboarding({super.key});

  @override
  ConsumerState<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends ConsumerState<Onboarding> {
  int _step = 0;
  ConnectMethod? _method;

  void _next() => setState(() => _step++);
  void _back() => setState(() => _step = (_step - 1).clamp(0, 3));

  Future<void> _finish() =>
      ref.read(configProvider.notifier).finishOnboarding();

  @override
  Widget build(BuildContext context) {
    final page = switch (_step) {
      0 => _Welcome(
        onStart: _next,
        onJoin: () async {
          if (await showJoinServer(context)) await _finish();
        },
      ),
      1 => _ChooseMethod(
        onPick: (m) => setState(() {
          _method = m;
          _step = m == ConnectMethod.direct ? 3 : 2;
        }),
      ),
      2 => _Connect(method: _method!, onBack: _back, onContinue: _next),
      _ => DiscoverPanel(
        key: const ValueKey('onboardingDiscover'),
        onDone: _finish,
        autoStart: _method != ConnectMethod.direct,
      ),
    };
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: KeyedSubtree(key: ValueKey(_step), child: page),
            ),
          ),
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onStart, required this.onJoin});
  final VoidCallback onStart;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    return ListView(
      padding: const EdgeInsets.all(LabSpace.s6),
      children: [
        const SizedBox(height: 48),
        const Align(
          alignment: Alignment.centerLeft,
          child: LabradorMark(size: 56),
        ),
        const SizedBox(height: LabSpace.s6),
        Text('Your whole homelab,\none app.', style: t.display),
        const SizedBox(height: LabSpace.s4),
        Text(
          'Labrador reaches your lab over its own built-in Tailscale or WireGuard connection, '
          'so this device needs no VPN app. Then it finds your services and keeps an eye on them.',
          style: t.body.copyWith(color: context.lab.inkMuted),
        ),
        const SizedBox(height: LabSpace.s8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const ValueKey('getStarted'),
            onPressed: onStart,
            child: const Text('Get started'),
          ),
        ),
        const SizedBox(height: LabSpace.s3),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('onboardingJoin'),
            onPressed: onJoin,
            child: const Text('I have an invite to a Labrador server'),
          ),
        ),
      ],
    );
  }
}

class _ChooseMethod extends StatelessWidget {
  const _ChooseMethod({required this.onPick});
  final void Function(ConnectMethod) onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    Widget option(ConnectMethod m, IconData icon, String title, String body) =>
        Padding(
          padding: const EdgeInsets.only(bottom: LabSpace.s3),
          child: Material(
            color: context.lab.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(LabRadius.md),
              side: BorderSide(color: context.lab.line),
            ),
            child: InkWell(
              key: ValueKey('method-${m.name}'),
              borderRadius: BorderRadius.circular(LabRadius.md),
              onTap: () => onPick(m),
              child: Padding(
                padding: const EdgeInsets.all(LabSpace.s4),
                child: Row(
                  children: [
                    Icon(icon, color: context.lab.brandText),
                    const SizedBox(width: LabSpace.s4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: t.label.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(body, style: t.caption),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: context.lab.inkMuted),
                  ],
                ),
              ),
            ),
          ),
        );
    return ListView(
      padding: const EdgeInsets.all(LabSpace.s6),
      children: [
        Text('How do you reach your lab from outside?', style: t.title),
        const SizedBox(height: LabSpace.s2),
        Text(
          'You can add another way later in Network.',
          style: t.body.copyWith(color: context.lab.inkMuted),
        ),
        const SizedBox(height: LabSpace.s6),
        option(
          ConnectMethod.tailscale,
          Icons.hub_outlined,
          'Tailscale',
          'Sign in with your Tailscale account. This device joins your tailnet inside Labrador.',
        ),
        option(
          ConnectMethod.headscale,
          Icons.dns_outlined,
          'Headscale',
          'Your own control server. Sign in or use a pre-auth key.',
        ),
        option(
          ConnectMethod.wireGuard,
          Icons.vpn_key_outlined,
          'WireGuard',
          'Paste a config from wg-easy, PiVPN or your router.',
        ),
        option(
          ConnectMethod.direct,
          Icons.public,
          'Home network or public URLs',
          'No tunnel: Labrador talks to your services directly or through your reverse proxy.',
        ),
      ],
    );
  }
}

class _Connect extends ConsumerWidget {
  const _Connect({
    required this.method,
    required this.onBack,
    required this.onContinue,
  });
  final ConnectMethod method;
  final VoidCallback onBack;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.labText;
    final net = ref.watch(networkProvider);
    final ready = switch (method) {
      ConnectMethod.wireGuard => net.wireGuard != null,
      _ => net.tailnetRunning,
    };
    return ListView(
      padding: const EdgeInsets.all(LabSpace.s6),
      children: [
        Row(
          children: [
            BackButton(onPressed: onBack),
            Expanded(
              child: Text(switch (method) {
                ConnectMethod.tailscale => 'Join your tailnet',
                ConnectMethod.headscale => 'Join your Headscale tailnet',
                _ => 'Connect with WireGuard',
              }, style: t.title),
            ),
          ],
        ),
        const SizedBox(height: LabSpace.s6),
        if (method == ConnectMethod.wireGuard)
          const WireGuardForm()
        else
          TailnetForm(headscale: method == ConnectMethod.headscale),
        const SizedBox(height: LabSpace.s6),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const ValueKey('connectContinue'),
            onPressed: ready ? onContinue : null,
            child: const Text('Continue'),
          ),
        ),
      ],
    );
  }
}
