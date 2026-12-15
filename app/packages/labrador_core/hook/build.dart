// Native build hook: compiles labrador-core (Go, in ../../../core) into a
// library for the target platform and registers it as a code asset. Runs
// automatically during `flutter build`, `flutter run` and `dart test`.
//
// Toolchain handling (NDK clang for Android, xcrun clang plus an
// archive-to-dylib step for iOS, header padding on macOS) follows the
// MIT-licensed hook in danReynolds/tailscale_dart.
//
// Hooks run with a filtered environment (PATH, HOME, ANDROID_HOME…; no GO*
// variables except GOPATH), so `go` must be on PATH. Go's default
// GOTOOLCHAIN=auto fetches the toolchain core/go.mod asks for.

import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:path/path.dart' as p;

const _assetId = 'src/bindings.dart';
const _goTags = ['ts_omit_logtail'];

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final code = input.config.code;
    final os = code.targetOS;
    final outDir = input.outputDirectory;
    final libName = os.dylibFileName('labrador_core');
    final libPath = outDir.resolve(libName).toFilePath();
    final coreDir = p.normalize(
      p.join(input.packageRoot.toFilePath(), '..', '..', '..', 'core'),
    );

    final inputs = _goInputs(coreDir);
    if (!_upToDate(libPath, inputs)) {
      await _goBuild(code, coreDir, outDir, libPath);
    }
    for (final f in inputs) {
      output.dependencies.add(f.uri);
    }

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: _assetId,
        file: Uri.file(libPath),
        linkMode: DynamicLoadingBundled(),
      ),
    );
  });
}

Future<void> _goBuild(
  CodeConfig code,
  String coreDir,
  Uri outDir,
  String libPath,
) async {
  final os = code.targetOS;
  final isIOS = os == OS.iOS;
  final env = <String, String>{
    'GOOS': _goos(os),
    'GOARCH': _goarch(code.targetArchitecture),
    'CGO_ENABLED': '1',
  };
  final tags = [..._goTags];

  if (os == OS.android) {
    // No raw sockets or route-table probes inside an Android app sandbox.
    tags.addAll(['ts_omit_listenrawdisco', 'ts_omit_portmapper']);
    _android(env, code);
  } else if (isIOS) {
    await _ios(env, code.iOS, code.targetArchitecture);
  } else if (os == OS.macOS) {
    // Flutter builds each architecture separately and lipo's them, so
    // cross-compile for the requested arch and keep header room for
    // install_name_tool.
    final sdk = (await Process.run('xcrun', [
      '--sdk',
      'macosx',
      '--show-sdk-path',
    ])).stdout.toString().trim();
    final v = code.macOS.deploymentVersion;
    final archFlag = code.targetArchitecture == Architecture.arm64
        ? 'arm64'
        : 'x86_64';
    final flags = [
      if (sdk.isNotEmpty) '-isysroot $sdk',
      '-arch $archFlag',
      '-mmacosx-version-min=${v.major}.${v.minor}',
    ].join(' ');
    if (sdk.isNotEmpty) env['SDKROOT'] = sdk;
    env['CGO_CFLAGS'] = flags;
    env['CGO_LDFLAGS'] = '$flags -headerpad_max_install_names';
  }

  final goOut = isIOS
      ? outDir.resolve('liblabrador_core.a').toFilePath()
      : libPath;
  final goArgs = [
    'build',
    '-buildmode=${isIOS ? 'c-archive' : 'c-shared'}',
    '-trimpath',
    '-ldflags=-s -w',
    '-tags=${tags.join(',')}',
    '-o',
    goOut,
    './ffi',
  ];
  const go = 'go';
  final r = await Process.run(
    go,
    goArgs,
    environment: env,
    workingDirectory: coreDir,
  );
  if (r.exitCode != 0) {
    throw Exception(
      'labrador-core: go ${goArgs.join(' ')} failed (GOOS=${env['GOOS']} '
      'GOARCH=${env['GOARCH']}):\n${r.stderr}\n${r.stdout}\n'
      'Go must be on PATH; GOTOOLCHAIN=auto fetches the version core/go.mod needs.',
    );
  }
  if (isIOS) await _archiveToDylib(env, goOut, libPath);
}

