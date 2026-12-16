import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Where releases come from. The release workflow
/// (.github/workflows/release.yml) publishes every platform's build here.
const releaseRepo = 'soloa715/labrador';
const releasesPage = 'https://github.com/$releaseRepo/releases';

/// This build's version, set by the release workflow with
/// --dart-define=LABRADOR_VERSION. Local and CI test builds are 'dev'.
const appVersion = String.fromEnvironment(
  'LABRADOR_VERSION',
  defaultValue: 'dev',
);

/// The store this copy came from, which then does the updating: set at
/// build time with --dart-define=LABRADOR_STORE=fdroid (or play,
/// homebrew, winget), and Flathub is noticed at run time. Null for the
/// installers from GitHub, which update themselves.
String? get managedBy {
  const store = String.fromEnvironment('LABRADOR_STORE');
  if (store.isNotEmpty) return store;
  if (Platform.environment.containsKey('FLATPAK_ID')) return 'Flathub';
  return null;
}

/// One published Labrador release.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.tag,
    required this.page,
    required this.notes,
    required this.assets,
  });

  /// Without the leading v, e.g. 0.3.1.
  final String version;
  final String tag;
  final String page;
  final String notes;

  /// Asset file name -> download URL.
  final Map<String, Uri> assets;

  factory AppRelease.fromGitHub(Map<String, dynamic> j) {
    final tag = j['tag_name'] as String;
    return AppRelease(
      version: tag.startsWith('v') ? tag.substring(1) : tag,
      tag: tag,
      page: j['html_url'] as String? ?? '$releasesPage/tag/$tag',
      notes: j['body'] as String? ?? '',
      assets: {
        for (final a in (j['assets'] as List? ?? const []).cast<Map>())
          a['name'] as String: Uri.parse(a['browser_download_url'] as String),
      },
    );
  }
}

/// Compares dotted versions numerically: 0.10.0 > 0.9.3. A pre-release
/// suffix (0.3.0-beta) sorts before the plain version.
int compareVersions(String a, String b) {
  (List<int>, String) parse(String v) {
    final dash = v.indexOf(RegExp(r'[-+]'));
    final core = dash < 0 ? v : v.substring(0, dash);
    final pre = dash < 0 || v[dash] == '+' ? '' : v.substring(dash + 1);
    final nums = [for (final p in core.split('.')) int.tryParse(p) ?? 0];
    while (nums.length < 3) {
      nums.add(0);
    }
    return (nums, pre);
  }

  final (na, pa) = parse(a);
  final (nb, pb) = parse(b);
  for (var i = 0; i < 3; i++) {
    if (na[i] != nb[i]) return na[i].compareTo(nb[i]);
  }
  if (pa == pb) return 0;
  if (pa.isEmpty) return 1;
  if (pb.isEmpty) return -1;
  return pa.compareTo(pb);
}

/// The release asset built for this device, or null when there is none
/// (e.g. Linux on ARM), in which case the app links to the release page.
String? assetFor(String os, Abi abi) => switch (os) {
  'android' => switch (abi) {
    Abi.androidArm64 => 'labrador-android-arm64-v8a.apk',
    Abi.androidArm => 'labrador-android-armeabi-v7a.apk',
    Abi.androidX64 => 'labrador-android-x86_64.apk',
    _ => null,
  },
  'windows' => abi == Abi.windowsX64 ? 'labrador-windows-x64-setup.exe' : null,
  // Flutter's macOS build is universal.
  'macos' => 'labrador-macos.dmg',
  'linux' => abi == Abi.linuxX64 ? 'labrador-linux-amd64.deb' : null,
  _ => null,
};

/// Talks to GitHub and downloads releases. Plain HTTPS to github.com, not
/// through the tailnet: updates work whatever the lab is doing.
class Updater {
  Updater({HttpClient Function()? client, Uri? api})
    : _client = client ?? HttpClient.new,
      api =
          api ??
          Uri.parse(
            'https://api.github.com/repos/$releaseRepo/releases/latest',
          );

  final HttpClient Function() _client;
  final Uri api;

