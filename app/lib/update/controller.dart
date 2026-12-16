import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'updater.dart';

enum UpdatePhase { idle, checking, upToDate, available, downloading, error }

class UpdateStatus {
  const UpdateStatus({
    this.phase = UpdatePhase.idle,
    this.release,
    this.progress,
    this.error,
    this.checkedAt,
    this.dismissed = false,
  });
  final UpdatePhase phase;
  final AppRelease? release;
  final double? progress;
  final String? error;
  final DateTime? checkedAt;

  /// The Home banner was closed for this release.
  final bool dismissed;

  UpdateStatus copyWith({
    UpdatePhase? phase,
    AppRelease? release,
    double? Function()? progress,
    String? Function()? error,
    DateTime? checkedAt,
    bool? dismissed,
  }) => UpdateStatus(
    phase: phase ?? this.phase,
    release: release ?? this.release,
    progress: progress != null ? progress() : this.progress,
    error: error != null ? error() : this.error,
    checkedAt: checkedAt ?? this.checkedAt,
    dismissed: dismissed ?? this.dismissed,
  );
}

/// The running build's version; tests override it.
final currentVersionProvider = Provider<String>((_) => appVersion);

/// Where updates come from when a store installed Labrador. Tests
/// override it.
final managedByProvider = Provider<String?>((_) => managedBy);
final updaterProvider = Provider<Updater>((_) => Updater());

/// The operating system and CPU the updater picks a build for.
final updatePlatformProvider = Provider<(String, Abi)>(
  (_) => (Platform.operatingSystem, Abi.current()),
);

const _channel = MethodChannel('labrador/update');

/// Checks GitHub for a newer release on launch and twice a day, and
/// installs it when asked.
class UpdateController extends Notifier<UpdateStatus> {
  Timer? _timer;

  @override
  UpdateStatus build() {
    ref.onDispose(() => _timer?.cancel());
    return const UpdateStatus();
  }

  bool get isDevBuild => ref.read(currentVersionProvider) == 'dev';

  /// Release builds check now and every 12 hours. Development builds
  /// only check when asked.
  void start() {
    if (isDevBuild || _timer != null) return;
    // The store updates it.
    if (ref.read(managedByProvider) != null) return;
    unawaited(check());
    _timer = Timer.periodic(const Duration(hours: 12), (_) => check());
  }

  Future<void> check() async {
    if (state.phase case UpdatePhase.checking || UpdatePhase.downloading) {
      return;
    }
    state = state.copyWith(phase: UpdatePhase.checking, error: () => null);
    try {
      final r = await ref.read(updaterProvider).latest();
      final newer =
          compareVersions(r.version, ref.read(currentVersionProvider)) > 0;
      state = UpdateStatus(
        phase: newer ? UpdatePhase.available : UpdatePhase.upToDate,
        release: r,
        checkedAt: DateTime.now(),
        dismissed: state.release?.tag == r.tag && state.dismissed,
      );
    } catch (e) {
      state = state.copyWith(
        phase: UpdatePhase.error,
        error: () => 'Couldn’t check GitHub for updates ($e)',
        checkedAt: DateTime.now(),
      );
    }
  }

  void dismiss() => state = state.copyWith(dismissed: true);

  /// The file this device installs from, if the release has one.
  String? get asset {
    final (os, abi) = ref.read(updatePlatformProvider);
    final name = assetFor(os, abi);
    return state.release?.assets.containsKey(name) == true ? name : null;
  }

  Future<void> openReleasePage() => launchUrl(
    Uri.parse(state.release?.page ?? releasesPage),
    mode: LaunchMode.externalApplication,
  );

  /// Downloads and installs the release. Android hands the APK to the
  /// system installer; desktops replace their files and restart.
  Future<void> install() async {
    final r = state.release;
    final name = asset;
    if (r == null) return;
    if (name == null) return openReleasePage();
    final (os, _) = ref.read(updatePlatformProvider);

    DesktopInstall? desktop;
    if (os != 'android') {
      desktop = DesktopInstall(os: os, executable: Platform.resolvedExecutable);
      if (!await desktop.canUpdate()) {
        // Installed somewhere this user can't write (a system package,
        // Program Files): let them download it themselves.
        return openReleasePage();
      }
    }
    if (os == 'android' &&
        !(await _channel.invokeMethod<bool>('canInstall'))!) {
      await _channel.invokeMethod<void>('allowInstall');
      state = state.copyWith(
        error: () => 'Allow Labrador to install apps in the screen that opened, then tap Install again.',
      );
      return;
    }

    state = state.copyWith(
      phase: UpdatePhase.downloading,
      progress: () => 0,
      error: () => null,
    );
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(
        '${tmp.path}${Platform.pathSeparator}labrador-update',
      );
      final file = await ref
          .read(updaterProvider)
          .download(
            r,
            name,
            dir,
            onProgress: (p) => state = state.copyWith(progress: () => p),
          );
      if (desktop == null) {
        await _channel.invokeMethod<void>('install', {'path': file.path});
        state = state.copyWith(
          phase: UpdatePhase.available,
          progress: () => null,
        );
      } else {
        await desktop.launch(file);
        // The script waits for this process to end, then installs the
        // new version and starts it.
        exit(0);
      }
    } catch (e) {
      state = state.copyWith(
        phase: UpdatePhase.available,
        progress: () => null,
        error: () => 'Update failed: $e',
      );
    }
  }
}

final updateProvider = NotifierProvider<UpdateController, UpdateStatus>(
  UpdateController.new,
);