List<File> _goInputs(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where(
      (f) => const {
        '.go',
        '.mod',
        '.sum',
        '.c',
        '.h',
      }.contains(p.extension(f.path)),
    )
    .where((f) => !f.path.endsWith('_test.go'))
    .toList();

bool _upToDate(String out, List<File> inputs) {
  final f = File(out);
  if (!f.existsSync()) return false;
  final t = f.statSync().modified;
  return inputs.every((i) => !i.statSync().modified.isAfter(t));
}

String _goos(OS os) => switch (os) {
  OS.android => 'android',
  OS.iOS => 'ios',
  OS.linux => 'linux',
  OS.macOS => 'darwin',
  OS.windows => 'windows',
  _ => throw UnsupportedError('labrador-core: unsupported OS $os'),
};

String _goarch(Architecture a) => switch (a) {
  Architecture.arm64 => 'arm64',
  Architecture.x64 => 'amd64',
  Architecture.arm => 'arm',
  Architecture.ia32 => '386',
  _ => throw UnsupportedError('labrador-core: unsupported arch $a'),
};

void _android(Map<String, String> env, CodeConfig code) {
  final arch = code.targetArchitecture;
  // Prefer the NDK clang Flutter hands us; fall back to finding the NDK.
  String? bin;
  final cc = code.cCompiler?.compiler;
  if (cc != null) bin = p.dirname(cc.toFilePath());
  if (bin == null) {
    final ndk = _findNdk();
    if (ndk == null) {
      throw Exception(
        'labrador-core: Android NDK not found (set ANDROID_NDK_HOME or ANDROID_HOME).',
      );
    }
    final host = Platform.isWindows
        ? 'windows-x86_64'
        : Platform.isMacOS
        ? 'darwin-x86_64'
        : 'linux-x86_64';
    bin = p.join(ndk, 'toolchains', 'llvm', 'prebuilt', host, 'bin');
  }
  final triple = switch (arch) {
    Architecture.arm64 => 'aarch64-linux-android',
    Architecture.arm => 'armv7a-linux-androideabi',
    Architecture.x64 => 'x86_64-linux-android',
    Architecture.ia32 => 'i686-linux-android',
    _ => throw UnsupportedError('labrador-core: Android arch $arch'),
  };
  if (arch == Architecture.arm) env['GOARM'] = '7';
  final api = code.android.targetNdkApi;
  final ext = Platform.isWindows ? '.cmd' : '';
  env['CC'] = p.join(bin, '$triple$api-clang$ext');
  env['CXX'] = p.join(bin, '$triple$api-clang++$ext');
}

String? _findNdk() {
  final direct = Platform.environment['ANDROID_NDK_HOME'];
  if (direct != null && Directory(direct).existsSync()) return direct;
  final home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
  for (final sdk in [
    Platform.environment['ANDROID_HOME'],
    Platform.environment['ANDROID_SDK_ROOT'],
    if (Platform.isMacOS) '$home/Library/Android/sdk',
    if (Platform.isLinux) '$home/Android/Sdk',
    if (Platform.isWindows)
      '${Platform.environment['LOCALAPPDATA']}\\Android\\Sdk',
  ]) {
    if (sdk == null) continue;
    final d = Directory(p.join(sdk, 'ndk'));
    if (!d.existsSync()) continue;
    final versions =
        d.listSync().whereType<Directory>().map((e) => e.path).toList()..sort();
    if (versions.isNotEmpty) return versions.last;
  }
  return null;
}

Future<void> _ios(
  Map<String, String> env,
  IOSCodeConfig ios,
  Architecture arch,
) async {
  final sdk = ios.targetSdk.type;
  final v = ios.deploymentVersion;
  final min = '${v.major}.${v.minor}';
  final versionFlag = sdk == IOSSdk.iPhoneSimulator.type
      ? '-mios-simulator-version-min=$min'
      : '-miphoneos-version-min=$min';
  Future<String> xcrun(List<String> a) async {
    final r = await Process.run('xcrun', a);
    if (r.exitCode != 0) throw Exception('xcrun ${a.join(' ')}: ${r.stderr}');
    return (r.stdout as String).trim();
  }

  final cc = await xcrun(['--sdk', sdk, '--find', 'clang']);
  final sdkPath = await xcrun(['--sdk', sdk, '--show-sdk-path']);
  final archFlag = arch == Architecture.arm64 ? 'arm64' : 'x86_64';
  final flags = '-isysroot $sdkPath -arch $archFlag $versionFlag';
  env['CC'] = cc;
  env['CXX'] = cc.replaceAll('clang', 'clang++');
  env['CGO_CFLAGS'] = flags;
  env['CGO_LDFLAGS'] = flags;
  if (sdk == IOSSdk.iPhoneSimulator.type) {
    // Go names the simulator target ios as well; the SDK flags pick it.
    env['GOOS'] = 'ios';
  }
}

/// Go has no c-shared mode for iOS, while Flutter's native assets want a
/// dynamic library, so link the archive into one with an @rpath install name.
Future<void> _archiveToDylib(
  Map<String, String> env,
  String archive,
  String dylib,
) async {
  final flags = (env['CGO_CFLAGS'] ?? '').split(' ').where((s) => s.isNotEmpty);
  final args = [
    ...flags,
    '-fpic',
    '-shared',
    '-Wl,-all_load',
    archive,
    '-framework',
    'CoreFoundation',
    '-framework',
    'Security',
    '-lresolv',
    '-o',
    dylib,
    '-headerpad_max_install_names',
    '-install_name',
    '@rpath/${p.basename(dylib)}',
  ];
  final r = await Process.run(env['CC']!, args);
  if (r.exitCode != 0) {
    throw Exception('labrador-core: linking iOS dylib failed:\n${r.stderr}');
  }
}
