import 'dart:convert';
import 'dart:async';
import 'dart:io';

import '../design/widgets.dart' show Health;
import '../integrations/catalog.dart';
import '../model/gate.dart';
import '../model/service.dart';
import 'http.dart';

/// The outcome of checking one service.
class HealthResult {
  HealthResult({
    required this.health,
    this.label,
    this.address,
    this.latency,
    this.version,
    this.detail,
    DateTime? checkedAt,
  }) : checkedAt = checkedAt ?? DateTime.now();

  final Health health;

  /// Replaces the pill's word, e.g. "Key rejected".
  final String? label;

  /// The address that answered (the one web tabs and actions use).
  final ServiceAddress? address;
  final Duration? latency;
  final String? version;

  /// What went wrong, in words, for the detail screen.
  final String? detail;
  final DateTime checkedAt;

  bool get reachable => address != null;
}

typedef ClientFactory = HttpClient Function({SecurityContext? context});

/// Request headers carrying the service's credential, if it has one.
Map<String, String> authHeaders(
  IntegrationManifest m,
  String? credential, {
  String? username,
}) {
  if (credential == null || credential.isEmpty) return const {};
  return switch (m.auth) {
    AuthKind.apiKeyHeader => {'X-Api-Key': credential},
    AuthKind.bearer => {'Authorization': 'Bearer $credential'},
    AuthKind.mediaBrowser => {
      'Authorization':
          'MediaBrowser Client="Labrador", Device="Labrador", DeviceId="labrador", Version="0.2.0", Token="$credential"',
    },
    AuthKind.proxmoxToken => {
      'Authorization': 'PVEAPIToken=${username ?? ''}=$credential',
    },
    AuthKind.pbsToken => {
      'Authorization': 'PBSAPIToken=${username ?? ''}:$credential',
    },
    AuthKind.keyAndSecret => {
      'X-Api-Key': username ?? '',
      'X-Api-Secret': credential,
    },
    AuthKind.basic => {
      'Authorization':
          'Basic ${base64.encode(utf8.encode('${username ?? ''}:$credential'))}',
    },
    AuthKind.plexToken => {'X-Plex-Token': credential},
    AuthKind.header => {
      m.authHeader ?? 'X-Api-Key': '${m.authPrefix}$credential',
    },
    // Sent as a query parameter or exchanged for a session by the client.
    AuthKind.apiKeyQuery ||
    AuthKind.login ||
    AuthKind.jsonLogin ||
    AuthKind.subsonic ||
    AuthKind.none => const {},
  };
}

/// L1 health: tries the service's addresses in order and reports the first
/// that answers, with its latency and (where the API offers it) version.
///
/// A shared service is checked through the Labrador server, which adds
/// the key: pass the server's [via] address for it and the device token.
Future<HealthResult> checkHealth(
  ServiceInstance s, {
  required ClientFactory clients,
  String? credential,
  ({List<String> urls, String token})? via,
  AccessGate? gate,
}) async {
  final m = manifestFor(s.integrationId);
  if (via != null) {
    s = s.copyWith(
      addresses: [
        for (final u in via.urls) ServiceAddress(u, kind: AddressKind.public),
      ],
    );
  }
  Map<String, String> headers(String url) => via != null
      ? {'X-Labrador-Token': via.token}
      : {
          if (AccessGate.appliesTo(url)) ...?gate?.headers,
          ...authHeaders(
            m,
            credential,
            username: s.options['username'] as String?,
          ),
        };
  if (s.addresses.isEmpty) {
    return HealthResult(health: Health.unknown, detail: 'No address');
  }
  final failures = <String>[];
  for (final a in s.addresses) {
    final gated = via == null && gate != null && AccessGate.appliesTo(a.url);
    final HttpClient client;
    try {
      client = clients(context: gated ? gate.context() : null);
    } on TlsException {
      failures.add(
        '${a.url}: the client certificate can\'t be opened (wrong password, or no private key in the file).',
      );
      continue;
    }
    if (s.trustSelfSigned) client.badCertificateCallback = (_, _, _) => true;
    client.connectionTimeout = a.kind == AddressKind.lan
        ? const Duration(seconds: 2)
        : const Duration(seconds: 8);
    try {
      final r = await labGet(
        client,
        joinUrl(a.url, m.healthPath),
        headers: headers(a.url),
        timeout: a.kind == AddressKind.lan
            ? const Duration(seconds: 3)
            : const Duration(seconds: 10),
      );
      String? version;
      final v = m.version;
      if (v != null &&
          (!v.needsAuth || via != null || (credential ?? '').isNotEmpty)) {
        try {
          final vr = await labGet(
            client,
            joinUrl(a.url, v.path),
            headers: headers(a.url),
          );
          if (vr.status == 200) {
            final got = jsonPath(vr.json(), v.field);
            if (got != null) version = '$got';
          }
        } catch (_) {
          // The version is a nice-to-have.
        }
      }
      final keyed = (credential ?? '').isNotEmpty;
      final fromServer = via != null && r.headers['x-labrador-server'] != null;
      final behindAccess = r.body.contains('cloudflareaccess.com');
      final (health, label) = switch (r.status) {
        _ when behindAccess => (Health.degraded, 'Cloudflare Access'),
        401 when fromServer => (Health.degraded, 'Not on server'),
        502 when fromServer => (Health.down, 'Server can\'t reach it'),
        401 || 403 when keyed && m.auth != AuthKind.none => (
          Health.degraded,
          'Key rejected',
        ),
        >= 500 => (Health.degraded, 'Error ${r.status}'),
        _ => (Health.healthy, null),
      };
      return HealthResult(
        health: health,
        label: label,
        address: a,
        latency: r.elapsed,
        version: version,
        detail: behindAccess
            ? '${a.url} is behind Cloudflare Access. Add a service token under the service\'s Public URL protection.'
            : label == null
            ? null
            : 'HTTP ${r.status} from ${a.url}',
      );
    } on HandshakeException catch (e) {
      final m = '${e.osError?.message ?? ''} ${e.message}'.toUpperCase();
      failures.add(
        m.contains('CERTIFICATE_VERIFY_FAILED')
            ? '${a.url}: untrusted certificate (${e.message}). Turn on "Trust self-signed certificate" if you expect this.'
            : !gated
            ? '${a.url}: secure connection refused (${e.osError?.message ?? e.message}). If it asks for a client certificate, add one under the service\'s Public URL protection.'
            : '${a.url}: secure connection refused (${e.osError?.message ?? e.message}). Check the client certificate.',
      );
    } on TlsException catch (e) {
      failures.add('${a.url}: TLS error (${e.message})');
    } on TimeoutException {
      failures.add('${a.url}: timed out');
    } on SocketException catch (e) {
      failures.add('${a.url}: ${e.osError?.message ?? e.message}');
    } on HttpException catch (e) {
      failures.add(
        a.url.startsWith('https://') && !gated
            ? '${a.url}: ${e.message}. If it asks for a client certificate, add one under the service\'s Public URL protection.'
            : '${a.url}: ${e.message}',
      );
    } catch (e) {
      failures.add('${a.url}: $e');
    } finally {
      client.close(force: true);
    }
  }
  return HealthResult(health: Health.down, detail: failures.join('\n'));
}
