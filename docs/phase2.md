# Phase 2: native integrations

Status: in progress. This slice brings Sonarr, Radarr, Prowlarr, Jellyfin and Home Assistant to L4 (native screens), adds live numbers to their Home tiles and a Media tab. Every screen was run against the real apps in Docker; see "Tests".

![Home on Linux against the real apps: pinned Home Assistant controls, live numbers on every tile](phase2/home-desktop.png)

## What a user can do now

| App | On Home (L2) | Native screens and controls (L3/L4) |
| --- | --- | --- |
| **Sonarr** | Downloading, missing, health issues | Queue with progress, time left and problems; remove (optionally blocklist). Next 7 days. Library with episode counts, filter, missing-only, search or refresh one show. Add a show (search, quality profile, root folder, monitor, search now). Search all missing, RSS sync. Health warnings. |
| **Radarr** | Downloading, missing, health issues | The same for movies, with cinema, digital and physical release dates. |
| **Prowlarr** | Indexers, failing, grabs | Indexers with status, back-off, queries, grabs and response time; turn one on or off; test all. Search every indexer and send a release to the download client. Synced apps. Health. |
| **Jellyfin** | Streams, movies, shows | Now playing: who, on which device, progress, direct play or transcoding and why; pause, resume, stop (asks first), send a message. Library counts, recently added, activity. Scan libraries, restart (asks first). Restart-needed and update notices. |
| **Home Assistant** | Lights on, unlocked locks, entities | All entities grouped by domain, filtered to controllable ones by default. Lights, switches, fans and other toggles; covers (open, stop, close); locks (unlock asks first); scenes, scripts, buttons; media play/pause; thermostat up and down. Pin any of them to Home. |

