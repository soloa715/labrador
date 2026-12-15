# Labrador: product and technical plan

Labrador is one app for Android, iOS, Windows, macOS and Linux that controls a whole homelab. It carries its own Tailscale node inside the app, so a phone joins the tailnet without installing the Tailscale app or turning on a system VPN, and it speaks the native APIs of the self-hosted services people actually run.

Status: planning. Nothing is built yet. This document is the source of truth for scope and architecture until code exists; decisions are recorded as ADRs in [`docs/adr`](adr/).

Design: see [`design/`](../design/) in this repo, the [Labrador design system](https://claude.ai/artifact/WRcooARi3F7uNrZEt5YXoe) and the [app screens canvas](https://claude.ai/artifact/HmfaWY6qKqdDYSqK2PVkCv).

---

## 1. Goals and non-goals

**Goals**

1. **Zero-setup remote access.** Install Labrador, sign in to Tailscale (or a Headscale server) once, and every service on the tailnet is reachable from inside the app. No VPN profile, no port forwarding, no reverse proxy required.
2. **Native control, not bookmarks.** Each supported service gets real screens and actions (search and grab in Sonarr, approve a Jellyseerr request, restart a container, reboot a VM), not just an embedded web page.
3. **Everything else still works.** Any HTTP service without a native integration opens in a built-in browser tab routed through the tailnet, so the app is useful on day one for the long tail.
4. **One codebase, five platforms**, with layouts tuned for phone, tablet and desktop.
5. **No Labrador cloud.** Config and secrets live on the user's devices and, optionally, on their own server. Nothing about a user's lab leaves their tailnet.

**Non-goals (for v1)**

- Replacing the Tailscale admin console (ACLs, key expiry, user management stay in Tailscale/Headscale).
- Being a general VPN for the whole phone. Only Labrador's own traffic uses its tunnel.
- Hosting media playback. Labrador controls Jellyfin/Plex sessions and can hand off to their players; it is not a video player in v1.
- Writing configuration files on servers (docker-compose editing, GitOps). Possible later through the optional agent.

## 2. Users and core jobs

The person who runs a server at home (or a few), with an arr stack, a media server, a router, a hypervisor or NAS, maybe Home Assistant. They are technical and impatient on a phone.

| Job | What Labrador must make one or two taps |
| --- | --- |
| "Is everything OK?" | Home shows health of every service, the one thing that's broken first, with a fix action. |
| "Get me that show/movie." | Unified search across Sonarr/Radarr/Lidarr/Readarr, add and search, or approve a Jellyseerr/Overseerr request. |
| "Why is it slow / not downloading?" | Download clients' queues, speeds, pause/resume, indexer health in Prowlarr. |
| "Who is watching?" | Jellyfin/Plex/Emby sessions, transcode reasons, stop a stream. |
| "Something's down." | Restart a container (Docker/Portainer), a VM/LXC (Proxmox), a service, or wake a machine (WoL). Logs one tap away. |
| "What's on my network?" | Router/firewall clients, new devices, WAN throughput, DNS block stats (Pi-hole/AdGuard). |
| "Open the thing that has no integration." | Built-in tailnet browser tab with saved logins. |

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

One Dart codebase builds Android, iOS, Windows, macOS and Linux natively, with good desktop support and a mature FFI story. See [ADR 0001](adr/0001-flutter-for-all-platforms.md).

- State: Riverpod. Navigation: go_router with adaptive shells (bottom tab bar on phones, sidebar on tablet/desktop).
- Local DB: drift (SQLite) for dashboards, service definitions, cached data.
- Secrets: `flutter_secure_storage` (Keychain, Android Keystore, Windows Credential Manager, libsecret).
- Charts: a thin custom painter following the design system's chart rules (two validated series colours, no dual axes).

### 3.2 Networking: embedded Tailscale via `labrador-core`

A small Go library built on Tailscale's open-source `tsnet` package (BSD-3). `tsnet` runs a full tailnet node in userspace inside the app process: it needs no VPN entitlement on iOS, no `VpnService` permission on Android, no TUN driver on desktop. See [ADR 0002](adr/0002-embedded-tsnet-go-core.md).

- **Build**: `c-shared` libraries for Android (per ABI), Windows (`.dll`), Linux (`.so`), macOS (`.dylib`); `c-archive` wrapped in an `.xcframework` for iOS. Loaded with `dart:ffi`; bindings generated by `ffigen`.
- **Traffic path**: core opens a loopback proxy on `127.0.0.1:<random>` protected by a per-launch token. Dart's HTTP client and the WebView tabs use it as their proxy, so MagicDNS names (`sonarr.tail1234.ts.net`, `nas:8989`) and `100.x` IPs just work. WebView proxying uses `ProxyController` on Android, `WKWebsiteDataStore.proxyConfigurations` on iOS 17+/macOS 14+, WebView2 `--proxy-server` on Windows and WebKitGTK proxy settings on Linux.
- **Login**: interactive login URL opened in the system browser (Tailscale or Headscale `--login-server`), or a pre-auth key, or a QR code shown by Labrador on a desktop to enrol a phone in seconds. Node state (machine key) is stored encrypted with a key held in the OS keychain.
- **Lifecycle**: the node runs while the app is in the foreground and for a short grace period after. Mobile OSes suspend background apps, which is acceptable because alerts come from the agent (phase 3), not from the phone polling.
- **Already on Tailscale?** If the device's own Tailscale client is running (desktop, or phone with the VPN on), Labrador can skip its node and use the system route ("Use system network" toggle). Default stays embedded.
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

- **Clients are generated** wherever a service publishes OpenAPI (Sonarr, Radarr, Lidarr, Readarr, Prowlarr, Jellyfin, Overseerr/Jellyseerr, Proxmox schema, Home Assistant REST) and handwritten where it doesn't.
- **Capability levels** per integration: L0 *Link* (open web UI through the tailnet), L1 *Health* (up/down + version), L2 *Dashboard* (live numbers on the tile), L3 *Control* (actions), L4 *Native* (full screens). Everything ships at L0 for free; we climb levels by demand.
- **Generic integrations** cover the long tail: *HTTP JSON tile* (point at any JSON endpoint, pick fields with JSONPath), *Prometheus query tile*, *Uptime Kuma/Gatus import* for health.
- **Discovery**: after login Labrador lists tailnet peers, probes well-known ports for known services (fingerprinting by response headers/paths, like `/api/v3/system/status` for the arrs), and offers to add what it finds. It can also import an existing Homepage, Homarr or Dashy config.
- **Contract tests**: each integration ships fixtures recorded against a real container (docker-compose in `test/fixtures`), so API drift is caught in CI.

### 3.4 Data, sync and security

- Service definitions, dashboards and UI prefs: SQLite on device.
- API keys, passwords, Tailscale node state: OS keychain only, never in SQLite or logs.
- **Sync between a user's devices** (phase 3): end-to-end encrypted blob stored by the optional agent on the user's own server, reachable over the tailnet. Fallback: encrypted export/import file and the desktop-to-phone QR hand-off.
- Destructive actions (stop, reboot, delete) require confirmation; reboots of the host that runs the agent warn about losing control.
- Optional app lock with biometrics. Telemetry: none by default; opt-in crash reports only.

### 3.5 Optional `labrador-agent` (phase 3)

A tiny Go container joined to the tailnet that runs 24/7 at home. It enables what a sleeping phone can't do: push notifications (via UnifiedPush/ntfy, and APNs/FCM through a relay we document), scheduled checks, Docker socket access without exposing it, WoL from inside the LAN, and the encrypted sync store. The app works fully without it.

## 4. Integration catalogue

Priority: **P0** = MVP, **P1** = v1.0, **P2** = after 1.0. Every service is reachable as L0 (web UI tab) from day one.

| Category | P0 | P1 | P2 |
| --- | --- | --- | --- |
| Media management (arr) | Sonarr, Radarr, Prowlarr | Lidarr, Readarr, Bazarr | Tdarr, Recyclarr status, Unpackerr |
| Requests | Jellyseerr / Overseerr | Ombi | |
| Download clients | qBittorrent, SABnzbd | Transmission, Deluge, NZBGet, rTorrent/ruTorrent | Aria2, JDownloader |
| Media servers | Jellyfin | Plex, Emby, Tautulli | Navidrome, Audiobookshelf, Kavita, Komga, Immich |
| Containers & hosts | Docker (via agent or TCP+TLS), Portainer | Proxmox VE, Unraid, TrueNAS SCALE | Kubernetes (read-only), Cockpit, Synology DSM |
| Network & router | OPNsense, Pi-hole | pfSense, AdGuard Home, OpenWrt, UniFi Network, MikroTik RouterOS | Nginx Proxy Manager, Traefik dashboard, Caddy |
| Monitoring | Uptime Kuma | Glances, Netdata, Prometheus query tile | Grafana (embed panels), Scrutiny |
| Smart home | | Home Assistant | Node-RED, Frigate |
| Files & productivity | | Nextcloud, Syncthing | Paperless-ngx, Vaultwarden status, Gitea/Forgejo |
| Generic | HTTP JSON tile, Web UI tab, WoL | Prometheus tile, Homepage/Homarr import | Custom actions (HTTP request buttons) |

## 5. Product surface (v1)

1. **Onboarding**: join tailnet (Tailscale, Headscale, or QR from desktop), auto-discover services, pick what to add.
2. **Home**: Needs-attention card, key numbers, service tiles (phone: list; desktop: grid), activity feed.
3. **Media**: unified library search, calendar of upcoming episodes/releases, requests inbox.
4. **Downloads**: all clients' queues merged, speed caps, pause all.
5. **Network**: tailnet peers and path (direct/relay), router clients, WAN graph, DNS blocking toggle.
6. **Servers**: hosts, VMs/LXCs, containers with start/stop/restart and logs.
7. **Service detail**: native screens per integration, plus "Open web UI".
8. **Settings**: integrations, accounts, tailnet, app lock, export/import.
9. **Platform extras** (P1): Android/iOS home-screen widgets, desktop tray/menu-bar mini dashboard, global search shortcut (Ctrl/Cmd K), notifications via the agent.

## 6. Roadmap

| Phase | Weeks | Outcome |
| --- | --- | --- |
| 0. Spikes | 1–2 | `tsnet` in-process on all five platforms, loopback proxy, WebView proxying proven on Android + iOS + Windows. Decide adopt-vs-own core. CI builds for all targets. |
| 1. Foundation | 3–6 | App shell, design system in Flutter (tokens from `design/system/tokens.json`), tailnet onboarding, service model, keychain, L0 web UI tabs, discovery. |
| 2. MVP integrations | 7–12 | P0 catalogue at L2–L4. Home, Media, Downloads, Network, Servers screens. Contract tests with docker fixtures. Closed beta (TestFlight, Play internal, desktop builds on GitHub Releases). |
| 3. Agent and sync | 13–16 | `labrador-agent`, push notifications, E2E sync, Docker without exposing the socket. |
| 4. v1.0 | 17–22 | P1 catalogue, widgets, tray app, accessibility and localisation pass, store submissions (App Store, Play, F-Droid, Flathub, winget, Homebrew cask). |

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
- **Manual device matrix** before each beta: Android 10+, iOS 17+, Windows 11, macOS 14+, Ubuntu LTS / Fedora.

## 9. Risks and open questions

| Risk | Mitigation |
| --- | --- |
| Go + Flutter build complexity on five targets | Phase 0 spike, prebuilt core artifacts in CI, one `make` entry point. |
| WebView proxy support is uneven (older iOS, Linux WebKitGTK) | Require iOS 17 for proxied web tabs; fall back to an in-core reverse proxy per service (`127.0.0.1:<port>` → peer) where proxy settings are missing. |
| App Store review of an app that embeds networking | Userspace only, no Network Extension, clear privacy text; precedent exists for tsnet-based apps. |
| Tailscale trademark | Say "works with Tailscale"; no Tailscale logo in our marks. Support Headscale equally. |
| Battery and memory on phones | Node runs only in foreground plus grace period; measure in Phase 0. |
| Service APIs change | Generated clients, contract tests, nightly drift job. |
| Credentials stored in app | Keychain only, app lock, no cloud, export encrypted with a passphrase. |

Decided:

- **Free.** No paid tier, no ads, no accounts.
- **Licence: MIT** (see `LICENSE`). Anyone can use, fork and reuse the code. Compatible with Tailscale's BSD-3 `tsnet`.

Open question:

1. MVP focus: is the arr + Jellyfin + router set above the right first slice?
