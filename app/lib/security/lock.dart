import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../l10n/app_localizations.dart';
import '../state/providers.dart';

/// Asks the person to prove it's them: fingerprint, face, Windows Hello or
/// the device PIN or password.
abstract interface class Authenticator {
  /// Whether this device can lock the app at all.
  Future<bool> available();
  Future<bool> authenticate(String reason);
}

class SystemAuthenticator implements Authenticator {
  final _auth = LocalAuthentication();

  /// local_auth has no Linux support.
  @override
  Future<bool> available() async {
    if (!(Platform.isAndroid || Platform.isMacOS || Platform.isWindows)) {
      return false;
    }
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return false;
    }
  }
}

/// Tests override this.
final authenticatorProvider = Provider<Authenticator>(
  (_) => SystemAuthenticator(),
);

final lockAvailableProvider = FutureProvider<bool>(
  (ref) => ref.watch(authenticatorProvider).available(),
);

/// How long Labrador may sit in the background before it locks again.
const relockAfter = Duration(minutes: 1);

/// Whether the app is locked now. Starts locked when app lock is on, and
/// locks again after [relockAfter] in the background.
class LockController extends Notifier<bool> {
  DateTime? _away;
  AppLifecycleListener? _life;

  @override
  bool build() {
    _life?.dispose();
    _life = AppLifecycleListener(
      onHide: () => _away ??= DateTime.now(),
      onShow: _back,
      onResume: _back,
    );
    ref.onDispose(() => _life?.dispose());
    return ref.read(configProvider).appLock;
  }

  void _back() {
    final away = _away;
    _away = null;
    if (away != null &&
        ref.read(configProvider).appLock &&
        DateTime.now().difference(away) >= relockAfter) {
      state = true;
    }
  }

  void lock() {
    if (ref.read(configProvider).appLock) state = true;
  }

  Future<bool> unlock() async {
    final ok = await ref
        .read(authenticatorProvider)
        .authenticate('Unlock Labrador');
    if (ok) state = false;
    return ok;
  }

  /// Turning the lock on asks first, so nobody locks themselves out.
  Future<bool> setEnabled(bool on) async {
    if (on) {
      final ok = await ref
          .read(authenticatorProvider)
          .authenticate('Turn on app lock');
      if (!ok) return false;
    }
    await ref.read(configProvider.notifier).setAppLock(on);
    state = false;
    return true;
  }
}

final lockProvider = NotifierProvider<LockController, bool>(LockController.new);

/// Covers the app while it's locked.
class LockGate extends ConsumerWidget {
  const LockGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locked = ref.watch(lockProvider);
    return Stack(
      children: [
        // Kept alive underneath, but hidden from sight and screen readers.
        ExcludeSemantics(
          excluding: locked,
          child: Offstage(offstage: locked, child: child),
        ),
        if (locked) const _LockScreen(),
      ],
    );
  }
}

class _LockScreen extends ConsumerStatefulWidget {
  const _LockScreen();

  @override
  ConsumerState<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<_LockScreen> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  Future<void> _unlock() async {
    final ok = await ref.read(lockProvider.notifier).unlock();
    if (mounted && !ok) setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(LabSpace.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LabradorMark(),
              const SizedBox(height: LabSpace.s4),
              Text(L.of(context).lockTitle, style: t.heading),
              const SizedBox(height: LabSpace.s2),
              if (_failed) Text(L.of(context).lockFailed, style: t.caption),
              const SizedBox(height: LabSpace.s4),
              FilledButton.icon(
                key: const ValueKey('unlock'),
                icon: const Icon(Icons.lock_open),
                label: Text(L.of(context).unlock),
                onPressed: _unlock,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
