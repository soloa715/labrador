import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';
import '../workloads_ui.dart';

/// Pterodactyl's client API with an account's API key. Works with panel 1
/// and 2.
class PterodactylClient {
  PterodactylClient(this.api);
  final ServiceApi api;

  static const _mb = 1024 * 1024;

  /// Most servers read in one go; each needs a request of its own.
  static const maxServers = 50;

  Future<({List<Map<String, Object?>> servers, int total})> _list() async {
    final r = (await api.get(
      '/api/client',
      query: {'per_page': maxServers},
    )).asMap;
    final servers = [for (final s in r.list('data')) s.asMap.obj('attributes')];
    return (
      servers: servers,
      total: r.obj('meta').obj('pagination').integer('total', servers.length),
    );
  }

  /// Load and power state, or null while the panel can't say (installing,
  /// suspended, node offline).
  Future<Map<String, Object?>?> _resources(String id) async {
    try {
      return (await api.get('/api/client/servers/$id/resources')).asMap
          .obj('attributes');
    } on ApiException catch (e) {
      if (e.status == 0 || e.status == 401) rethrow;
      return null;
    }
  }

  Future<List<Workload>> servers() async {
    final servers = (await _list()).servers;
    final out = <Workload>[];
    // A few at a time, so a small panel isn't hit with 50 requests at once.
    for (var i = 0; i < servers.length; i += 8) {
      out.addAll(
        await Future.wait(
          servers.skip(i).take(8).map((s) async {
            final blocked = _blocked(s);
            return _workload(
              s,
              blocked,
              blocked == null ? await _resources(s.str('identifier')) : null,
            );
          }),
        ),
      );
    }
    return out;
  }

  /// Why a server can't be used right now, if it can't.
  static String? _blocked(Map<String, Object?> s) {
    if (s.boolean('is_node_under_maintenance')) {
      return 'Node under maintenance';
    }
    if (s.boolean('is_transferring')) return 'Moving to another node';
    return switch (s.str('status')) {
      '' => null,
      'installing' => 'Installing',
      'install_failed' || 'reinstall_failed' => 'Install failed',
      'suspended' => 'Suspended',
      'restoring_backup' => 'Restoring a backup',
      final other => other.replaceAll('_', ' '),
    };
  }

  static Workload _workload(
    Map<String, Object?> s,
    String? blocked,
    Map<String, Object?>? now,
  ) {
    final state = now?.str('current_state') ?? '';
    final r = now?.obj('resources') ?? const <String, Object?>{};
    final on = state == 'running' || state == 'starting' || state == 'stopping';
    final limit = s.obj('limits').integer('memory');
    final uptime = Duration(milliseconds: r.integer('uptime'));
    return Workload(
      id: s.str('identifier'),
      name: s.str('name'),
      kind: WorkloadKind.game,
      running: on,
      health: on && state != 'running' ? state : null,
      state:
          blocked ??
          switch (state) {
            '' => 'Its node isn\'t answering',
            'running' when uptime.inMinutes > 0 =>
              'Up ${formatDuration(uptime)}',
            _ => state[0].toUpperCase() + state.substring(1),
          },
      group: s.str('node').isEmpty ? null : s.str('node'),
      // The panel counts 100% per core.
      cpu: on ? r.number('cpu_absolute') / 100 : null,
      memory: on ? r.integer('memory_bytes') : null,
      // 0 means no limit.
      memoryMax: on && limit > 0 ? limit * _mb : null,
      actions: now == null
          ? const {}
          : on
          ? {WorkloadAction.stop, WorkloadAction.restart}
          : {WorkloadAction.start},
    );
  }

  Future<int> total() async => (await _list()).total;

  Future<void> power(String id, WorkloadAction a) => api.post(
    '/api/client/servers/$id/power',
    body: {
      'signal': switch (a) {
        WorkloadAction.start => 'start',
        WorkloadAction.stop || WorkloadAction.shutdown => 'stop',
        _ => 'restart',
      },
    },
  );

  Future<void> command(String id, String text) =>
      api.post('/api/client/servers/$id/command', body: {'command': text});

  /// The last console lines. Panel 2 has an address for them; panel 1 only
  /// gives them out over the WebSocket its own web page uses.
  Future<String> console(String id) async {
    if (api.session['noLogs'] != 'yes') {
      try {
        final r = (await api.get('/api/client/servers/$id/logs')).asMap
            .obj('attributes');
        return plain(r.list('lines').join('\n'));
      } on ApiException catch (e) {
        if (e.status != 404 && e.status != 405) rethrow;
        api.session['noLogs'] = 'yes';
      }
    }
    final t = api.transport;
    if (t is! SocketTransport) {
      throw const ApiException(
        0,
        'Pterodactyl 1 only shows its console to devices that talk to it directly. Open its web page, or update the panel to version 2.',
      );
    }
    final d = (await api.get('/api/client/servers/$id/websocket')).asMap
        .obj('data');
    final token = d.str('token');
    final socket = await t.connect(
      Uri.parse(d.str('socket')),
      // Wings only talks to pages of its own panel.
      headers: {'Origin': issuer(token) ?? api.base},
      trustSelfSigned: api.trustSelfSigned,
    );
    final lines = <String>[];
    var asked = false;
    // The log comes in one burst; a moment without lines ends it. (Load
    // figures keep coming every second, so the socket is never quiet.)
    Timer? quiet;
    void wait(Duration d) {
      quiet?.cancel();
      quiet = Timer(d, socket.close);
    }

    try {
      wait(const Duration(seconds: 10));
      socket.add(
        jsonEncode({
          'event': 'auth',
          'args': [token],
        }),
      );
      await for (final m in socket) {
        final e = (jsonDecode('$m') as Object?).asMap;
        switch (e.str('event')) {
          case 'auth success' when !asked:
            asked = true;
            socket.add(jsonEncode({'event': 'send logs', 'args': <String>[]}));
            wait(const Duration(milliseconds: 1500));
          case 'console output' || 'install output':
            lines.addAll(e.list('args').map((a) => '$a'));
            if (asked && lines.length < 2000) {
              wait(const Duration(milliseconds: 300));
            }
          case 'jwt error' || 'daemon error':
            throw ApiException(200, e.list('args').join(' '));
        }
      }
    } finally {
      quiet?.cancel();
      unawaited(socket.close());
    }
    if (!asked) {
      throw const ApiException(0, 'The game server\'s node didn\'t answer.');
    }
    return plain(lines.join('\n'));
  }

