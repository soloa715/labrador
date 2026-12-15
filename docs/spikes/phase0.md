# Phase 0 spike: built-in tailnet and WireGuard

Status: core and Linux proven here; Android, Windows and macOS builds run in CI; device checks listed at the end are still to do.
Platforms: Android, Windows, macOS, Linux (Debian and others). iOS is out of scope (see [ADR 0001](../adr/0001-flutter-for-all-platforms.md)).

![The spike app on Linux, connected to a fake lab by tailnet and WireGuard at once](phase0-linux.png)

## What was built

| Piece | Where | What it does |
| --- | --- | --- |
| `labrador-core` | [`core/`](../../core) | Go library. A **router** picks a transport per destination: the embedded `tsnet` node for `100.x`/`fd7a:` addresses and MagicDNS names (`sonarr`, `sonarr.tailnet.ts.net`), a userspace **WireGuard** tunnel (`wireguard-go` on gVisor netstack) for addresses in its `AllowedIPs`, and the device's own network for everything else (LAN, public URLs). |
| Loopback proxy | `core/proxy` | One `127.0.0.1:<random>` port speaking HTTP CONNECT, plain HTTP forwarding and SOCKS5. Every request needs the per-launch token (Basic proxy auth or SOCKS5 password). |
| Web-tab forwarder | `core/proxy/forward.go` | Serves one lab service on its own loopback port, guarded by a one-time token turned into a cookie. Any web view (or the desktop browser) can show it with no proxy settings. Rewrites redirects and cookie domains. |
| C ABI | `core/ffi` | Two functions: `LabradorCall(method, json)` and `LabradorFree`. Methods are listed in `core/engine/dispatch.go`. |
| Dart package | [`app/packages/labrador_core`](../../app/packages/labrador_core) | Native-assets build hook that runs `go build -buildmode=c-shared` for the target during `flutter build`, plus typed Dart wrappers and a proxied `HttpClient`. |
| Spike app | [`app/`](../../app) | One screen: connect with Tailscale/Headscale or a pasted WireGuard config, see peers and handshake, fetch a URL from Dart through the proxy and with the core's probe, open a web UI, read Go memory numbers. |
| Fake lab | `core/fakelab`, `core/cmd/labrador-fakelab` | A control server (Tailscale's `testcontrol`, standing in for Tailscale/Headscale) with a DERP relay, a tailnet machine `sonarr` on :8989, and a WireGuard server with a service on `10.99.0.1:8096`. Lets anyone try the app with no real lab. |

## Results

| Check | Result |
| --- | --- |
| Go unit and integration tests (`go test -race ./...`): proxy (HTTP, CONNECT, SOCKS5, token rejection), forwarder, router, WireGuard tunnel between two userspace peers, two-node tailnet end to end (IP, MagicDNS FQDN and bare name) | Pass |
| Dart package tests against the real native library | Pass |
| App end-to-end on Linux (`tools/e2e-linux.sh`): app joins the fake lab's tailnet, fetches `http://sonarr:8989` via the proxy, adds WireGuard, fetches `http://10.99.0.1:8096`, both at once | Pass, about 8 s |
| Telemetry | Core is built with `ts_omit_logtail`; `status.telemetryCompiledIn` is false and is asserted in tests |
| Core library size (linux/amd64, stripped) | about 25 MB (35 MB unstripped) |
| Go memory with tailnet + WireGuard up, idle (Linux) | about 22 MB heap, 34 MB reserved, ~110 goroutines |
| Android, Windows, macOS release builds | Built by CI on every PR (`.github/workflows/ci.yml`) |
| Debian | Linux bundle is started on a clean `debian:12` container in CI. A bundle built on Ubuntu 24.04 failed there (`undefined symbol: g_once_init_enter_pointer`, glib 2.80 vs Debian 12's 2.74), so Linux builds are made on Ubuntu 22.04 |

## Decisions

1. **Keep our own core** instead of adopting the `tailscale` package on pub.dev (0.9.0, MIT). It is well made, but has no Windows support, carries only Tailscale traffic, and offers Dart sockets rather than one proxy that web views can use too. We reused two of its ideas, with credit in the code: feeding Android's network interfaces from Dart (Go can't list them on Android 11+), and its build-hook toolchain setup.
2. **Web tabs use the loopback forwarder first.** It works the same in every web view and in the desktop browser (Windows and Linux have no `webview_flutter` backend, so the spike opens the system browser there). Setting a proxy on the web view itself (Android `ProxyController`, WebView2 `--proxy-server`, macOS 14 `proxyConfigurations`) avoids the forwarder's rewriting and is the Phase 1 follow-up for apps that break behind it.
3. **Cleartext HTTP is allowed** (Android network security config, macOS ATS), and user-installed CAs are trusted on Android, because most lab services are plain HTTP or self-signed.
4. **Node state** is a file in the app-support folder for now. Phase 1 moves it behind a keychain-held key, as the plan says.

## Still to check on real devices

- Android phone on Wi-Fi and mobile data: join a real tailnet, MagicDNS, direct vs DERP path, battery over 30 minutes in the foreground.
- Windows 11 and macOS 14+: same checks; macOS app is unsigned, so it opens with right-click > Open.
- A real Headscale server and a real WireGuard router export (wg-easy or a router), not just the fake lab.
- Web tabs with a few real apps (Sonarr, Jellyfin, Home Assistant) through the forwarder.

How to try it: download the build for your platform from the PR's CI run, or run `go run -tags ts_omit_logtail ./cmd/labrador-fakelab` in `core/` and paste its control URL or WireGuard config into the app.
