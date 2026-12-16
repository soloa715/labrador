# Labrador: product and technical plan

Labrador is one app for Android, Windows, macOS and Linux (Debian and other distributions) that controls anyone's homelab, not one particular setup. It carries its own Tailscale and WireGuard clients inside the app, so a phone reaches the lab without installing anything else or turning on a system VPN, and it speaks the native APIs of the self-hosted services people actually run, chosen by how widely the self-hosting community uses them.

Status: Phase 0 (spikes) and Phase 1 (foundation) are built; Phase 2 is in progress: the arr stack, Jellyfin, Home Assistant, download clients, Docker, Portainer and Proxmox are done. See [`docs/spikes/phase0.md`](spikes/phase0.md), [`docs/phase1.md`](phase1.md) and [`docs/phase2.md`](phase2.md). This document is the source of truth for scope and architecture; decisions are recorded as ADRs in [`docs/adr`](adr/).

Design: see [`design/`](../design/) in this repo, the [Labrador design system](https://claude.ai/artifact/WRcooARi3F7uNrZEt5YXoe) and the [app screens canvas](https://claude.ai/artifact/HmfaWY6qKqdDYSqK2PVkCv).

---

## 1. Goals and non-goals

**Goals**

1. **Zero-setup remote access, whatever the lab uses.** Sign in to Tailscale or Headscale, import a WireGuard config, or give a public URL, and every service is reachable from inside the app. No separate VPN app, no system VPN profile.
2. **Built for everyone's homelab.** Integrations are prioritised by how many self-hosters run each app (section 5), not by any one person's stack, and anyone can add a missing app without writing code (section 3.3).
3. **Native control, not bookmarks.** Each supported service gets real screens and actions (search and grab in Sonarr, approve a Seerr request, restart a container, reboot a VM), not just an embedded web page.
4. **Everything else still works.** Any HTTP service without a native integration opens in a built-in browser tab routed through the same connection, so the app is useful on day one for the long tail.
5. **One codebase, four platforms**, with layouts tuned for phone, tablet and desktop.
6. **No Labrador cloud.** Config and secrets live on the user's devices and, optionally, on their own server. Nothing about a user's lab leaves their own network.

**Non-goals (for v1)**

- Replacing the Tailscale admin console (ACLs, key expiry, user management stay in Tailscale/Headscale).
- Being a general VPN for the whole phone. Only Labrador's own traffic uses its tunnel.
- Hosting media playback. Labrador controls Jellyfin/Plex sessions and can hand off to their players; it is not a video player in v1.
- Writing configuration files on servers (docker-compose editing, GitOps). Possible later through the optional agent.

## 2. Users and core jobs

Anyone who self-hosts. The 2025 selfh.st survey (4,081 respondents) describes them well: almost all run containers (89% Docker), most serve one to five people, 63% run home automation, 61% run Jellyfin, 45% run Proxmox, and they reach their lab from outside through a VPN (71%) or a reverse proxy (67%). Their stacks differ a lot, so Labrador can't assume any one of them. They are technical and impatient on a phone.

| Job | What Labrador must make one or two taps |
| --- | --- |
| "Is everything OK?" | Home shows health of every service, the one thing that's broken first, with a fix action. |
| "Get me that show/movie." | Unified search across Sonarr/Radarr/Lidarr, add and search, or approve a Seerr request. |
| "Turn that off / is the door locked?" | Home Assistant entities and scenes, pinned to Home. |
| "Did my photos back up?" | Immich and Nextcloud upload/backup status, storage left. |
| "Why is it slow / not downloading?" | Download clients' queues, speeds, pause/resume, indexer health in Prowlarr. |
| "Who is watching?" | Jellyfin/Plex/Emby sessions, transcode reasons, stop a stream. |
| "Something's down." | Restart a container (Docker/Portainer), a VM/LXC (Proxmox), a service, or wake a machine (WoL). Logs one tap away. |
| "What's on my network?" | Router/firewall clients, new devices, WAN throughput, DNS block stats (Pi-hole/AdGuard). |
| "Open the thing that has no integration." | Built-in browser tab over the same connection, with saved logins and SSO. |

## 3. Architecture

```
┌───────────────────────── Labrador app (Flutter) ─────────────────────────┐
│  UI: screens, widgets, design system (tokens from design/system)         │
│  Integration registry  ──  Integration plugins (Dart, one per service)   │
│  HTTP layer (dio)  ──  proxied through ─┐     WebView tabs ─ proxied ─┐  │
│  Storage: SQLite (drift) + OS keychain  │                             │  │
└─────────────────────────────────────────┼─────────────────────────────┼──┘
                                          ▼                             ▼
                 ┌──────────── labrador-core (Go, in-process) ────────────┐
                 │  tsnet node (userspace WireGuard + netstack)           │
                 │  loopback HTTP CONNECT + SOCKS5 proxy (token-guarded)  │
                 │  control API over FFI: login, status, peers, logout    │
                 │  helpers: WoL relay via peer, ICMP-free reachability   │
                 └──────────────────────────────┬─────────────────────────┘
                                                │ WireGuard (DERP fallback)
                    ┌───────────────────────────┴───────────────────────┐
                    │  User's tailnet: nas, pve1, router, docker hosts… │
                    │  Optional: labrador-agent container (phase 3)     │
                    └───────────────────────────────────────────────────┘
```

### 3.1 App shell: Flutter

One Dart codebase builds Android, Windows, macOS and Linux natively, with good desktop support and a mature FFI story. See [ADR 0001](adr/0001-flutter-for-all-platforms.md).

- State: Riverpod. Navigation: go_router with adaptive shells (bottom tab bar on phones, sidebar on tablet/desktop).
- Local DB: drift (SQLite) for dashboards, service definitions, cached data.
- Secrets: `flutter_secure_storage` (Keychain, Android Keystore, Windows Credential Manager, libsecret).
- Charts: a thin custom painter following the design system's chart rules (two validated series colours, no dual axes).

### 3.2 Networking: `labrador-core`, one in-app network for every way people connect

A small Go library built on Tailscale's open-source `tsnet` package (BSD-3). `tsnet` runs a full tailnet node in userspace inside the app process: it needs no `VpnService` permission on Android, no TUN driver on desktop. See [ADR 0002](adr/0002-embedded-tsnet-go-core.md).

- **Build**: `c-shared` libraries for Android (per ABI), Windows (`.dll`), Linux (`.so`), macOS (`.dylib`), built by a Dart native-assets build hook (`app/packages/labrador_core/hook/build.dart`) during `flutter build`. Loaded with `dart:ffi` through a two-function JSON ABI (`LabradorCall`, `LabradorFree`).
- **Traffic path**: core opens a loopback proxy on `127.0.0.1:<random>` protected by a per-launch token. Dart's HTTP client and the WebView tabs use it as their proxy, so MagicDNS names (`sonarr.tail1234.ts.net`, `nas:8989`) and `100.x` IPs just work. WebView proxying uses `ProxyController` on Android, `WKWebsiteDataStore.proxyConfigurations` on macOS 14+, WebView2 `--proxy-server` on Windows and WebKitGTK proxy settings on Linux.
- **Login**: interactive login URL opened in the system browser (Tailscale or Headscale `--login-server`), or a pre-auth key, or a QR code shown by Labrador on a desktop to enrol a phone in seconds. Node state (machine key) is stored encrypted with a key held in the OS keychain.
- **Lifecycle**: the node runs while the app is in the foreground and for a short grace period after. Mobile OSes suspend background apps, which is acceptable because alerts come from the agent (phase 3), not from the phone polling.
- **Already on Tailscale?** If the device's own Tailscale client is running (desktop, or phone with the VPN on), Labrador can skip its node and use the system route ("Use system network" toggle). Default stays embedded.
- **Connection modes.** Self-hosters reach their labs in different ways (r/selfhosted 2025 survey: WireGuard 64%, Tailscale 34%; selfh.st 2025: VPN 71%, reverse proxy 67%, LAN only 12%), so the core supports all of them behind the same loopback proxy:

  | Mode | How | Phase |
  | --- | --- | --- |
  | Tailscale / Headscale | `tsnet` node in-process (default) | 1 |
  | WireGuard | userspace `wireguard-go` + gVisor netstack (the same stack `tsnet` uses), config imported from a `.conf` file or QR code (wg-easy, PiVPN, router exports) | 1 |
  | Public URL | direct HTTPS through the user's reverse proxy (Nginx Proxy Manager, Traefik, Caddy), Cloudflare Tunnel or Pangolin; handles basic auth, client certificates, Cloudflare Access service tokens and SSO front doors (authentik, Authelia) | 1 |
  | LAN | direct addresses, used automatically when the device is on the home network | 1 |
  | NetBird, ZeroTier | embedded clients if their Go libraries allow it | after 1.0 |

  Each service can hold several addresses (LAN, tunnel, public) and Labrador picks the first that answers, so the same setup works at home and away.
- **Prior art to evaluate first**: the `tailscale` Dart package on pub.dev wraps `tsnet` the same way but is pre-1.0 and has no Windows support. Week 1 spike decides: adopt and contribute Windows support upstream, or keep our own thin core. Either way the Dart-side interface below stays the same.

```dart
abstract class TailnetConnection {
  Stream<TailnetState> get state;           // stopped, needsLogin(url), starting, running(self, peers), error
  Future<void> start({Uri? controlUrl, String? authKey, String hostname});
  Future<List<Peer>> peers();
  Uri get proxyUri;                         // http://token@127.0.0.1:port
  Future<void> logout();
}
```

### 3.3 Integration model

Each service is an **integration plugin**: a Dart package in `app/integrations/<id>/` implementing one interface. See [ADR 0003](adr/0003-integration-plugin-model.md).

```dart
abstract class Integration {
  IntegrationManifest get manifest;   // id, name, category, logo, default ports, auth fields
  Future<HealthStatus> health(ServiceInstance s);
  List<TileSpec> tiles(ServiceInstance s);          // what the Home tile shows
  List<ActionSpec> actions(ServiceInstance s);      // restart, search, pause…
  Widget? detailScreen(ServiceInstance s);          // native screens (optional)
  List<SearchProvider> search(ServiceInstance s);   // joins unified search (optional)
}
```

- **Clients are generated** wherever a service publishes OpenAPI (Sonarr, Radarr, Lidarr, Prowlarr, Jellyfin, Seerr, Immich, Proxmox schema, Home Assistant REST) and handwritten where it doesn't.
- **Capability levels** per integration: L0 *Link* (open web UI through the tailnet), L1 *Health* (up/down + version), L2 *Dashboard* (live numbers on the tile), L3 *Control* (actions), L4 *Native* (full screens). Everything ships at L0 for free; we climb levels by demand.
- **Declarative integrations (no code).** A large share of self-hosted apps expose a simple REST API. For these, an integration is a JSON/YAML definition (endpoints, auth type, fields for the tile, a few actions) that Labrador loads at runtime as data. Anyone can write one, test it against their own server inside the app, and submit it to a public `labrador-integrations` catalogue that the app fetches and verifies (signed index). This is how Labrador reaches "all homelabs" without waiting for app releases. Code plugins are kept for deep, native screens.
- **Generic integrations** cover the long tail: *HTTP JSON tile* (point at any JSON endpoint, pick fields with JSONPath), *Prometheus query tile*, *Uptime Kuma/Gatus import* for health.
- **Discovery**: after login Labrador lists tailnet peers, probes well-known ports for known services (fingerprinting by response headers/paths, like `/api/v3/system/status` for the arrs), and offers to add what it finds. It can also import an existing Homepage, Homarr or Dashy config, which gives a new user their whole lab in one step.
- **Contract tests**: each integration ships fixtures recorded against a real container (docker-compose in `test/fixtures`), so API drift is caught in CI.

### 3.4 Data, sync and security

- Service definitions, dashboards and UI prefs: SQLite on device.
- API keys, passwords, Tailscale node state: OS keychain only, never in SQLite or logs.
- **Sync between a user's devices** (phase 3): end-to-end encrypted blob stored by the optional agent on the user's own server, reachable over the tailnet. Fallback: encrypted export/import file and the desktop-to-phone QR hand-off.
- Destructive actions (stop, reboot, delete) require confirmation; reboots of the host that runs the agent warn about losing control.
- Optional app lock with biometrics. Telemetry: none by default; opt-in crash reports only.

### 3.5 Optional `labrador-agent` (phase 3)

A tiny Go container joined to the tailnet that runs 24/7 at home. It enables what a sleeping phone can't do: push notifications (via UnifiedPush/ntfy, and APNs/FCM through a relay we document), scheduled checks, Docker socket access without exposing it, WoL from inside the LAN, and the encrypted sync store. The app works fully without it.

## 4. Integration catalogue, ranked by how many self-hosters use each app

Ranking uses the two largest public surveys of self-hosters: **selfh.st 2025** (4,081 responses; share of all respondents below) and the **r/selfhosted 2025 survey** (about 890 responses; marked *r/sh*). Where neither survey asks (the arr stack, download clients), the order follows how central the app is to the media automation stack that both surveys' "favourite software" answers point to. Every reachable web app also works on day one as a browser tab (L0), so this table only decides which apps get native screens first.

**Wave 1: MVP.** The apps the largest groups of self-hosters run.

| App | Category | Evidence |
| --- | --- | --- |
| Docker (direct or via agent) | Containers | 89% deploy Docker |
| Home Assistant | Smart home | 63% run home automation; most-named favourite app |
| Jellyfin | Media server | 61% |
| Proxmox VE | Hypervisor | 45% |
| Portainer | Containers | 33% |
| Plex | Media server | 30% |
| Nextcloud | Files | 30% |
| Immich | Photos | 3rd favourite app; 57% *r/sh* |
| Pi-hole, AdGuard Home | DNS / ad blocking | 34% and 32% *r/sh* |
| Uptime Kuma | Monitoring | 33% *r/sh* |
| Sonarr, Radarr, Prowlarr | Media automation | core of the arr stack |
| qBittorrent, SABnzbd | Download clients | the default torrent and Usenet clients in arr setups |
| Seerr (Overseerr / Jellyseerr) | Requests | the request front end for the arr stack |
| Generic: web UI tab, HTTP JSON tile, Wake-on-LAN | Any | covers everything else |

**Wave 2: v1.0.**

| App | Category | Evidence |
| --- | --- | --- |
| Vaultwarden | Passwords (health only; Labrador never opens the vault) | 41% *r/sh* |
| Syncthing | Files | 26% |
| Minecraft and other game servers (via Pterodactyl/Pelican, Crafty, AMP) | Games | 32% host game servers; Minecraft 26% |
| Audiobookshelf | Media | 21% |
| Nginx Proxy Manager, Traefik, Caddy, Cloudflare Tunnel | Reverse proxy | 21%, 18%, 15%, 14% |
| Gitea, Forgejo | Git | 21%, 15% |
| Grafana | Monitoring | 21% *r/sh* |
| TrueNAS, Unraid, Synology DSM | NAS | 19%, 10%, 10% |
| authentik, Authelia | SSO | 18%, 10% (also used to log in through SSO) |
| OPNsense, pfSense, UniFi, OpenWrt | Router / firewall | 59% run a non-ISP firewall; OPNsense 17% *r/sh* |
| Navidrome | Music | 16% |
| Lidarr, Bazarr, Transmission, Deluge, NZBGet, Tautulli | Media automation | rest of the arr stack |
| Dockge, Komodo | Containers | 10%, 8% |
| Paperless-ngx, Frigate, Beszel, Glances | Various | frequent favourites |

**Wave 3 and community.** Emby, Kodi, Kavita, Komga, Mealie, FreshRSS, Actual Budget, RomM, BookStack, Netdata, Scrutiny, Gatus, Node-RED, MikroTik, Coolify, FileBrowser, Pangolin and anything else, mostly through declarative definitions written by the community.

Readarr is left out: the project was retired in 2025.

## 5. Product surface (v1)

1. **Onboarding**: connect to the lab (Tailscale, Headscale, WireGuard config/QR, public URL or LAN, or a QR from Labrador on a desktop), auto-discover services or import a Homepage/Homarr/Dashy config, pick what to add.
2. **Home**: Needs-attention card, key numbers, service tiles (phone: list; desktop: grid), activity feed.
3. **Media**: unified library search, calendar of upcoming episodes/releases, requests inbox.
4. **Downloads**: all clients' queues merged, speed caps, pause all.
5. **Network**: tailnet peers and path (direct/relay), router clients, WAN graph, DNS blocking toggle.
6. **Servers**: hosts, VMs/LXCs, containers with start/stop/restart and logs.
7. **Service detail**: native screens per integration, plus "Open web UI".
8. **Settings**: integrations, accounts, tailnet, app lock, export/import.
9. **Platform extras** (v1.0): Android home-screen widgets, desktop tray/menu-bar mini dashboard, global search shortcut (Ctrl/Cmd K), notifications via the agent.

## 6. Roadmap

| Phase | Weeks | Outcome |
| --- | --- | --- |
| 0. Spikes | 1–2 | `tsnet` in-process on all four platforms, loopback proxy, WebView proxying proven on Android + Windows. Report: [`docs/spikes/phase0.md`](spikes/phase0.md). Decide adopt-vs-own core. CI builds for all targets. |
| 1. Foundation | 3–6 | App shell, design system in Flutter (tokens from `design/system/tokens.json`), tailnet onboarding, service model, keychain, L0 web UI tabs, discovery. Report: [`docs/phase1.md`](phase1.md). |
| 2. MVP integrations | 7–12 | Wave 1 catalogue at L2–L4, WireGuard and public-URL modes, declarative integration format. Home, Media, Downloads, Network, Servers screens. Contract tests with docker fixtures. Closed beta (Play internal testing or APKs, desktop builds on GitHub Releases). Progress: [`docs/phase2.md`](phase2.md). |
| 3. Agent and sync | 13–16 | `labrador-agent`, push notifications, E2E sync, Docker without exposing the socket. Done in the Labrador server, which took the agent's role: [`docs/phase3.md`](phase3.md). |
| 4. v1.0 | 17–22 | Wave 2 catalogue, public community catalogue, widgets, tray app, accessibility and localisation pass, store submissions (Play, F-Droid, Flathub, a Debian package, winget, Homebrew cask). Done in 1.0.0: [`docs/phase4.md`](phase4.md); store steps in [`docs/stores.md`](stores.md). |

## 7. Repository layout (target)

```
labrador/
  app/                 Flutter app (lib/, integrations/, test/)
  core/                Go: labrador-core (tsnet + proxy + FFI)
  agent/               Go: optional home agent (phase 3)
  design/              design system tokens, components, brand
  docs/                plan, ADRs, integration guides
  tools/               codegen for OpenAPI clients, fixture recorder
  .github/workflows/   CI: lint, unit, contract tests, 5-platform builds
```

## 8. Testing strategy

- **Unit**: Dart and Go, run on every push.
- **Integration contract tests**: per service, against recorded fixtures; a nightly job refreshes fixtures from the latest container images and flags API drift.
- **Tailnet e2e**: a Headscale server plus two `tsnet` nodes in CI; the app's core connects and fetches through the proxy.
- **Golden UI tests** for every screen in dark and light, phone and desktop sizes.
- **Manual device matrix** before each beta: Android 10+, Windows 11, macOS 14+, Debian 12+ / Ubuntu LTS / Fedora.

## 9. Risks and open questions

| Risk | Mitigation |
| --- | --- |
| Go + Flutter build complexity on four targets | Phase 0 spike, prebuilt core artifacts in CI, one `make` entry point. |
| WebView proxy support is uneven (Linux WebKitGTK, Windows/Linux in Flutter) | Fall back to an in-core reverse proxy per service (`127.0.0.1:<port>` → peer) where proxy settings are missing. |
| Unsigned macOS builds trigger Gatekeeper warnings | Ad-hoc signed builds with install notes for now; Developer ID signing and notarisation need the paid Apple Developer Program, revisit if users ask. |
| Tailscale trademark | Say "works with Tailscale"; no Tailscale logo in our marks. Support Headscale equally. |
| Battery and memory on phones | Node runs only in foreground plus grace period; measure in Phase 0. |
| Service APIs change | Generated clients, contract tests, nightly drift job. |
| Credentials stored in app | Keychain only, app lock, no cloud, export encrypted with a passphrase. |

Decided:

- **Free.** No paid tier, no ads, no accounts.
- **Licence: MIT** (see `LICENSE`). Anyone can use, fork and reuse the code. Compatible with Tailscale's BSD-3 `tsnet`.
- **No iOS** (2026-12-15). Platforms are Android, Windows, macOS and Linux. Sharing an iPhone app with anyone needs the paid Apple Developer Program (TestFlight or App Store), which doesn't fit a free app. The core and app keep no iOS code; adding it later would mean an iOS build step in the hook and an `ios/` runner.

Open questions:

None right now. Integration priorities follow the survey data in section 4 and should be refreshed each year when new survey results come out.

## 10. Sources

- selfh.st, [2025 Self-Host User Survey results](https://selfh.st/survey/2025-results/) (4,081 responses; raw data in the selfhst/cdn repository on GitHub).
- [r/selfhosted 2025 survey results](https://selfhosted-survey-2025.deployn.de) (about 890 responses).
- Seerr, [Unifying Overseerr and Jellyseerr](https://docs.seerr.dev/blog/seerr-release/).