  Future<HttpClientResponse> _get(HttpClient http, Uri url) async {
    final req = await http.getUrl(url);
    req.headers
      ..set(HttpHeaders.userAgentHeader, 'Labrador-updater')
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final res = await req.close();
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException('GitHub answered ${res.statusCode}', uri: url);
    }
    return res;
  }

  /// The newest published release (GitHub's "latest": not drafts or
  /// pre-releases).
  Future<AppRelease> latest() async {
    final http = _client()..connectionTimeout = const Duration(seconds: 15);
    try {
      final res = await _get(http, api).timeout(const Duration(seconds: 20));
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 20));
      return AppRelease.fromGitHub(jsonDecode(body) as Map<String, dynamic>);
    } finally {
      http.close(force: true);
    }
  }

  /// Downloads [asset] of [release] into [dir] and checks it against the
  /// release's SHA256SUMS. Reports progress from 0 to 1 when the size is
  /// known.
  Future<File> download(
    AppRelease release,
    String asset,
    Directory dir, {
    void Function(double progress)? onProgress,
  }) async {
    final url = release.assets[asset];
    if (url == null) throw StateError('${release.tag} has no $asset');
    final http = _client()..connectionTimeout = const Duration(seconds: 15);
    try {
      final want = await _expectedSum(http, release, asset);
      await dir.create(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}$asset');
      final res = await _get(http, url);
      final total = res.contentLength;
      final sink = file.openWrite();
      final hash = AccumulatorSink<Digest>();
      final hasher = sha256.startChunkedConversion(hash);
      var got = 0;
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          hasher.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress?.call(got / total);
        }
      } finally {
        await sink.close();
      }
      hasher.close();
      final sum = hash.events.single.toString();
      if (want != null && sum != want) {
        await file.delete();
        throw StateError('$asset is damaged (checksum mismatch); try again');
      }
      return file;
    } finally {
      http.close(force: true);
    }
  }

  Future<String?> _expectedSum(
    HttpClient http,
    AppRelease release,
    String asset,
  ) async {
    final url = release.assets['SHA256SUMS'];
    if (url == null) return null;
    final res = await _get(http, url);
    final sums = await res.transform(utf8.decoder).join();
    return parseSums(sums)[asset];
  }
}

/// Reads `sha256sum` output: `<hex>  <name>` per line.
Map<String, String> parseSums(String text) => {
  for (final line in const LineSplitter().convert(text))
    if (RegExp(r'^([0-9a-fA-F]{64}) [ *]?(.+)$').firstMatch(line.trim())
        case final m?)
      m[2]!: m[1]!.toLowerCase(),
};

/// Collects the single digest a chunked hash produces.
class AccumulatorSink<T> implements Sink<T> {
  final events = <T>[];
  @override
  void add(T event) => events.add(event);
  @override
  void close() {}
}

/// How a desktop build updates itself from the release's installer: where
/// it is installed, and the script that installs the new version once the
/// app has quit.
class DesktopInstall {
  DesktopInstall({required this.os, required this.executable});

  /// 'windows', 'linux' or 'macos'.
  final String os;

  /// The running app's executable (Platform.resolvedExecutable).
  final String executable;

  /// The folder (Windows, Linux) or .app bundle (macOS) to replace.
  String get target {
    final exe = File(executable);
    if (os == 'macos') {
      // Labrador.app/Contents/MacOS/labrador
      return exe.parent.parent.parent.path;
    }
    return exe.parent.path;
  }

