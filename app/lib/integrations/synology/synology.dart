import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:material_ui/material_ui.dart';

import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../../model/service.dart';
import '../../state/services.dart';
import '../api.dart';
import '../integration.dart';
import '../ui.dart';

class SynologyVolume {
  const SynologyVolume({
    required this.name,
    required this.status,
    required this.used,
    required this.total,
    this.raid = '',
  });
  final String name, status, raid;
  final int used, total;
  double get fraction => total == 0 ? 0 : used / total;
}

class SynologyDisk {
  const SynologyDisk({
    required this.name,
    required this.status,
    this.smart = '',
    this.model = '',
    this.size = 0,
    this.temp,
    this.badSectors = false,
    this.wornOut = false,
  });
  final String name, status, smart, model;
  final int size;
  final int? temp;
  final bool badSectors, wornOut;

  bool get ok =>
      status == 'normal' &&
      (smart.isEmpty || smart == 'normal') &&
      !badSectors &&
      !wornOut;
}

/// The account uses 2-step sign-in: DSM wants a code once.
class SynologyCodeNeeded extends ApiException {
  const SynologyCodeNeeded([
    String message = 'This account signs in with a one-time code.',
  ]) : super(403, message);
}

/// Synology DSM 7's web API: sign in for a session id, then read storage.
class SynologyClient {
  SynologyClient(this.api);
  final ServiceApi api;

  static const _entry = '/webapi/entry.cgi';

  /// Sign-ins under way, so two cards loading at once sign in once.
  static final _signingIn = Expando<Future<void>>();

  /// Signs in, with [code] when DSM asked for one.
  Future<void> login({String? code}) => code != null
      ? _login(code)
      : _signingIn[api] ??= _login(null)
            .whenComplete(() => _signingIn[api] = null);

  /// DSM blocks addresses that keep failing, so a refusal holds for half an
  /// hour, or until the service is edited or a code is given.
  static const _hold = Duration(minutes: 30);

  Future<void> _login(String? code) async {
    final [refused, ...at] = (api.session['refused'] ?? '').split('@');
    if (code == null &&
        refused.isNotEmpty &&
        DateTime.now().difference(DateTime.parse(at.single)) < _hold) {
      throw _refusal(refused);
    }
    api.session.remove('sid');
    final device = await api.device?.read();
    final r = (await api.postForm(_entry, {
      'api': 'SYNO.API.Auth',
      'version': '6',
      'method': 'login',
      'format': 'sid',
      'account': api.username ?? '',
      'passwd': api.secret ?? '',
      if (code != null) ...{'otp_code': code, 'enable_device_token': 'yes'},
      if (code != null || device != null) 'device_name': 'Labrador',
      if (code == null) 'device_id': ?device,
    })).asMap;
    if (!r.boolean('success')) {
      final e = r.obj('error').str('code');
      if (const {'400', '401', '402', '403', '404', '406', '407'}.contains(e)) {
        // A wrong code leaves DSM waiting for a right one.
        api.session['refused'] =
            '${e == '404' ? '403' : e}@${DateTime.now().toIso8601String()}';
      }
      throw _refusal(e);
    }
    final d = r.obj('data');
    api.session
      ..remove('refused')
      ..['sid'] = d.str('sid');
    // DSM remembers the device under this id, so the code is asked once.
    final id = d.strOrNull('device_id') ?? d.strOrNull('did');
    if (code != null && id != null && id.isNotEmpty) {
      await api.device?.write(id);
    }
  }

  ApiException _refusal(String code) => switch (code) {
    '403' when api.device == null => const ApiException(
      403,
      'This DSM account needs a one-time code, which a Labrador server can\'t give. Use an account without 2-step sign-in there.',
    ),
    '400' => const ApiException(
      401,
      'DSM rejected the user name or password. Edit this service to correct them.',
    ),
    '401' => const ApiException(401, 'This DSM account is disabled.'),
    '402' => const ApiException(401, 'This DSM account may not sign in.'),
    '403' => const SynologyCodeNeeded(),
    '404' => const SynologyCodeNeeded('That code was wrong. Try a new one.'),
    '406' => const ApiException(
      401,
      'DSM wants this account to set up 2-step sign-in first. Do that in DSM.',
    ),
    '407' => const ApiException(
      401,
      'DSM blocked this address after too many failed sign-ins. Remove it in Control Panel > Security > Protection.',
    ),
    _ => ApiException(200, 'DSM refused the sign-in (error $code)'),
  };

  Future<({List<SynologyVolume> volumes, List<SynologyDisk> disks})>
  storage() async {
    if (!api.session.containsKey('sid')) await login();
    var r = await _load();
    // 106, 107 and 119: the session ran out or was replaced.
    if (const {106, 107, 119}.contains(r.obj('error').integer('code'))) {
      await login();
      r = await _load();
    }
    if (r['success'] == false) {
      final code = r.obj('error').integer('code');
      throw ApiException(
        code == 105 ? 403 : 200,
        code == 105
            ? 'This DSM account may not see storage. Use one from the administrators group.'
            : 'DSM couldn\'t read the storage (error $code)',
      );
    }
    final d = r.obj('data');
    return (
      volumes: [
        for (final v in d.list('volumes').map((v) => v.asMap))
          SynologyVolume(
            name: v.str('id').replaceFirst('volume_', 'Volume '),
            status: v.str('status'),
            raid: v.str('device_type').replaceAll('_', ' ').toUpperCase(),
            used: v.obj('size').integer('used'),
            total: v.obj('size').integer('total'),
          ),
      ],
      disks: [
        for (final k in d.list('disks').map((k) => k.asMap))
          SynologyDisk(
            name: k.str('name'),
            status: k.str('status'),
            smart: k.str('smart_status'),
            model: '${k.str('vendor').trim()} ${k.str('model').trim()}'.trim(),
            size: k.integer('size_total'),
            // -1 or 0 when the disk doesn't say.
            temp: k.integer('temp') > 0 ? k.integer('temp') : null,
            badSectors: k.boolean('exceed_bad_sector_thr'),
            wornOut: k.boolean('below_remain_life_thr'),
          ),
      ],
    );
  }

