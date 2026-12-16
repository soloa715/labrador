import 'manifest.dart';

export 'manifest.dart';

/// The integration catalogue, in the order of docs/PLAN.md section 4
/// (Wave 1, ranked by how many self-hosters run each app), then the
/// generic entries. Fingerprints use requests that need no credentials.
const builtInCatalog = <IntegrationManifest>[
  IntegrationManifest(
    id: 'home-assistant',
    name: 'Home Assistant',
    category: Category.smartHome,
    ports: [8123],
    fingerprints: [
      Fingerprint(path: '/manifest.json', contains: 'Home Assistant'),
    ],
    healthPath: '/manifest.json',
    auth: AuthKind.bearer,
    authHint: 'Profile > Security > Long-lived access tokens',
    level: 4,
  ),
  IntegrationManifest(
    id: 'jellyfin',
    name: 'Jellyfin',
    category: Category.media,
    ports: [8096, 8920],
    fingerprints: [
      Fingerprint(path: '/System/Info/Public', contains: 'Jellyfin'),
    ],
    healthPath: '/System/Info/Public',
    version: VersionProbe('/System/Info/Public', 'Version'),
    auth: AuthKind.mediaBrowser,
    authHint: 'Dashboard > API Keys',
    level: 4,
  ),
  IntegrationManifest(
    id: 'emby',
    name: 'Emby',
    category: Category.media,
    ports: [8096, 8920],
    fingerprints: [Fingerprint.title('Emby', path: '/web/index.html')],
    healthPath: '/System/Info/Public',
    version: VersionProbe('/System/Info/Public', 'Version'),
    auth: AuthKind.header,
    authHeader: 'X-Emby-Token',
    authHint: 'Settings > Advanced > API Keys > New API Key',
    level: 4,
  ),
  IntegrationManifest(
    id: 'proxmox',
    name: 'Proxmox VE',
    category: Category.hypervisor,
    ports: [8006],
    https: true,
    fingerprints: [Fingerprint.title('Proxmox Virtual Environment')],
    auth: AuthKind.proxmoxToken,
    usernameLabel: 'Token ID (user@realm!name)',
    secretLabel: 'Token secret',
    authHint: 'Datacenter > Permissions > API Tokens. Give the token PVEVMAdmin to control guests, PVEAuditor to only look.',
    level: 4,
  ),
  IntegrationManifest(
    id: 'portainer',
    name: 'Portainer',
    category: Category.containers,
    ports: [9443, 9000],
    https: true,
    fingerprints: [
      Fingerprint(path: '/api/system/status', contains: 'InstanceID'),
      Fingerprint.title('Portainer'),
    ],
    healthPath: '/api/system/status',
    version: VersionProbe('/api/system/status', 'Version'),
    auth: AuthKind.apiKeyHeader,
    authHint: 'My account > Access tokens > Add access token',
    level: 4,
  ),
  IntegrationManifest(
    id: 'plex',
    name: 'Plex',
    category: Category.media,
    ports: [32400],
    fingerprints: [
      Fingerprint(path: '/identity', contains: 'machineIdentifier'),
      Fingerprint(
        path: '/identity',
        contains: 'x-plex-protocol',
        field: FpField.headers,
      ),
    ],
    healthPath: '/identity',
    version: VersionProbe('/identity', 'MediaContainer.version'),
    webPath: '/web',
    auth: AuthKind.plexToken,
    secretLabel: 'Plex token',
    authHint: 'In Plex Web, open any item, ⋯ > Get Info > View XML: the X-Plex-Token at the end of the address.',
    level: 4,
  ),
  IntegrationManifest(
    id: 'nextcloud',
    name: 'Nextcloud',
    category: Category.files,
    ports: [443, 80, 8080, 11000],
    fingerprints: [
      Fingerprint(path: '/status.php', contains: '"productname":"Nextcloud'),
    ],
    healthPath: '/status.php',
    version: VersionProbe('/status.php', 'versionstring'),
    auth: AuthKind.basic,
    usernameLabel: 'User name',
    secretLabel: 'App password',
    authHint: 'Personal settings > Security > Devices & sessions > Create new app password. An admin’s shows server-wide numbers.',
    level: 4,
  ),
  IntegrationManifest(
    id: 'immich',
    name: 'Immich',
    category: Category.photos,
    ports: [2283],
    fingerprints: [
      Fingerprint(path: '/api/server/ping', contains: '"res":"pong"'),
    ],
    healthPath: '/api/server/ping',
    version: VersionProbe('/api/server/about', 'version', needsAuth: true),
    auth: AuthKind.apiKeyHeader,
    authHint: 'Account settings > API keys. Use an admin’s key for photo counts and jobs.',
    level: 4,
  ),
  IntegrationManifest(
    id: 'pihole',
    name: 'Pi-hole',
    category: Category.network,
    ports: [80, 8080, 443],
    fingerprints: [Fingerprint.title('Pi-hole', path: '/admin/')],
    healthPath: '/admin/',
    webPath: '/admin/',
    auth: AuthKind.jsonLogin,
    loginPath: '/api/auth',
    secretLabel: 'Password',
    authHint: 'The web interface password, or an app password from Settings > Web interface / API. Pi-hole 6 or later.',
    level: 4,
  ),
  IntegrationManifest(
    id: 'adguard-home',
    name: 'AdGuard Home',
    category: Category.network,
    ports: [3000, 80, 443],
    fingerprints: [
      Fingerprint(path: '/login.html', contains: 'AdGuard Home'),
      Fingerprint.title('AdGuard Home'),
    ],
    healthPath: '/control/status',
    version: VersionProbe('/control/status', 'version', needsAuth: true),
    auth: AuthKind.basic,
    usernameLabel: 'User name',
    secretLabel: 'Password',
    authHint: 'The user name and password you sign in to AdGuard Home with.',
    level: 4,
  ),
  IntegrationManifest(
    id: 'uptime-kuma',
    name: 'Uptime Kuma',
    category: Category.monitoring,
    ports: [3001],
    fingerprints: [Fingerprint.title('Uptime Kuma')],
    healthPath: '/api/entry-page',
    auth: AuthKind.basic,
    authHint: 'Settings > API Keys > Add API Key (Uptime Kuma 1.21 or later).',
    level: 4,
  ),
  IntegrationManifest(
    id: 'sonarr',
    name: 'Sonarr',
    category: Category.mediaAutomation,
    ports: [8989],
    fingerprints: [Fingerprint.title('Sonarr')],
    healthPath: '/ping',
    version: VersionProbe('/api/v3/system/status', 'version', needsAuth: true),
    auth: AuthKind.apiKeyHeader,
    authHint: 'Settings > General > Security > API Key',
    level: 4,
  ),
  IntegrationManifest(
    id: 'radarr',
    name: 'Radarr',
    category: Category.mediaAutomation,
    ports: [7878],
    fingerprints: [Fingerprint.title('Radarr')],
    healthPath: '/ping',
    version: VersionProbe('/api/v3/system/status', 'version', needsAuth: true),
    auth: AuthKind.apiKeyHeader,
    authHint: 'Settings > General > Security > API Key',
    level: 4,
  ),
  IntegrationManifest(
    id: 'lidarr',
    name: 'Lidarr',
    category: Category.mediaAutomation,
    ports: [8686],
    fingerprints: [Fingerprint.title('Lidarr')],
    healthPath: '/ping',
    version: VersionProbe('/api/v1/system/status', 'version', needsAuth: true),
    auth: AuthKind.apiKeyHeader,
    authHint: 'Settings > General > Security > API Key',
    level: 4,
  ),
  IntegrationManifest(
    id: 'prowlarr',
    name: 'Prowlarr',
    category: Category.mediaAutomation,
    ports: [9696],
    fingerprints: [Fingerprint.title('Prowlarr')],
    healthPath: '/ping',
    version: VersionProbe('/api/v1/system/status', 'version', needsAuth: true),
    auth: AuthKind.apiKeyHeader,
    authHint: 'Settings > General > Security > API Key',
    level: 4,
  ),
  IntegrationManifest(
    id: 'qbittorrent',
    name: 'qBittorrent',
    category: Category.downloads,
    ports: [8080, 8090],
    fingerprints: [Fingerprint.title('qBittorrent')],
    auth: AuthKind.login,
    usernameLabel: 'Web UI user name',
    secretLabel: 'Web UI password',
    loginPath: '/api/v2/auth/login',
    authHint: 'The user name and password you sign in to the web UI with',
    level: 4,
  ),
  IntegrationManifest(
    id: 'sabnzbd',
    name: 'SABnzbd',
    category: Category.downloads,
    ports: [8080, 8085],
    fingerprints: [Fingerprint.title('SABnzbd')],
    version: VersionProbe('/api?mode=version&output=json', 'version'),
    auth: AuthKind.apiKeyQuery,
    authHint: 'Config > General > Security > API Key',
    level: 4,
  ),
  IntegrationManifest(
    id: 'seerr',
    name: 'Seerr',
    category: Category.mediaAutomation,
    ports: [5055],
    fingerprints: [Fingerprint(path: '/api/v1/status', contains: 'commitTag')],
    healthPath: '/api/v1/status',
    version: VersionProbe('/api/v1/status', 'version'),
    auth: AuthKind.apiKeyHeader,
    authHint: 'Settings > General > API Key',
    level: 4,
  ),
  IntegrationManifest(
    id: 'docker',
    name: 'Docker Engine',
    category: Category.containers,
    ports: [2375],
    fingerprints: [Fingerprint(path: '/version', contains: 'ApiVersion')],
    healthPath: '/_ping',
    version: VersionProbe('/version', 'Version'),
    hasWebUi: false,
    authHint: 'Expose it through a socket proxy (tecnativa/docker-socket-proxy with CONTAINERS=1 and POST=1), never the raw socket',
    level: 4,
  ),
  IntegrationManifest(
    id: 'web',
    name: 'Web app',
    category: Category.other,
    level: 1,
  ),
];

/// The generic entry for any web service without its own integration.
final IntegrationManifest webApp = builtInCatalog.firstWhere(
  (m) => m.id == 'web',
);

/// Every known app: the built-in ones, then declared ones (community
/// files in assets/integrations and the user's own), then "Web app".
final List<IntegrationManifest> catalog = [...builtInCatalog];

/// Adds declared integrations' manifests before the generic entry.
/// Ids already known are skipped (built-ins win).
void addToCatalog(Iterable<IntegrationManifest> more) {
  for (final m in more) {
    if (catalog.any((c) => c.id == m.id)) continue;
    catalog.insert(catalog.length - 1, m);
  }
}

IntegrationManifest manifestFor(String id) =>
    catalog.firstWhere((m) => m.id == id, orElse: () => webApp);

/// Every port discovery knocks on.
final Set<int> discoveryPorts = {
  for (final m in catalog) ...m.ports,
  // Common ports of web apps outside the catalogue, found as "Web app".
  80, 443, 3000, 5000, 8000, 8080, 8081, 8443, 9000,
};