  /// The panel's own address, from the console token it signed.
  static String? issuer(String jwt) {
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    try {
      final body = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      return (jsonDecode(body) as Object?).asMap.strOrNull('iss');
    } on FormatException {
      return null;
    }
  }

  /// Console text without colour codes and other terminal control.
  static String plain(String s) => s
      .replaceAll(RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]'), '')
      .replaceAll(RegExp(r'\x1B\][^\x07]*\x07'), '')
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F]'), '');
}

/// Pterodactyl: game servers with load, power and a console.
class PterodactylIntegration extends Integration implements WorkloadHost {
  PterodactylIntegration();

  @override
  String get id => 'pterodactyl';

  late final serversData = serviceData(
    workloads,
    poll: const Duration(seconds: 15),
  );

  @override
  Future<List<Workload>> workloads(ServiceApi api) =>
      PterodactylClient(api).servers();

  @override
  Future<void> act(ServiceApi api, Workload w, WorkloadAction a) =>
      PterodactylClient(api).power(w.id, a);

  @override
  Future<String?> logs(ServiceApi api, Workload w) =>
      PterodactylClient(api).console(w.id);

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final servers = await PterodactylClient(api).servers();
    final on = servers.where((s) => s.running).toList();
    return [
      Metric('${on.length}/${servers.length}', 'Running'),
      Metric(
        formatBytes(on.fold(0, (a, s) => a + (s.memory ?? 0))),
        'Memory in use',
      ),
    ];
  }

  @override
  List<Widget> sections(ServiceInstance s) => [
    WorkloadsCard(
      host: this,
      data: serversData,
      service: s,
      openLogs: (w) => GameConsole(service: s, workload: w),
    ),
  ];
}

/// A game server's console: its latest lines, refreshed every few seconds,
/// and a box to send commands.
class GameConsole extends ConsumerStatefulWidget {
  const GameConsole({super.key, required this.service, required this.workload});
  final ServiceInstance service;
  final Workload workload;

  @override
  ConsumerState<GameConsole> createState() => _GameConsoleState();
}

class _GameConsoleState extends ConsumerState<GameConsole> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  Timer? _timer;
  String? _text;
  Object? _error;
  bool _busy = false;

  static const _every = Duration(seconds: 5);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<PterodactylClient> _client() async => PterodactylClient(
    await ref.read(serviceApiProvider(widget.service.id).future),
  );

  Future<void> _load() async {
    _timer?.cancel();
    try {
      final text = await (await _client()).console(widget.workload.id);
      if (!mounted) return;
      // Stay at the end unless the user scrolled up to read.
      final atEnd =
          !_scroll.hasClients ||
          _scroll.position.maxScrollExtent - _scroll.offset < 40;
      setState(() {
        _text = text;
        _error = null;
      });
      if (atEnd) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
    }
    _timer = Timer(_every, _load);
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await (await _client()).command(widget.workload.id, text);
      _input.clear();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (mounted) await _load();
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiException && e.status == 502
                  ? 'The server has to be running to take commands.'
                  : '$e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.workload.name)),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: _error != null && _text == null
                ? Padding(
                    padding: const EdgeInsets.all(LabSpace.s4),
                    child: ErrorText(_error!),
                  )
                : _text == null
                ? const Center(child: CircularProgressIndicator())
                : Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: const EdgeInsets.all(LabSpace.s4),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: SelectableText(
                          key: const ValueKey('consoleText'),
                          _text!.trim().isEmpty
                              ? 'Nothing in the console yet.'
                              : _text!,
                          style: context.labText.mono,
                        ),
                      ),
                    ),
                  ),
          ),
          if (_error != null && _text != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: LabSpace.s4),
              child: ErrorText(_error!),
            ),
          Padding(
            padding: const EdgeInsets.all(LabSpace.s3),
            child: TextField(
              key: const ValueKey('consoleInput'),
              controller: _input,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: 'Type a command',
                suffixIcon: IconButton(
                  key: const ValueKey('consoleSend'),
                  tooltip: 'Send',
                  icon: const Icon(Icons.send),
                  onPressed: _busy ? null : _send,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
