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

## Third slice: requests, more apps and a file format

- **Pi-hole and AdGuard Home**: queries, blocked share, top blocked domains, and pause blocking for 5 minutes or an hour, or turn it off and on. Home shows queries and the blocked share.
- **Plex**: libraries with item counts, who is watching, recently added, search, and scan one library or all. Plex counts in the Media tab alongside Jellyfin.
- **Immich**: photos, videos and storage used, and its background jobs with pause and resume.
- **Nextcloud**: your quota, and for admins the server's users, files and storage.
- **Uptime Kuma**: every monitor with its status and response time, down ones first, read from its `/metrics` endpoint.
- **Seerr** (and Jellyseerr/Overseerr): pending requests with approve and decline, and a search screen to request a film or a whole series.
- **Any other app** can be added with one JSON file describing its numbers and buttons ([integrations.md](integrations.md)). Glances, Paperless-ngx and Tautulli ship as the first three.

How each new app signs in:

| App | Sign-in | Notes |
| --- | --- | --- |
| Pi-hole 6 | Web password. Labrador signs in for a session (`X-FTL-SID`) and signs in again when it expires. | Pi-hole 5's old API isn't supported. |
| AdGuard Home | Admin user name and password (basic auth). | |
| Plex | `X-Plex-Token`. | Found by opening any item's XML in Plex Web. |
| Immich | API key (`x-api-key`). | Totals across users need an admin's key; others see storage and jobs only. |
| Nextcloud | User name and an app password (Personal settings, Security). | Server numbers need an admin and the bundled Server info app. |
| Uptime Kuma | API key, as basic auth with no user name, which is what `/metrics` expects. | Made under Settings, API Keys. |
| Seerr | API key (`X-Api-Key`). | |

The Labrador server handles every new sign-in too: Pi-hole's session login runs on the server, and the keys still never leave it. A viewer can see Pi-hole's numbers but can't pause blocking.

Tests added: 7 screen tests with recorded responses for the seven apps, 7 tests for the file format (including recorded answers from real Glances 4.5), a server test for the new sign-ins, and contract tests against real Pi-hole, AdGuard Home, Nextcloud and Seerr in the lab, both directly and through the Labrador server. Plex, Immich and Uptime Kuma need accounts or setup the lab can't script, so they're tested against recorded responses only.

