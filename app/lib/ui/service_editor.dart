import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../integrations/catalog.dart';
import '../model/service.dart';
import '../state/providers.dart';

Future<void> openServiceEditor(
  BuildContext context, {
  ServiceInstance? existing,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => ServiceEditor(existing: existing),
  ),
);

/// Add or edit a service by hand: which app it is, its addresses, and an
/// optional key that goes straight to the keychain.
class ServiceEditor extends ConsumerStatefulWidget {
  const ServiceEditor({super.key, this.existing});
  final ServiceInstance? existing;

  @override
  ConsumerState<ServiceEditor> createState() => _ServiceEditorState();
}

class _AddrRow {
  _AddrRow(String url, this.kind) : url = TextEditingController(text: url);
  final TextEditingController url;
  AddressKind kind;
}

class _ServiceEditorState extends ConsumerState<ServiceEditor> {
  late String _integration = widget.existing?.integrationId ?? webApp.id;
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final List<_AddrRow> _addrs = [
    for (final a in widget.existing?.addresses ?? const <ServiceAddress>[])
      _AddrRow(a.url, a.kind),
  ];
  late bool _trust = widget.existing?.trustSelfSigned ?? false;
  final _key = TextEditingController();
  late final _user = TextEditingController(
    text: widget.existing?.options['username'] as String? ?? '',
  );
  bool _hasKey = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_addrs.isEmpty) _addrs.add(_AddrRow('http://', AddressKind.tunnel));
    final e = widget.existing;
    if (e != null) {
      ref.read(secretsProvider).read(e.secretKey).then((v) {
        if (mounted) setState(() => _hasKey = (v ?? '').isNotEmpty);
      });
    }
  }

  IntegrationManifest get _m => manifestFor(_integration);

  Future<void> _save() async {
    final addrs = <ServiceAddress>[];
    for (final r in _addrs) {
      var u = r.url.text.trim();
      if (u.isEmpty || u == 'http://' || u == 'https://') continue;
      if (!u.contains('://')) u = 'http://$u';
      final p = Uri.tryParse(u);
      if (p == null ||
          p.host.isEmpty ||
          !(p.scheme == 'http' || p.scheme == 'https')) {
        setState(() => _error = '"${r.url.text}" is not an http(s) address');
        return;
      }
      addrs.add(
        ServiceAddress(
          u.endsWith('/') ? u.substring(0, u.length - 1) : u,
          kind: r.kind,
        ),
      );
    }
    if (addrs.isEmpty) {
      setState(() => _error = 'Add at least one address');
      return;
    }
    final name = _name.text.trim().isEmpty ? _m.name : _name.text.trim();
    final base =
        (widget.existing ??
                ServiceInstance.create(
                  integrationId: _integration,
                  name: name,
                  addresses: addrs,
                ))
            .copyWith(
              name: name,
              integrationId: _integration,
              addresses: addrs,
              trustSelfSigned: _trust,
            );
    final s = _m.usernameLabel == null
        ? base
        : base.copyWith(
            options: {...base.options, 'username': _user.text.trim()},
          );
    if (_key.text.isNotEmpty) {
      await ref.read(secretsProvider).write(s.secretKey, _key.text.trim());
    }
    await ref.read(configProvider.notifier).upsertService(s);
    ref.read(healthProvider.notifier).check(s);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.labText;
    final secretsPersistent = ref.watch(secretsProvider).persistent;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existing == null
              ? 'Add a service'
              : 'Edit ${widget.existing!.name}',
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              key: const ValueKey('saveService'),
              onPressed: _save,
              child: const Text('Save'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(LabSpace.s4),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _integration,
            decoration: const InputDecoration(labelText: 'App'),
            items: [
              for (final m in catalog)
                DropdownMenuItem(
                  value: m.id,
                  child: Text(m.id == webApp.id ? 'Other web app' : m.name),
                ),
            ],
            onChanged: (v) => setState(() {
              _integration = v ?? webApp.id;
              final m = _m;
              if (m.ports.isNotEmpty &&
                  _addrs.length == 1 &&
                  (_addrs.first.url.text == 'http://' ||
                      _addrs.first.url.text.isEmpty)) {
                _addrs.first.url.text = '${m.https ? 'https' : 'http'}://';
              }
            }),
          ),
          const SizedBox(height: LabSpace.s3),
          TextField(
            key: const ValueKey('serviceName'),
            controller: _name,
            decoration: InputDecoration(labelText: 'Name', hintText: _m.name),
          ),
          const SizedBox(height: LabSpace.s6),
          Text('Addresses', style: t.label),
          const SizedBox(height: LabSpace.s1),
          Text(
            'Labrador tries these in order. Put your home address first and a tailnet or public one after it, '
            'and the same service works at home and away.'
            '${_m.ports.isNotEmpty ? ' ${_m.name} usually listens on port ${_m.ports.first}.' : ''}',
            style: t.caption,
          ),
          const SizedBox(height: LabSpace.s3),
          for (final (i, r) in _addrs.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: LabSpace.s2),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: ValueKey('address-$i'),
                      controller: r.url,
                      decoration: const InputDecoration(
                        hintText: 'http://nas:8989',
                      ),
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      onChanged: (v) {
                        final k = ServiceAddress.guessKind(v);
                        if (k != r.kind) setState(() => r.kind = k);
                      },
                    ),
                  ),
                  const SizedBox(width: LabSpace.s2),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<AddressKind>(
                      initialValue: r.kind,
                      key: ValueKey('kind-$i-${r.kind.name}'),
                      isExpanded: true,
                      items: [
                        for (final k in AddressKind.values)
                          DropdownMenuItem(
                            value: k,
                            child: Text(
                              k.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (k) => setState(() => r.kind = k ?? r.kind),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove address',
                    onPressed: _addrs.length == 1
                        ? null
                        : () => setState(() => _addrs.removeAt(i)),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(
                () => _addrs.add(_AddrRow('https://', AddressKind.public)),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Another address'),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _trust,
            onChanged: (v) => setState(() => _trust = v),
            title: const Text('Trust self-signed certificate'),
            subtitle: const Text(
              'Only for this service. Use it for Proxmox and other apps with their own certificate.',
            ),
          ),
          if (_m.usernameLabel != null) ...[
            const SizedBox(height: LabSpace.s4),
            TextField(
              key: const ValueKey('serviceUser'),
              controller: _user,
              autocorrect: false,
              decoration: InputDecoration(labelText: _m.usernameLabel),
            ),
          ],
          if (_m.auth != AuthKind.none) ...[
            const SizedBox(height: LabSpace.s4),
            TextField(
              key: const ValueKey('serviceKey'),
              controller: _key,
              obscureText: true,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: _hasKey
                    ? '${_m.secretLabel} (saved; type to replace)'
                    : '${_m.secretLabel} (optional)',
                helperText: [
                  ?_m.authHint,
                  secretsPersistent
                      ? 'Kept in the system keychain.'
                      : 'No system keychain found: kept until Labrador quits.',
                ].join(' · '),
                helperMaxLines: 3,
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: LabSpace.s4),
            Text(_error!, style: t.body.copyWith(color: context.lab.down)),
          ],
        ],
      ),
    );
  }
}
