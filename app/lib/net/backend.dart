import 'dart:io';

import 'package:labrador_core/labrador_core.dart';

/// The part of labrador-core the app uses. [CoreBackend] is the real,
/// in-process core; tests swap in a fake.
abstract class NetBackend {
  ProxyInfo start();
  CoreStatus status();
  Future<void> tailnetUp({
    String? controlUrl,
    String? authKey,
    required String hostname,
    required String stateDir,
    List<int>? stateKey,
  });
  Future<void> tailnetDown({bool logout = false});
  Future<void> wireGuardUp(String config);
  void wireGuardDown();
  Future<List<String>> scan(List<String> targets);

  /// A loopback URL serving [target] for web views; [headers] go with
  /// every request (a Labrador server's device token).
  ForwardInfo forward(String target, {Map<String, String> headers});
  String route(String hostPort);
  List<String> logs();

  /// An HttpClient whose traffic goes through the lab connection.
  /// [context] adds a client certificate (see AccessGate).
  HttpClient httpClient({SecurityContext? context});
}

class CoreBackend implements NetBackend {
  CoreBackend([LabradorCore? core]) : core = core ?? LabradorCore.instance;
  final LabradorCore core;
  ProxyInfo? _proxy;

  @override
  ProxyInfo start() => _proxy = core.start();

  @override
  CoreStatus status() => core.status();

  @override
  Future<void> tailnetUp({
    String? controlUrl,
    String? authKey,
    required String hostname,
    required String stateDir,
    List<int>? stateKey,
  }) async {
    await _sendInterfaces();
    core.tailnetUp(
      controlUrl: controlUrl,
      authKey: authKey,
      hostname: hostname,
      stateDir: stateDir,
      stateKey: stateKey,
    );
  }

  /// Android 11+ hides interfaces from Go; give them to the core from Dart.
  Future<void> _sendInterfaces() async {
    if (!Platform.isAndroid) return;
    final list = await NetworkInterface.list(includeLoopback: true);
    await core.setHostInterfaces([
      for (final i in list)
        {
          'name': i.name,
          'index': i.index,
          'addresses': [for (final a in i.addresses) a.address],
        },
    ]);
  }

  @override
  Future<void> tailnetDown({bool logout = false}) =>
      core.tailnetDown(logout: logout);

  @override
  Future<void> wireGuardUp(String config) => core.wireGuardUp(config);

  @override
  void wireGuardDown() => core.wireGuardDown();

  @override
  Future<List<String>> scan(List<String> targets) => core.scan(targets);

  @override
  ForwardInfo forward(
    String target, {
    Map<String, String> headers = const {},
  }) => core.forward(target, headers: headers);

  @override
  String route(String hostPort) => core.route(hostPort);

  @override
  List<String> logs() => core.logs();

  @override
  HttpClient httpClient({SecurityContext? context}) => proxiedHttpClient(
    _proxy ?? start(),
    client: HttpClient(context: context),
  );
}
