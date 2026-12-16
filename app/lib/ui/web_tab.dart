import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Opens a lab web UI. The core serves the service on a loopback port (a
/// forwarder), so any web view can show it without proxy settings. Windows
/// and Linux have no webview_flutter backend yet, so the spike hands the
/// loopback URL to the system browser there.
Future<void> openWebTab(
  BuildContext context, {
  required String title,
  required String url,
  Map<String, String> headers = const {},
}) async {
  if (Platform.isWindows || Platform.isLinux) {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _WebTab(title: title, url: url, headers: headers),
    ),
  );
}

class _WebTab extends StatefulWidget {
  const _WebTab({
    required this.title,
    required this.url,
    this.headers = const {},
  });
  final String title;
  final String url;

  /// Sent with the first page only (a Cloudflare Access token, which
  /// answers with a cookie the rest of the page then uses).
  final Map<String, String> headers;

  @override
  State<_WebTab> createState() => _WebTabState();
}

class _WebTabState extends State<_WebTab> {
  late final WebViewController _c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
        onProgress: (p) => setState(() => _progress = p),
        onWebResourceError: (e) => setState(() => _error = e.description),
      ),
    )
    ..loadRequest(Uri.parse(widget.url), headers: widget.headers);
  int _progress = 0;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(onPressed: _c.reload, icon: const Icon(Icons.refresh)),
        ],
        bottom: _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(value: _progress / 100),
              )
            : null,
      ),
      body: Column(
        children: [
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _error = null),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          Expanded(child: WebViewWidget(controller: _c)),
        ],
      ),
    );
  }
}