Running against the real apps caught: Seerr rejecting searches encoded with `+` instead of `%20` (fixed in the app and the server's relay), and the server needing to send Pi-hole's login as JSON rather than a form.

## Fourth slice: music, books, subtitles and twelve more apps

Picked from the most popular apps on self-hosters' lists that Labrador didn't cover yet.

- **Emby**: the Jellyfin screens (who's watching with pause, stop and messages, libraries, recently added, activity), signed in with an Emby API key.
- **Lidarr**: the Sonarr and Radarr screens for music: artists with tracks on disk, albums out this week, the download queue, add an artist, search and refresh.
- **Bazarr**: episodes and movies missing subtitles (and in which languages), provider trouble, and search for them now.
- **Navidrome**: songs in the library, who's listening, newest albums, scan the library. It signs in through the Subsonic API with your Navidrome user name and password.
- **Audiobookshelf**: books and podcasts per library with hours and size, who's listening (admin key), scan a library.
- **The Media tab** now gathers Plex, Emby and Lidarr too.
- **Eight more apps from a file**: Syncthing, Ollama, Netdata, Traefik, Prometheus, Grafana, linkding and changedetection.io ([integrations.md](integrations.md)). The file format can now count an object's keys and add up numbers.

| App | Sign-in |
| --- | --- |
| Emby | API key (`X-Emby-Token`), made under Settings, Advanced, API Keys. |
| Lidarr | API key, as for Sonarr. |
| Bazarr | API key (`X-API-KEY`), Settings, General. |
| Navidrome | User name and password, sent the Subsonic way (hex-encoded in the query). Scanning needs an admin. |
| Audiobookshelf | API key (Settings, API Keys). |

The Labrador server shares all of them, including Navidrome's query sign-in.

Tests added: 6 screen tests with recorded responses, file-format tests for the new counting, a server test for the Subsonic sign-in, and contract tests against real Lidarr, Bazarr, Navidrome and Audiobookshelf in the lab (directly, and Navidrome and Audiobookshelf through the server). Emby isn't in the lab (its setup wizard can't be scripted reliably), so it's tested against recorded responses; it uses the same calls as Jellyfin, which is. The file-based apps are checked against each app's source for the fields they read.

## Fifth slice: ad blocking and Wake-on-LAN on the Network tab

- **DNS ad blocking**: every Pi-hole and AdGuard Home in one card on the Network tab, each with an on/off switch and today's queries and blocked share. Turning one off asks for how long: 5 minutes, 1 hour, or until you turn it back on. The full numbers and most-blocked domains stay on each app's own screen.
- **Wake-on-LAN**: add a PC or server with its MAC address (any common spelling), and an optional broadcast address and port, then wake it with one button. On a device linked to a Labrador server the packet is sent by the server, which sits on the home network, so it works from anywhere; otherwise it's sent from the device itself, which works on the home network. Each device can be switched to send it locally instead.
- **Server**: new `POST /api/wake` (admins and members; view-only members can't). The server needs `--network host` for the packet to reach the LAN, which the setup prompt already uses.

Tests added: MAC parsing and the magic packet (app and server), a real UDP send on loopback (both), saving devices with the config, adding and waking a device from the Network tab locally and through the server, editing and removing it, and pausing Pi-hole for an hour from the Network tab.

## Sixth slice: public URLs behind Cloudflare Access or a client certificate

Many people put their apps on the internet behind a front door: Cloudflare Access (often with a Cloudflare Tunnel), or a reverse proxy that asks for a client certificate (mutual TLS in Caddy, Traefik, nginx or Cloudflare). Each service now has **Public URL protection** in its editor:

- **Cloudflare Access service token**: the client ID and secret from Zero Trust, Access, Service credentials. They're sent as `CF-Access-Client-Id` and `CF-Access-Client-Secret`. The app needs a Service Auth policy that allows the token.
- **Client certificate**: a `.p12` or `.pfx` file with its password (including OpenSSL 3's AES-encrypted ones), or a `.pem` file with the certificate and an unencrypted private key. A wrong password or a file without the key is caught when saving.

How it's used:

- Only for https addresses. Home and tailnet addresses never get the token or the certificate.
- App screens, health checks and the Labrador server's relay all use it. Sharing a service sends its protection to the server, which checks the certificate when it's shared and presents it to the app.
- Opening the web UI sends the Access token with the first page (Android and macOS), and Cloudflare answers with a sign-in cookie the page keeps using. Web pages can't present a client certificate yet, and on Windows and Linux the web UI opens in the system browser, which uses its own sign-in.
- When a health check lands on a Cloudflare Access sign-in page, the service shows "Cloudflare Access" instead of looking healthy. When an https address drops the connection without a certificate, the error suggests adding one.

Secrets stay in the keychain (`service/<id>/gate`) and are removed with the service.

Tests added: against a real TLS server that requires a client certificate, with throwaway certificates made by openssl on each run: PEM and password-protected `.p12`, the Access headers, a wrong password, a missing certificate, and health checks (app). The Labrador server relays to a server that requires and verifies a client certificate, with PEM and `.p12`, and never sends the token over http (server). The editor saves the token to the keychain, refuses a broken certificate file, and the token reaches the app's requests (screen test).

## Closed beta

[beta.md](beta.md) is the guide for testers: installing on each platform (including the unsigned-app warnings), connecting, what to try, updates, and reporting problems. Settings, Troubleshooting has **Report a problem or ask for an app**, which opens a GitHub issue form (`.github/ISSUE_TEMPLATE`) with the app version and platform filled in, and copied diagnostics now include the app version and OS. Google Play testing isn't set up: it needs a paid Play developer account.

That completes Phase 2.
