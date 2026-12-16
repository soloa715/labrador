import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'design/theme.dart';
import 'model/service.dart';
import 'state/lab_server.dart';
import 'state/providers.dart';
import 'ui/onboarding.dart';
import 'ui/shell.dart';
import 'update/controller.dart';

class LabradorApp extends ConsumerStatefulWidget {
  const LabradorApp({super.key});

  @override
  ConsumerState<LabradorApp> createState() => _LabradorAppState();
}

class _LabradorAppState extends ConsumerState<LabradorApp> {
  @override
  void initState() {
    super.initState();
    // Bring the saved connections back and start health checks.
    Future.microtask(() async {
      await ref.read(networkProvider.notifier).start();
      ref.read(healthProvider.notifier).startPolling();
      ref.read(updateProvider.notifier).start();
      // Pick up what the Labrador server shares now.
      await ref.read(labServerProvider.notifier).sync();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ref.watch(configProvider);
    return MaterialApp(
      title: 'Labrador',
      debugShowCheckedModeBanner: false,
      theme: labTheme(Brightness.light),
      darkTheme: labTheme(Brightness.dark),
      themeMode: switch (cfg.theme) {
        ThemePref.system => ThemeMode.system,
        ThemePref.dark => ThemeMode.dark,
        ThemePref.light => ThemeMode.light,
      },
      home: cfg.onboarded ? const Shell() : const Onboarding(),
    );
  }
}