  Future<Map<String, Object?>> _load() async => (await api.get(
    _entry,
    query: {
      'api': 'SYNO.Storage.CGI.Storage',
      'version': 1,
      'method': 'load_info',
      '_sid': api.session['sid'],
    },
  )).asMap;
}

/// Synology DSM: how full the volumes are, and every disk's health and
/// temperature. Reads only.
class SynologyIntegration extends Integration {
  SynologyIntegration();

  @override
  String get id => 'synology';

  late final storageData = serviceData(
    (api) => SynologyClient(api).storage(),
    poll: const Duration(minutes: 2),
  );

  @override
  Future<List<Metric>> dashboard(ServiceApi api) async {
    final s = await SynologyClient(api).storage();
    final temps = [for (final d in s.disks) ?d.temp];
    final bad = s.disks.where((d) => !d.ok).length;
    return [
      if (s.volumes.isNotEmpty)
        Metric(
          '${(s.volumes.map((v) => v.fraction).reduce((a, b) => a > b ? a : b) * 100).round()}%',
          s.volumes.length == 1 ? 'Full' : 'Fullest volume',
        ),
      Metric('${s.disks.length - bad}/${s.disks.length}', 'Disks healthy'),
      if (temps.isNotEmpty)
        Metric('${temps.reduce((a, b) => a > b ? a : b)}°', 'Hottest disk'),
    ];
  }

  /// `data_collecting` as "Data collecting".
  static String _words(String s) => s.isEmpty
      ? 'Unknown'
      : s[0].toUpperCase() + s.substring(1).replaceAll('_', ' ');

  @override
  List<Widget> sections(ServiceInstance s) => [
    _CodeCard(service: s, data: storageData),
    DataCard(
      title: 'Volumes',
      data: storageData,
      serviceId: s.id,
      builder: (context, ref, d) => ItemList(
        empty: 'No volumes yet.',
        rows: [
          for (final v in d.volumes)
            ItemRow(
              title: v.name,
              subtitle: [
                '${formatBytes(v.used)} of ${formatBytes(v.total)}',
                if (v.raid.isNotEmpty) v.raid,
              ].join(' · '),
              trailing: StatusPill(
                v.status == 'normal' ? Health.healthy : Health.degraded,
                label: _words(v.status),
              ),
              below: UsageBar('Used', v.fraction),
            ),
        ],
      ),
    ),
    DataCard(
      title: 'Disks',
      data: storageData,
      serviceId: s.id,
      builder: (context, ref, d) => ItemList(
        empty: 'No disks found.',
        rows: [
          for (final k in d.disks)
            ItemRow(
              title: k.name,
              subtitle: [
                [
                  if (k.model.isNotEmpty) k.model,
                  if (k.size > 0) formatBytes(k.size),
                  if (k.temp != null) '${k.temp}°',
                ].join(' · '),
                [
                  if (k.smart.isNotEmpty && k.smart != 'normal')
                    'S.M.A.R.T.: ${_words(k.smart)}',
                  if (k.badSectors) 'Too many bad sectors',
                  if (k.wornOut) 'Near the end of its life',
                ].join(' · '),
              ].where((l) => l.isNotEmpty).join('\n'),
              trailing: StatusPill(
                k.ok ? Health.healthy : Health.degraded,
                label: _words(k.status),
              ),
            ),
        ],
      ),
    ),
  ];
}

/// Asks for the one-time code when the account needs one, and is not there
/// otherwise.
class _CodeCard<T> extends ConsumerStatefulWidget {
  const _CodeCard({required this.service, required this.data});
  final ServiceInstance service;
  final FutureProviderFamily<T, String> data;

  @override
  ConsumerState<_CodeCard<T>> createState() => _CodeCardState<T>();
}

class _CodeCardState<T> extends ConsumerState<_CodeCard<T>> {
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final code = _code.text.trim();
    if (code.isEmpty || _busy) return;
    setState(() => _busy = true);
    await runAction(
      context,
      ref,
      widget.service.id,
      (api) => SynologyClient(api).login(code: code),
      done: 'Signed in',
    );
    if (mounted) {
      _code.clear();
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(widget.data(widget.service.id)).error
        is! SynologyCodeNeeded) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: LabSpace.s4),
      child: LabCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('2-step sign-in', style: context.labText.heading),
            const SizedBox(height: LabSpace.s2),
            Text(
              'Enter the code from your authenticator app. Labrador asks once and then stays signed in on this device.',
              style: context.labText.body,
            ),
            const SizedBox(height: LabSpace.s3),
            TextField(
              key: const ValueKey('synologyCode'),
              controller: _code,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(labelText: 'Code'),
            ),
            const SizedBox(height: LabSpace.s3),
            FilledButton(
              key: const ValueKey('synologySignIn'),
              onPressed: _busy ? null : _send,
              child: const Text('Sign in'),
            ),
          ],
        ),
      ),
    );
  }
}
