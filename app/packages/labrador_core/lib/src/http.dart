import 'dart:io';

import 'models.dart';

/// Points a dart:io HttpClient at the core's loopback proxy, so tailnet IPs,
/// MagicDNS names and WireGuard addresses all resolve and connect.
HttpClient proxiedHttpClient(ProxyInfo p, {HttpClient? client}) {
  final c = client ?? HttpClient();
  c.findProxy = (_) => p.findProxy;
  c.addProxyCredentials(
    p.host,
    p.port,
    'labrador',
    HttpClientBasicCredentials(p.user, p.token),
  );
  // dart:io only sends proxy credentials after a 407 challenge. The core
  // answers 407 with a Basic challenge, so the retry carries the token.
  return c;
}