  /// Whether this user can replace the installed files. An all-users
  /// install (Program Files, an /Applications owned by someone else) can't
  /// be, so the app links to the release page instead.
  Future<bool> writable() async {
    final dir = os == 'macos' ? Directory(target).parent : Directory(target);
    final probe = File(
      '${dir.path}${Platform.pathSeparator}.labrador-update-check-$pid',
    );
    try {
      await probe.writeAsString('');
      await probe.delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Installed from the .deb (in /opt), so updating needs the admin
  /// password: the script asks for it with pkexec.
  bool get needsAdmin => os == 'linux' && target.startsWith('/opt/');

  /// Whether the app can update itself here.
  Future<bool> canUpdate() async => needsAdmin || await writable();

  /// The script that waits for process [waitPid] to exit, installs
  /// [installer] over [target] and starts the app again.
  String script(String installer, int waitPid, String work) => switch (os) {
    'windows' => _windows(installer, waitPid),
    'macos' => _macos(installer, waitPid, work),
    _ =>
      needsAdmin
          ? _linuxPackage(installer, waitPid)
          : _linuxFolder(installer, waitPid, work),
  };

  String get scriptName =>
      os == 'windows' ? 'labrador-update.ps1' : 'labrador-update.sh';

  static String _sh(String s) => "'${s.replaceAll("'", r"'\''")}'";
  static String _ps(String s) => "'${s.replaceAll("'", "''")}'";

  /// The .deb, installed by apt after the system's password prompt. If
  /// that's cancelled, the release page opens instead.
  String _linuxPackage(String deb, int waitPid) =>
      '''
#!/bin/sh
# Labrador updater: installs the new package once the app has quit.
while kill -0 $waitPid 2>/dev/null; do sleep 0.3; done
if pkexec apt-get install -y --allow-downgrades ${_sh(deb)}; then
  rm -f ${_sh(deb)}
else
  xdg-open ${_sh(releasesPage)} >/dev/null 2>&1 &
fi
nohup ${_sh(executable)} >/dev/null 2>&1 &
''';

  /// A copy of the app in a folder this user owns (an older tarball
  /// install): unpack the .deb's app files over it.
  String _linuxFolder(String deb, int waitPid, String work) =>
      '''
#!/bin/sh
# Labrador updater: replaces ${_sh(target)} once the app has quit.
set -e
while kill -0 $waitPid 2>/dev/null; do sleep 0.3; done
work=${_sh(work)}
rm -rf "\$work/new" && mkdir -p "\$work/new"
dpkg-deb -x ${_sh(deb)} "\$work/new"
cp -a "\$work/new/opt/labrador/." ${_sh(target)}/
rm -rf "\$work/new" ${_sh(deb)}
cd ${_sh(target)}
nohup ${_sh(executable)} >/dev/null 2>&1 &
''';

  /// Copies the app out of the disk image over the installed one.
  String _macos(String dmg, int waitPid, String work) =>
      '''
#!/bin/sh
# Labrador updater: replaces ${_sh(target)} once the app has quit.
set -e
while kill -0 $waitPid 2>/dev/null; do sleep 0.3; done
work=${_sh(work)}
mnt="\$work/mnt"
rm -rf "\$work/new" "\$mnt" && mkdir -p "\$work/new" "\$mnt"
hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "\$mnt" ${_sh(dmg)} >/dev/null
app=\$(ls -d "\$mnt"/*.app | head -n 1)
ditto "\$app" "\$work/new/new.app"
hdiutil detach "\$mnt" -force >/dev/null || true
xattr -dr com.apple.quarantine "\$work/new/new.app" 2>/dev/null || true
rm -rf ${_sh('$target.old')}
mv ${_sh(target)} ${_sh('$target.old')}
mv "\$work/new/new.app" ${_sh(target)}
rm -rf ${_sh('$target.old')} "\$work/new" "\$mnt" ${_sh(dmg)}
open ${_sh(target)}
''';

  /// Runs the installer silently into the folder the app runs from, for
  /// this user only (no admin prompt).
  String _windows(String setup, int waitPid) =>
      '''
# Labrador updater: installs the new version into ${_ps(target)} once the app has quit.
\$ErrorActionPreference = 'Stop'
Wait-Process -Id $waitPid -ErrorAction SilentlyContinue
\$p = Start-Process -FilePath ${_ps(setup)} -Wait -PassThru -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CURRENTUSER', ('/DIR="' + ${_ps(target)} + '"'))
if (\$p.ExitCode -ne 0) { throw "Setup exited with \$(\$p.ExitCode)" }
Remove-Item -Force ${_ps(setup)}
Start-Process -FilePath ${_ps(executable)} -WorkingDirectory ${_ps(target)}
''';

  /// Writes the script next to [installer] and starts it detached. The
  /// caller then quits the app so the script can install over it.
  Future<void> launch(File installer, {int? waitPid}) async {
    final work = installer.parent.path;
    final file = File('$work${Platform.pathSeparator}$scriptName');
    await file.writeAsString(script(installer.path, waitPid ?? pid, work));
    if (os == 'windows') {
      await Process.start('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        file.path,
      ], mode: ProcessStartMode.detached);
    } else {
      await Process.start('/bin/sh', [
        file.path,
      ], mode: ProcessStartMode.detached);
    }
  }
}
