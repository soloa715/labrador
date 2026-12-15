# Phase 1: foundation

Status: built and tested on Linux; Android, Windows and macOS builds run in CI. Device checks from [Phase 0](spikes/phase0.md) still apply.

![Labrador on Linux after onboarding: Sonarr found over the tailnet and Jellyfin over WireGuard, both healthy](phase1/home-linux.png)

## What a user can do now

1. **Onboard** in four steps: welcome, pick how they reach the lab (Tailscale, Headscale, WireGuard, or home network / public URLs with no tunnel), connect, find services.
2. **Connect** with the built-in node. Tailscale and Headscale open the sign-in page in the system browser (or take a pre-auth key); WireGuard takes a pasted config from wg-easy, PiVPN or a router. Both can run at once. Connections come back on the next launch.
3. **Find services.** Discovery knocks on the usual ports of the Wave 1 apps on every tailnet peer, the WireGuard server and any host the user types, then recognises what answers by page title or a public API path. Unknown web apps are offered as "Web app" with their page title.
4. **See health on Home.** Each service has addresses tried in order (home network, tunnel, public), so the same setup works at home and away. Tiles show Healthy, Degraded or Down with a word and icon, response time and version where the API gives it. Broken services rise into a "Needs attention" card.
5. **Open any web UI** over the lab connection (L0): in-app web view on Android and macOS, the system browser on Windows and Linux, both through the core's loopback forwarder.
6. **Add or edit a service by hand**, with an optional API key and a per-service "trust self-signed certificate" switch.
7. **Network screen**: tailnet peers with direct or relay path, WireGuard handshake and traffic, disconnect, log out, remove config.
8. **Settings**: dark, light or system theme; keychain status; the integration list; Diagnostics (the Phase 0 bench); reset.

## How it's built

| Piece | Notes |
| --- | --- |
| Design system | `app/tool/gen_tokens.dart` turns `design/system/tokens.json` into Dart constants; a test fails if they drift. Both themes, the type scale (variable fonts with explicit weight axes), spacing and radii come from the tokens. Contrast of text on ground and surface is checked in tests. |
| App shell | Bottom tab bar under 840 px, sidebar above. Home, Network, Settings; Media, Downloads and Servers join in Phase 2. |
| State | Riverpod 3 notifiers for config, connection and health. |
| Storage | Settings and service definitions in one JSON file in the app-support folder, written atomically. |
| Secrets | `flutter_secure_storage`: Keychain (legacy file keychain, since macOS builds are ad-hoc signed), Android Keystore-backed storage, Windows Credential Manager, libsecret. Holds API keys, the WireGuard config and the tailnet state key. Without a keychain (Linux with no Secret Service), keys last until the app quits and Settings says so. On Linux the app checks the session bus for a Secret Service before touching libsecret, because the plugin aborts the process when there is none (caught by the Debian smoke test). |
| Tailnet node state | Encrypted at rest. The core keeps the node's keys in one AES-256-GCM file (`core/tailnet/encstore.go`) whose 32-byte key comes from the keychain. A Phase 0 plain state file is imported once and deleted. If the key is lost, the app clears the state and asks to sign in again. |
| Discovery | New core call `scan` dials host:port lists through the router (48 at a time), so tailnet names, WireGuard addresses and LAN hosts all work. Fingerprinting is in Dart (`lib/net/discovery.dart`). |
| Health (L1) | `lib/net/health.dart`. Any answer below 500 is up; 401/403 with a saved key is "Key rejected"; 5xx is degraded; TLS and connection errors are explained per address. Checked on start, every 30 s, on pull-to-refresh and on demand. |

## Choices that differ from the plan

- **No drift (SQLite) yet.** Phase 1 stores a handful of settings and service definitions, so a JSON file is enough. drift arrives with Phase 2's cached data (queues, libraries, calendars), behind the same `ConfigStore` interface.
- **No go_router.** Three tabs and pushed detail pages don't need it, and Flutter 3.50 moved Material into the separate `material_ui` package, which go_router doesn't use yet. Revisit for deep links in Phase 2.
- **Logos are initials** until integrations ship their own icons.

## Tests

| Suite | What it covers |
| --- | --- |
| `core` Go tests | Encrypted state store (round trip, no plaintext on disk, wrong key, Phase 0 import); scan |
| `labrador_core` Dart tests | `scan` through the real native library |
| `app/test` (24) | Tokens in sync and contrast; config JSON and address kinds; discovery fingerprints (including a dashboard that mentions Sonarr not being taken for Sonarr); health states and address fallback; onboarding for Tailscale, Headscale and direct; phone and desktop layouts; adding a service keeps its key out of the config file; light theme |
| `tools/e2e-linux.sh` | Real app and core against the fake lab: onboard by Headscale, node state encrypted on disk, discovery finds the Sonarr look-alike on the tailnet, health turns green, add WireGuard, discovery finds the Jellyfin look-alike behind it with its version, both tunnels at once, loopback forwarder for web UIs. About 10 s. |

## Next (Phase 2)

Wave 1 integrations at L2–L4 with native screens, public-URL extras (basic auth, client certificates, Cloudflare Access), the declarative integration format, Media, Downloads and Servers tabs, contract tests against real containers, and the closed beta.
