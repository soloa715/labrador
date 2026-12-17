import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../integrations/catalog.dart';
import '../model/gate.dart';
import '../model/service.dart';
import '../state/providers.dart';
import '../net/http.dart';
import '../server/lab_server.dart' show labTokenHeader;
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
  final m = manifestFor(s.integrationId);
  try {
    final String url;
    Map<String, String> headers = const {};
    if (s.shared) {
      // Through the Labrador server: the forwarder's root is the server's
      // relay for this service and it adds the device token, which the
      // web view can't send on its own. Without it the relay answers
      // "This device isn't signed in".
      final link = ref.read(configProvider).server;
      final token = await ref
          .read(secretsProvider)
          .read(LabServerLink.tokenKey);
      if (link == null || token == null) {
        throw StateError('this device is no longer on the Labrador server');
      }
      final at = health?.address?.url;
      final relay = at != null && at.contains('/proxy/')
          ? at
          : link.proxyUrl(s.id);
      final fwd = ref
          .read(backendProvider)
          .forward(relay, headers: {labTokenHeader: token});
      url = Uri.parse(fwd.url)
          .replace(path: joinUrl('http://x', m.webPath).path)
          .toString();
    } else {
      final address =
          health?.address ?? (s.addresses.isEmpty ? null : s.addresses.first);
      if (address == null) return;
      final fwd = ref.read(backendProvider).forward(address.url);
      url = webTabUrl(fwd.url, address.url, m.webPath);
      final gate = AccessGate.appliesTo(address.url)
          ? await AccessGate.read(ref.read(secretsProvider), s.id)
          : null;
      headers = gate?.headers ?? const {};
    }
    if (!context.mounted) return;
    await openWebTab(context, title: s.name, url: url, headers: headers);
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
