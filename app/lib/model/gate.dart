import 'dart:convert';
import 'dart:io';

import '../data/secrets.dart';

/// What a public URL's front door asks for before the app behind it sees
/// a request: a Cloudflare Access service token, a client certificate
/// (mutual TLS, as Caddy, Traefik, nginx or Cloudflare can require), or
/// both. Kept in the keychain, and only used for https addresses.
class AccessGate {
  const AccessGate({
    this.cfClientId,
    this.cfClientSecret,
    this.cert,
    this.certPassword,
    this.certName,
  });

  factory AccessGate.fromJson(Map<String, Object?> j) {
    String? s(String k) =>
        (j[k] as String?)?.isEmpty ?? true ? null : j[k] as String?;
    final cert = s('cert');
    return AccessGate(
      cfClientId: s('cfClientId'),
      cfClientSecret: s('cfClientSecret'),
      cert: cert == null ? null : base64Decode(cert),
      certPassword: s('certPassword'),
      certName: s('certName'),
    );
  }

  /// Cloudflare Access service token (Zero Trust, Access, Service Auth).
  final String? cfClientId, cfClientSecret;

  /// The certificate with its private key: a PKCS#12 file (.p12, .pfx),
  /// or PEM text with the certificate and the key.
  final List<int>? cert;
  final String? certPassword;

  /// The file it came from, to show in the editor.
  final String? certName;

  static String keyFor(String serviceId) => 'service/$serviceId/gate';

  static Future<AccessGate?> read(SecretStore secrets, String serviceId) async {
    final raw = await secrets.read(keyFor(serviceId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final g = AccessGate.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
      return g.isEmpty ? null : g;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(
    SecretStore secrets,
    String serviceId,
    AccessGate? gate,
  ) => secrets.write(
    keyFor(serviceId),
    gate == null || gate.isEmpty ? null : jsonEncode(gate.toJson()),
  );

  bool get hasCloudflare =>
      (cfClientId ?? '').isNotEmpty && (cfClientSecret ?? '').isNotEmpty;
  bool get hasCert => cert != null && cert!.isNotEmpty;
  bool get isEmpty => !hasCloudflare && !hasCert;

  /// Whether the cert is PEM text rather than a PKCS#12 file.
  bool get certIsPem =>
      hasCert &&
      utf8.decode(cert!, allowMalformed: true).contains('-----BEGIN');

  Map<String, String> get headers => hasCloudflare
      ? {
          'CF-Access-Client-Id': cfClientId!,
          'CF-Access-Client-Secret': cfClientSecret!,
        }
      : const {};

  /// A TLS context that presents the client certificate, or null.
  /// Throws a [TlsException] when the file or its password is wrong.
  SecurityContext? context() {
    if (!hasCert) return null;
    final ctx = SecurityContext(withTrustedRoots: true);
    final pw = certIsPem ? null : (certPassword ?? '');
    ctx.useCertificateChainBytes(cert!, password: pw);
    ctx.usePrivateKeyBytes(cert!, password: pw ?? certPassword);
    return ctx;
  }

  /// For an address: the gate applies only over https.
  static bool appliesTo(String url) => url.toLowerCase().startsWith('https://');

  AccessGate copyWith({
    String? Function()? cfClientId,
    String? Function()? cfClientSecret,
    List<int>? Function()? cert,
    String? Function()? certPassword,
    String? Function()? certName,
  }) => AccessGate(
    cfClientId: cfClientId != null ? cfClientId() : this.cfClientId,
    cfClientSecret: cfClientSecret != null
        ? cfClientSecret()
        : this.cfClientSecret,
    cert: cert != null ? cert() : this.cert,
    certPassword: certPassword != null ? certPassword() : this.certPassword,
    certName: certName != null ? certName() : this.certName,
  );

  Map<String, Object?> toJson() => {
    'cfClientId': ?cfClientId,
    'cfClientSecret': ?cfClientSecret,
    if (hasCert) 'cert': base64Encode(cert!),
    'certPassword': ?certPassword,
    'certName': ?certName,
  };

  /// What the Labrador server needs to pass the same gate.
  Map<String, Object?> toServer() => {
    if (hasCloudflare) 'headers': headers,
    if (hasCert) 'cert': base64Encode(cert!),
    if (hasCert && (certPassword ?? '').isNotEmpty) 'password': certPassword,
  };
}