**Media tab** (new, between Home and Network): one search across every Sonarr, Radarr and Jellyfin (what's already on Jellyfin, and Add from the arrs), everything airing or releasing this week, and every arr's download queue in one list.

Every service screen also keeps the Phase 1 status, addresses and "Open web UI". Pull down or press Refresh to reload. Lists that change on their own (queues, streams, entity states) refresh every 5–10 seconds while visible. A missing or rejected key says where to find it in that app.

| | |
| --- | --- |
| ![Jellyfin](phase2/jellyfin.png) | ![Home Assistant](phase2/home-assistant.png) |
| ![Prowlarr](phase2/prowlarr.png) | ![Phone](phase2/home-phone.png) |

The Media screenshot shows the sandbox's limit, not the app's: the containers there have no internet, so Sonarr and Radarr can't reach their metadata servers, and Labrador shows their own error. CI has internet and runs the add-a-title tests for real.

![Media search](phase2/media-search.png)

## How it's built

| Piece | Notes |
| --- | --- |
| `Integration` (`lib/integrations/integration.dart`) | `dashboard()` for tile numbers, `sections()` for native screens, `homeCard()` for things pinned to Home. `MediaManager` (Sonarr, Radarr) and `MediaLibrary` (Jellyfin) feed the Media tab. Registered in `lib/integrations/registry.dart`. |
| `ServiceApi` (`lib/integrations/api.dart`) | JSON over the same lab connection as health checks (labrador-core's proxy), at the address that last answered, with the key from the keychain and the per-service self-signed setting. Errors carry the app's own message. A `Transport` interface lets tests swap the network out. |
| Data (`lib/state/services.dart`) | `serviceData()` declares a Riverpod provider per screen section: reloads on refresh, on a poll interval while shown, and when the address or key changes. Tile numbers reload with each health check (every 30 s). |
| Auth | Jellyfin now uses `Authorization: MediaBrowser Token="…"`. The real Jellyfin (12.4) rejects the `X-Api-Key` and `X-Emby-Token` headers Phase 1 assumed. |
| Settings | Services gained an `options` map in the config file (not secret), used for pinned Home Assistant entities. |

## Choices that differ from the plan

- **Handwritten API clients**, not generated from OpenAPI, and integrations live in `lib/integrations/<id>/` rather than separate packages. Contract tests against the real apps catch API drift instead. See the update in [ADR 0003](adr/0003-integration-plugin-model.md).
- **No posters through the lab yet.** Posters load from the public metadata CDNs the arrs link to; images served only by the user's server come later.
- **Still no drift (SQLite).** Nothing in this slice needs to be cached offline.

## Tests

| Suite | What it covers |
| --- | --- |
| `app/test/integrations` (16) | API client (URLs, headers, error messages, a real local HTTP server, refused connections); Home tiles with live numbers; Sonarr queue, health, upcoming, library and remove-with-blocklist; add a show (exact request body); Media tab search across Sonarr, Radarr and Jellyfin; missing key; Jellyfin stream and stop; Home Assistant pin, toggle from Home, unlock confirmation; Prowlarr disable an indexer. |
| `app/test/contract` (28) | The integration code against real Sonarr 4, Radarr 7, Prowlarr, Jellyfin 12 and Home Assistant 2026.12 in Docker (`tools/contract/up.sh`): every read, commands, queue and indexer changes, a real Jellyfin stream seen then stopped, Home Assistant lights, locks, covers, thermostat, scripts and scenes. Adding a show or movie needs the internet and runs in CI. Skipped when the lab isn't running. |
| `app/integration_test/screens_test.dart` | The real Linux app and core against the same lab; takes the screenshots above. |
| CI `contract` job | Starts the lab, runs both, uploads the screenshots. |

Running the real app found two bugs the fakes didn't: Media search failures went unreported for cards scrolled out of view, and parallel requests surfaced as "ParallelWaitError" instead of the app's message. Both fixed.

## Second slice: Downloads and Servers

Two new tabs, each gathering every service of its kind under the service's name.

- **Downloads** (qBittorrent, SABnzbd): live speeds (every 3 seconds), connection warnings such as "Firewalled", pause or resume one item or everything, a download speed limit, remove with or without the files, and SABnzbd's recent history with why a job failed.
- **Servers** (Docker, Portainer, Proxmox VE): containers grouped by compose project or Portainer environment, VMs and LXCs grouped by Proxmox node with CPU and memory, start, stop, restart, shut down and reboot (anything that interrupts asks first), and container logs. Home tiles show running and stopped counts, unhealthy containers, guests up and node CPU.
- **Phones** have room for five tabs, so Settings moved to a button on Home there. The desktop sidebar still lists it.

| Desktop | Phone |
| --- | --- |
| ![Downloads](phase2/downloads.png) | ![Downloads on a phone](phase2/downloads-phone.png) |
| ![Servers](phase2/servers.png) | ![Servers on a phone](phase2/servers-phone.png) |

![Container logs](phase2/container-logs.png)

How each app signs in, as checked against the real apps:

| App | Sign-in | Notes |
| --- | --- | --- |
| qBittorrent 4.1+ | Web UI user name and password; Labrador keeps the session cookie and signs in again when it expires. | 5.x renamed pause/resume to stop/start and the cookie to `QBT_SID_<port>`; both versions work. Too many wrong passwords get the address banned, and Labrador says so. |
| SABnzbd | API key, sent in the URL as SABnzbd requires. | Errors arrive as HTTP 200 with `status: false`; Labrador shows the message. A speed limit needs "Maximum line speed" set in SABnzbd, and Labrador says so instead of failing silently. |
| Docker | None; point Labrador at a socket proxy (for example `tecnativa/docker-socket-proxy` with `CONTAINERS=1`, `POST=1`), never the raw socket. | Logs are decoded from Docker's multiplexed stream. |
| Portainer | API key (`X-API-Key`), made under My account, Access tokens. | Containers on every Docker environment through Portainer's proxy; Kubernetes environments are skipped. |
| Proxmox VE | API token: `user@realm!name` plus the secret. | No real Proxmox runs in Docker, so it's tested against recorded responses only. Templates are hidden. |

Tests added: 8 screen tests with recorded responses (including Proxmox and qBittorrent's expired session), and 13 contract tests against real qBittorrent 5.3, SABnzbd 5.2, Docker and Portainer CE 2.45 in the lab, which now also queues a torrent and an NZB and runs a scratch container to restart and stop.

Running against the real apps caught: qBittorrent 5 answering a good sign-in with 204 and no body, SABnzbd silently ignoring a speed limit without a line speed, and SABnzbd 5 using plain UUIDs for job ids.

## Next in Phase 2

Seerr requests, Plex, Immich, Nextcloud, Pi-hole and AdGuard Home, Uptime Kuma; public-URL extras (basic auth, client certificates, Cloudflare Access); the declarative integration format; then the closed beta.
