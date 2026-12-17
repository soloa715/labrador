import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../integrations/catalog.dart';
import '../model/gate.dart';
import '../model/service.dart';
import '../state/providers.dart';
import '../net/http.dart';
import 'web_tab.dart';

/// L0 for every service: opens its web UI over the lab connection. The core
/// serves the address that last answered on a loopback port, so any web
/// view (or the desktop browser) can show it with no proxy settings.
Future<void> openWebUi(
  BuildContext context,
  WidgetRef ref,
  ServiceInstance s,
) async {
  final health = ref.read(healthProvider)[s.id];
  final address =
      health?.address ?? (s.addresses.isEmpty ? null : s.addresses.first);
  if (address == null) return;
  final m = manifestFor(s.integrationId);
  try {
    final fwd = ref.read(backendProvider).forward(address.url);
    final url = webTabUrl(fwd.url, address.url, m.webPath);
    final gate = AccessGate.appliesTo(address.url)
        ? await AccessGate.read(ref.read(secretsProvider), s.id)
        : null;
    if (!context.mounted) return;
    await openWebTab(
      context,
      title: s.name,
      url: url,
      headers: gate?.headers ?? const {},
    );
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Could not open ${s.name}: $e')));
  }
}

/// The loopback URL to open for a service at [address]. The forwarder only
/// knows scheme://host:port, so a path in the address (a reverse proxy
/// subpath such as `https://lab.example.com/sonarr`) has to be kept here,
/// or the web tab shows whatever lives at the root of that host instead.
String webTabUrl(String forwardUrl, String address, String webPath) {
  final path = joinUrl(address, webPath).path;
  return Uri.parse(forwardUrl).replace(path: path).toString();
}
