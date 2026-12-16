import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'design/theme.dart';
import 'l10n/app_localizations.dart';
import 'model/service.dart';
import 'platform/status.dart';
import 'security/lock.dart';
import 'server/invite_link.dart';
import 'state/events.dart';
import 'state/lab_server.dart';
import 'state/providers.dart';
import 'ui/lab_server_ui.dart' show showJoinServer;
import 'ui/onboarding.dart';
import 'ui/shell.dart';
import 'update/controller.dart';

/// Forces a text direction; null follows the locale. For tests.
final textDirectionProvider = Provider<TextDirection?>((_) => null);

class LabradorApp extends ConsumerStatefulWidget {
  const LabradorApp({super.key});

  @override
  ConsumerState<LabradorApp> createState() => _LabradorAppState();
}

class _LabradorAppState extends ConsumerState<LabradorApp> {
  final _nav = GlobalKey<NavigatorState>();
  StreamSubscription<Uri>? _links;

  @override
  void dispose() {
    _links?.cancel();
    super.dispose();
  }

  /// labrador://join links open the join dialog, filled in. Android and
  /// macOS hand them to the app; elsewhere people paste the link.
  void _listenForInvites() {
    if (!(Platform.isAndroid || Platform.isMacOS)) return;
    try {
      // Includes the link that launched the app.
      _links = AppLinks().uriLinkStream.listen(_openInvite);
    } catch (_) {
      // No plugin (tests): nothing to listen to.
    }
  }

  Future<void> _openInvite(Uri uri) async {
    final invite = InviteLink.parse(uri);
    final ctx = _nav.currentState?.overlay?.context;
    if (invite == null || ctx == null) return;
    if (await showJoinServer(ctx, invite: invite) &&
        !ref.read(configProvider).onboarded) {
      await ref.read(configProvider.notifier).finishOnboarding();
    }
  }

  @override
  void initState() {
    super.initState();
    _listenForInvites();
    // Bring the saved connections back and start health checks.
    Future.microtask(() async {
      await ref.read(networkProvider.notifier).start();
      ref.read(healthProvider.notifier).startPolling();
      ref.read(updateProvider.notifier).start();
      // Pick up what the Labrador server shares now, then follow what it
      // notices (and let Android wake us for it while closed).
      await ref.read(labServerProvider.notifier).sync();
      final events = ref.read(eventsProvider.notifier);
      await events.startPush();
      events.follow();
    });
    // The home-screen widget and tray icon follow the health checks.
    final surfaces = ref.read(statusSurfacesProvider);
    for (final s in surfaces) {
      s.start(checkNow: () => ref.read(healthProvider.notifier).checkAll());
    }
    if (surfaces.isNotEmpty) {
      ref.listenManual(labStatusProvider, (_, s) {
        for (final out in surfaces) {
          out.show(s);
        }
      }, fireImmediately: true);
    }
    // Joining, switching or leaving a server restarts the feed.
    ref.listenManual(
      configProvider.select((c) => c.server?.url),
      (_, _) => ref.read(eventsProvider.notifier).follow(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ref.watch(configProvider);
    return MaterialApp(
      navigatorKey: _nav,
      title: 'Labrador',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: L.localizationsDelegates,
      supportedLocales: L.supportedLocales,
      // Tests lay the app out right to left to check RTL languages.
      builder: (context, child) => switch (ref.watch(textDirectionProvider)) {
        final d? => Directionality(textDirection: d, child: child!),
        null => child!,
      },
      theme: labTheme(Brightness.light),
      darkTheme: labTheme(Brightness.dark),
      themeMode: switch (cfg.theme) {
        ThemePref.system => ThemeMode.system,
        ThemePref.dark => ThemeMode.dark,
        ThemePref.light => ThemeMode.light,
      },
      home: cfg.onboarded ? const LockGate(child: Shell()) : const Onboarding(),
    );
  }
}
