import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/update/updater.dart';

void main() {
  test('versions compare by number, pre-releases first', () {
    expect(compareVersions('0.10.0', '0.9.3'), greaterThan(0));
    expect(compareVersions('1.0.0', '1.0.0'), 0);
    expect(compareVersions('1.0', '1.0.0'), 0);
    expect(compareVersions('0.2.0', '0.2.1'), lessThan(0));
    expect(compareVersions('0.3.0-beta', '0.3.0'), lessThan(0));
    expect(compareVersions('0.3.0+5', '0.3.0'), 0);
    // A development build is older than any release.
    expect(compareVersions('0.0.1', 'dev'), greaterThan(0));
  });

  test('each platform gets its own build', () {
    expect(
      assetFor('android', Abi.androidArm64),
      'labrador-android-arm64-v8a.apk',
    );
    expect(
      assetFor('android', Abi.androidArm),
      'labrador-android-armeabi-v7a.apk',
    );
    expect(assetFor('android', Abi.androidX64), 'labrador-android-x86_64.apk');
    expect(assetFor('windows', Abi.windowsX64), 'labrador-windows-x64.zip');
    expect(assetFor('windows', Abi.windowsArm64), isNull);
    expect(assetFor('macos', Abi.macosArm64), 'labrador-macos.zip');
    expect(assetFor('macos', Abi.macosX64), 'labrador-macos.zip');
    expect(assetFor('linux', Abi.linuxX64), 'labrador-linux-x64.tar.gz');
    expect(assetFor('linux', Abi.linuxArm64), isNull);
  });

  test(
    'the release workflow names its files the way the updater looks for them',
    () {
      final wf = File('../.github/workflows/release.yml').readAsStringSync();
      for (final name in [
        'labrador-android-\$abi.apk',
        'labrador-windows-x64.zip',
        'labrador-macos.zip',
        'labrador-linux-x64.tar.gz',
        'SHA256SUMS',
      ]) {
        expect(wf, contains(name));
      }
      for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
        expect(wf, contains(abi));
      }
    },
  );

  test('reads sha256sum output', () {
    final a = 'a' * 64, b = 'B' * 64;
    expect(parseSums('$a  one.zip\n$b *two.apk\nnoise\n'), {
      'one.zip': a,
      'two.apk': 'b' * 64,
    });
  });

  group('GitHub', () {
    late HttpServer server;
    late Updater updater;
    final payload = utf8.encode('new build ' * 5000);
    var sums = '';

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final base = 'http://127.0.0.1:${server.port}';
      sums = '${sha256.convert(payload)}  labrador-linux-x64.tar.gz\n';
      server.listen((req) async {
        final res = req.response;
        switch (req.uri.path) {
          case '/latest':
            expect(req.headers.value('user-agent'), 'Labrador-updater');
            res.write(
              jsonEncode({
                'tag_name': 'v0.4.2',
                'html_url':
                    'https://github.com/soloa715/labrador/releases/tag/v0.4.2',
                'body': 'Notes',
                'assets': [
                  for (final n in ['labrador-linux-x64.tar.gz', 'SHA256SUMS'])
                    {'name': n, 'browser_download_url': '$base/dl/$n'},
                ],
              }),
            );
          case '/dl/labrador-linux-x64.tar.gz':
            res.contentLength = payload.length;
            res.add(payload);
          case '/dl/SHA256SUMS':
            res.write(sums);
          default:
            res.statusCode = 404;
        }
        await res.close();
      });
      updater = Updater(api: Uri.parse('$base/latest'));
    });
    tearDown(() => server.close(force: true));

    test('finds the latest release and downloads a verified build', () async {
      final r = await updater.latest();
      expect(r.version, '0.4.2');
      expect(r.notes, 'Notes');
      expect(r.assets.keys, contains('labrador-linux-x64.tar.gz'));

      final dir = await Directory.systemTemp.createTemp('lbr-upd');
      addTearDown(() => dir.delete(recursive: true));
      final progress = <double>[];
      final f = await updater.download(
        r,
        'labrador-linux-x64.tar.gz',
        dir,
        onProgress: progress.add,
      );
      expect(await f.readAsBytes(), payload);
      expect(progress.last, 1.0);
    });

    test('a damaged download is thrown away', () async {
      sums = '${'0' * 64}  labrador-linux-x64.tar.gz\n';
      final r = await updater.latest();
      final dir = await Directory.systemTemp.createTemp('lbr-upd');
      addTearDown(() => dir.delete(recursive: true));
      await expectLater(
        updater.download(r, 'labrador-linux-x64.tar.gz', dir),
        throwsA(isA<StateError>()),
      );
      expect(dir.listSync(), isEmpty);
    });
  });

  // Runs the real replace-and-restart script for the OS the test runs on
  // (Linux here and in CI's Linux job; Windows and macOS in their jobs).
  test('the desktop script waits for the app to quit, swaps the files and restarts it', () async {
    final os = Platform.operatingSystem;
    final root = await Directory.systemTemp.createTemp('lbr-swap');
    addTearDown(() => root.delete(recursive: true));
    String p(String rel) =>
        '${root.path}/$rel'.replaceAll('/', Platform.pathSeparator);
    final marker = File(p('relaunched'));

    // The "installed" app, and the new build packed the way the release
    // workflow packs it.
    late String exe, target, archive;
    final fresh = Directory(p('fresh'))..createSync();
    switch (os) {
      case 'linux':
        target = p('install');
        exe = '$target/labrador';
        Directory('$target/data').createSync(recursive: true);
        File('$target/data/version').writeAsStringSync('old');
        File('$target/keep').writeAsStringSync('user file');
        Directory('${fresh.path}/bundle/data').createSync(recursive: true);
        File('${fresh.path}/bundle/data/version').writeAsStringSync('new');
        File('${fresh.path}/bundle/labrador')
            .writeAsStringSync('#!/bin/sh\necho ok > "${marker.path}"\n');
        await Process.run('chmod', ['+x', '${fresh.path}/bundle/labrador']);
        File(exe).writeAsStringSync('old');
        archive = p('dl/labrador-linux-x64.tar.gz');
        Directory(p('dl')).createSync();
        final t = await Process.run('tar', [
          '-czf',
          archive,
          '-C',
          fresh.path,
          'bundle',
        ]);
        expect(t.exitCode, 0, reason: '${t.stderr}');
      case 'windows':
        target = p('install');
        exe = '$target\\labrador.cmd';
        Directory('$target\\data').createSync(recursive: true);
        File('$target\\data\\version').writeAsStringSync('old');
        File('$target\\keep').writeAsStringSync('user file');
        File(exe).writeAsStringSync('old');
        Directory('${fresh.path}\\data').createSync();
        File('${fresh.path}\\data\\version').writeAsStringSync('new');
        File('${fresh.path}\\labrador.cmd')
            .writeAsStringSync('@echo ok > "${marker.path}"\r\n');
        Directory(p('dl')).createSync();
        archive = p('dl/labrador-windows-x64.zip');
        final t = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          "Compress-Archive -Path '${fresh.path}\\*' -DestinationPath '$archive'",
        ]);
        expect(t.exitCode, 0, reason: '${t.stderr}');
      case 'macos':
        target = p('Apps/labrador.app');
        exe = '$target/Contents/MacOS/labrador';
        Directory('$target/Contents/MacOS').createSync(recursive: true);
        File(exe).writeAsStringSync('old');
        final app = '${fresh.path}/labrador.app/Contents';
        Directory('$app/MacOS').createSync(recursive: true);
        File('$app/MacOS/labrador').writeAsStringSync('new');
        Directory(p('dl')).createSync();
        archive = p('dl/labrador-macos.zip');
        final t = await Process.run('ditto', [
          '-c',
          '-k',
          '--keepParent',
          '${fresh.path}/labrador.app',
          archive,
        ]);
        expect(t.exitCode, 0, reason: '${t.stderr}');
      default:
        return;
    }

    final install = DesktopInstall(os: os, executable: exe);
    expect(install.target, target);
    expect(await install.writable(), isTrue);

    // Stand-in for the running app: the script must wait for it.
    final app = await Process.start(
      os == 'windows' ? 'powershell' : 'sleep',
      os == 'windows' ? ['-NoProfile', '-Command', 'Start-Sleep 2'] : ['2'],
    );
    final started = DateTime.now();
    final work = File(archive).parent.path;
    final script = File('$work${Platform.pathSeparator}${install.scriptName}')
      ..writeAsStringSync(install.script(archive, app.pid, work));
    final run = await Process.run(
      os == 'windows' ? 'powershell' : '/bin/sh',
      os == 'windows'
          ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script.path]
          : [script.path],
    );
    expect(
      DateTime.now().difference(started),
      greaterThan(const Duration(milliseconds: 1500)),
      reason: 'replaced the files while the app was still running',
    );
    if (os == 'macos') {
      // `open` can't start a stand-in bundle; the swap is what matters.
      expect(File(exe).readAsStringSync(), 'new');
      expect(Directory('$target.old').existsSync(), isFalse);
      return;
    }
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    expect(File(p('install/data/version')).readAsStringSync(), 'new');
    expect(File(p('install/keep')).readAsStringSync(), 'user file');
    expect(File(archive).existsSync(), isFalse);
    for (var i = 0; i < 50 && !marker.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(
      marker.existsSync(),
      isTrue,
      reason: 'the new version was not started',
    );
  }, timeout: const Timeout(Duration(minutes: 1)));
}
