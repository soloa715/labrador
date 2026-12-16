import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../design/theme.dart';
import '../design/widgets.dart';
import '../security/backup.dart';
import '../security/lock.dart';
import '../state/providers.dart';
import '../sync/sync.dart' show SyncKey, WrongPassphrase, mergeSetup;

/// Saving and opening setup files. Tests override this.
abstract interface class SetupFiles {
  /// False if the person cancelled.
  Future<bool> save(String name, String text);

  /// Null if the person cancelled.
  Future<String?> pick();
}

class PickerSetupFiles implements SetupFiles {
  @override
  Future<bool> save(String name, String text) async =>
      await FilePicker.saveFile(
        fileName: name,
        bytes: Uint8List.fromList(utf8.encode(text)),
        mimeType: 'application/json',
      ) !=
      null;

  @override
  Future<String?> pick() async {
    final f = await FilePicker.pickFile();
    if (f == null) return null;
    return utf8.decode(await f.readAsBytes());
  }
}

final setupFilesProvider = Provider<SetupFiles>((_) => PickerSetupFiles());

/// Adds the services in an opened setup file, like sync does: ones this
/// device already has stay as they are. Returns how many were new.
Future<int> importSetup(WidgetRef ref, Map<String, Object?> setup) async {
  final merged = mergeSetup(ref.read(configProvider), setup);
  final secrets = ref.read(secretsProvider);
  for (final e in merged.secrets.entries) {
    if (merged.shouldWrite(e.key, await secrets.read(e.key))) {
      await secrets.write(e.key, e.value);
    }
  }
  await ref.read(configProvider.notifier).applySynced(merged.config);
  return merged.added;
}

/// Settings: app lock, and exporting or importing this setup.
class PrivacyCard extends ConsumerStatefulWidget {
  const PrivacyCard({super.key});

  @override
  ConsumerState<PrivacyCard> createState() => _PrivacyCardState();
}

class _PrivacyCardState extends ConsumerState<PrivacyCard> {
  bool _busy = false;

  void _say(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _export() async {
    final pass = await _askPassphrase(context, confirm: true);
    if (pass == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final text = await SetupFile.export(
        ref.read(configProvider),
        ref.read(secretsProvider),
        pass,
      );
      final day = DateTime.now().toIso8601String().substring(0, 10);
      if (await ref
          .read(setupFilesProvider)
          .save('labrador-setup-$day.${SetupFile.extension}', text)) {
        _say('Setup saved. Keep the passphrase somewhere safe.');
      }
    } catch (e) {
      _say('Couldn’t export: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final text = await ref.read(setupFilesProvider).pick();
    if (text == null || !mounted) return;
    final pass = await _askPassphrase(context, confirm: false);
    if (pass == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final added = await importSetup(ref, await SetupFile.open(text, pass));
      _say(
        added == 0
            ? 'Nothing new: this device already has those services.'
            : 'Added $added service${added == 1 ? '' : 's'}.',
      );
    } on WrongPassphrase {
      _say('That passphrase doesn’t open this file.');
    } on FormatException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = ref.watch(configProvider);
    final canLock = ref.watch(lockAvailableProvider).value ?? false;
    final t = context.labText;
    return LabCard(
      title: 'Privacy and backup',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canLock || cfg.appLock)
            SwitchListTile(
              key: const ValueKey('appLock'),
              contentPadding: EdgeInsets.zero,
              title: const Text('App lock'),
              subtitle: const Text(
                'Ask for your fingerprint, face or device PIN when Labrador opens and after a minute away.',
              ),
              value: cfg.appLock,
              onChanged: (on) async {
                final ok = await ref.read(lockProvider.notifier).setEnabled(on);
                if (!ok && mounted) _say('App lock stays off.');
              },
            )
          else
            Text(
              'App lock needs a fingerprint reader, face unlock, Windows Hello or a device PIN. This device has none Labrador can use.',
              style: t.caption,
            ),
          const SizedBox(height: LabSpace.s3),
          Text(
            'Export saves this device’s services, their keys and Wake-on-LAN devices to one file, encrypted with a passphrase you choose. Import adds them on another device.',
            style: t.caption,
          ),
          const SizedBox(height: LabSpace.s2),
          Wrap(
            spacing: LabSpace.s2,
            runSpacing: LabSpace.s2,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('exportSetup'),
                icon: const Icon(Icons.upload_file),
                label: const Text('Export setup'),
                onPressed: _busy ? null : _export,
              ),
              OutlinedButton.icon(
                key: const ValueKey('importSetup'),
                icon: const Icon(Icons.download_for_offline_outlined),
                label: const Text('Import setup'),
                onPressed: _busy ? null : _import,
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<String?> _askPassphrase(BuildContext context, {required bool confirm}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _FilePassphrase(confirm: confirm),
    );

class _FilePassphrase extends StatefulWidget {
  const _FilePassphrase({required this.confirm});
  final bool confirm;

  @override
  State<_FilePassphrase> createState() => _FilePassphraseState();
}

class _FilePassphraseState extends State<_FilePassphrase> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _done() {
    final p = _a.text.trim();
    if (widget.confirm && p.length < SyncKey.minLength) {
      setState(
        () => _error =
            'At least ${SyncKey.minLength} characters. A few words work well.',
      );
    } else if (widget.confirm && _b.text.trim() != p) {
      setState(() => _error = 'The two don’t match.');
    } else if (p.isEmpty) {
      setState(() => _error = 'Enter the passphrase.');
    } else {
      Navigator.pop(context, p);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.confirm ? 'Choose a passphrase for the file' : 'File passphrase',
    ),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.confirm)
            Text(
              'The file holds your keys. Nobody can open it without this passphrase, and nobody can recover it.',
              style: context.labText.caption,
            ),
          TextField(
            key: const ValueKey('filePassphrase'),
            controller: _a,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Passphrase',
              errorText: widget.confirm ? null : _error,
            ),
            onSubmitted: widget.confirm ? null : (_) => _done(),
          ),
          if (widget.confirm)
            TextField(
              key: const ValueKey('filePassphrase2'),
              controller: _b,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Again',
                errorText: _error,
              ),
              onSubmitted: (_) => _done(),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('filePassphraseOk'),
        onPressed: _done,
        child: Text(widget.confirm ? 'Export' : 'Open'),
      ),
    ],
  );
}
