import 'adguard/adguard.dart';
import 'arr/lidarr.dart';
import 'arr/radarr.dart';
import 'arr/sonarr.dart';
import 'audiobookshelf/audiobookshelf.dart';
import 'bazarr/bazarr.dart';
import 'docker/docker.dart';
import 'home_assistant/home_assistant.dart';
import 'integration.dart';
import 'immich/immich.dart';
import 'jellyfin/jellyfin.dart';
import 'navidrome/navidrome.dart';
import 'nextcloud/nextcloud.dart';
import 'pihole/pihole.dart';
import 'plex/plex.dart';
import 'portainer/portainer.dart';
import 'prowlarr/prowlarr.dart';
import 'proxmox/proxmox.dart';
import 'nzbget/nzbget.dart';
import 'qbittorrent/qbittorrent.dart';
import 'transmission/transmission.dart';
import 'sabnzbd/sabnzbd.dart';
import 'scryer/scryer.dart';
import 'beszel/beszel.dart';
import 'komodo/komodo.dart';
import 'opnsense/opnsense.dart';
import 'proxmox_backup/proxmox_backup.dart';
import 'pterodactyl/pterodactyl.dart';
import 'synology/synology.dart';
import 'tailscale/tailscale.dart';
import 'unifi/unifi.dart';
import 'unraid/unraid.dart';
import 'seerr/seerr.dart';
import 'uptime_kuma/uptime_kuma.dart';

/// Every integration with code above L1. One instance each, for the
/// lifetime of the app (their data providers hang off these instances).
final List<Integration> integrations = [
  HomeAssistantIntegration(),
  JellyfinIntegration(),
  EmbyIntegration(),
  NavidromeIntegration(),
  AudiobookshelfIntegration(),
  SonarrIntegration(),
  RadarrIntegration(),
  LidarrIntegration(),
  BazarrIntegration(),
  ProwlarrIntegration(),
  QbittorrentIntegration(),
  SabnzbdIntegration(),
  TransmissionIntegration(),
  NzbgetIntegration(),
  DockerIntegration(),
  PortainerIntegration(),
  ProxmoxIntegration(),
  PiholeIntegration(),
  AdGuardIntegration(),
  PlexIntegration(),
  ImmichIntegration(),
  NextcloudIntegration(),
  UptimeKumaIntegration(),
  SeerrIntegration(),
  ScryerIntegration(),
  BeszelIntegration(),
  KomodoIntegration(),
  OpnsenseIntegration(),
  ProxmoxBackupIntegration(),
  PterodactylIntegration(),
  SynologyIntegration(),
  TailscaleIntegration(),
  UnifiIntegration(),
  UnraidIntegration(),
];

final Map<String, Integration> _byId = {for (final i in integrations) i.id: i};

/// Adds an integration loaded at start-up (a declared one).
void register(Integration i) {
  if (_byId.containsKey(i.id)) return;
  integrations.add(i);
  _byId[i.id] = i;
}

Integration? integrationFor(String id) => _byId[id];
