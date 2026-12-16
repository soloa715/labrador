/// What an integration is, as data. Every catalogue entry has capability
/// L0 (open the web UI over the lab connection) and L1 (health and
/// version). Entries with code in `lib/integrations/<id>/` go up to L4.
library;

import 'dart:convert';

enum Category {
  smartHome('Smart home'),
  media('Media'),
  mediaAutomation('Media automation'),
  downloads('Downloads'),
  photos('Photos'),
  files('Files'),
  containers('Containers'),
  hypervisor('Servers'),
  network('Network and DNS'),
  monitoring('Monitoring'),
  other('Other');

  const Category(this.label);
  final String label;
}

/// How a service takes its credential.
enum AuthKind {
  none,

  /// `X-Api-Key: <key>` (the arr stack, Seerr).
  apiKeyHeader,

  /// `Authorization: Bearer <token>` (Home Assistant long-lived tokens,
  /// Immich API keys use x-api-key but accept this too in newer versions).
  bearer,

  /// `Authorization: MediaBrowser Token="<key>"` (Jellyfin, Emby). Jellyfin
  /// 10.11 and later reject the older `X-Emby-Token` header by default.
  mediaBrowser,

  /// `?apikey=<key>` on every request (SABnzbd).
  apiKeyQuery,

  /// Username and password, exchanged for a session cookie (qBittorrent).
  login,

  /// `Authorization: PVEAPIToken=<user@realm!tokenid>=<secret>` (Proxmox VE).
  proxmoxToken,

  /// HTTP Basic: `Authorization: Basic <user:password>` (AdGuard Home,
  /// Nextcloud app passwords; Uptime Kuma's API key with no user name).
  basic,

  /// `X-Plex-Token: <token>` (Plex).
  plexToken,

  /// The key in a header a declared integration names, with an optional
  /// prefix (`Authorization: Token <key>`): [IntegrationManifest.authHeader].
  header,

  /// A password POSTed as JSON to [IntegrationManifest.loginPath] for a
  /// session id the client then sends (Pi-hole 6: `{"password": …}`).
  jsonLogin,

  /// The Subsonic API's user name and password in the query string, the
  /// password hex-encoded (Navidrome, and other Subsonic servers).
  subsonic,
}

/// The query a Subsonic server (Navidrome) signs in with. `enc:` hides the
/// password from casual reading only; use https away from home.
Map<String, String> subsonicQuery(String user, String password) => {
  'u': user,
  'p':
      'enc:${[for (final b in utf8.encode(password)) b.toRadixString(16).padLeft(2, '0')].join()}',
  'v': '1.16.1',
  'c': 'Labrador',
  'f': 'json',
};

/// Which part of a response a fingerprint looks at.
enum FpField { body, title, headers }

/// One request discovery makes to recognise a service. The service matches
/// when the response at [path] has a status in [statuses] (any, if empty)
/// and its [field] contains [contains] (case-insensitive). Page-title
/// matches are used for web UIs, so a dashboard that merely mentions
/// "Sonarr" isn't taken for Sonarr.
class Fingerprint {
  const Fingerprint({
    this.path = '/',
    required this.contains,
    this.field = FpField.body,
    this.statuses = const {},
  });
  const Fingerprint.title(this.contains, {this.path = '/'})
    : field = FpField.title,
      statuses = const {};
  final String path;
  final String contains;
  final FpField field;
  final Set<int> statuses;
}

/// Reads a version number from a JSON response, for L1 health.
class VersionProbe {
  const VersionProbe(this.path, this.field, {this.needsAuth = false});
  final String path;

  /// Dotted path into the JSON body, e.g. `version` or `Version`.
  final String field;
  final bool needsAuth;
}

class IntegrationManifest {
  const IntegrationManifest({
    required this.id,
    required this.name,
    required this.category,
    this.ports = const [],
    this.https = false,
    this.fingerprints = const [],
    this.healthPath = '/',
    this.version,
    this.auth = AuthKind.none,
    this.authHint,
    this.usernameLabel,
    this.secretLabel = 'API key',
    this.loginPath,
    this.authHeader,
    this.authPrefix = '',
    this.authQuery = 'apikey',
    this.hasWebUi = true,
    this.webPath = '/',
    this.level = 1,
  });

  final String id;
  final String name;
  final Category category;

  /// Ports the app usually listens on (first is the default).
  final List<int> ports;

  /// Serves HTTPS by default (Proxmox, Portainer 9443).
  final bool https;
  final List<Fingerprint> fingerprints;

  /// Path for the health check. Any answer below 500 means the service is
  /// up; 401/403 means up but the app has no (valid) key.
  final String healthPath;
  final VersionProbe? version;
  final AuthKind auth;

  /// Where to find the API key, shown under the field.
  final String? authHint;

  /// When set, the editor also asks for a user name (kept in the service's
  /// options as `username`, not in the keychain).
  final String? usernameLabel;

  /// What the secret is called in the editor: API key, password, token.
  final String secretLabel;

  /// [AuthKind.login]: the form a Labrador server fills in with the user
  /// name and password (fields `username` and `password`).
  /// [AuthKind.jsonLogin]: where the JSON `{"password": …}` goes.
  final String? loginPath;

  /// [AuthKind.header]: the header's name and what goes before the key.
  final String? authHeader;
  final String authPrefix;

  /// [AuthKind.apiKeyQuery]: the query parameter's name.
  final String authQuery;
  final bool hasWebUi;
  final String webPath;

  /// Highest capability level this build implements: 0 link, 1 health,
  /// 2 live numbers, 3 controls, 4 native screens.
  final int level;
}
