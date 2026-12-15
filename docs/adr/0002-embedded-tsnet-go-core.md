# ADR 0002: Embed a Tailscale node in-process with tsnet

Status: Proposed · 2026-12-15

## Context
The core promise is that a user installs Labrador and reaches their homelab without installing or configuring Tailscale on the phone. System VPN routes (Android `VpnService`, iOS Network Extension) need permissions, entitlements and conflict with other VPNs.

## Options
1. **Require the official Tailscale app.** Zero work, but breaks the promise.
2. **System VPN inside our app** (fork of tailscale-android / Network Extension). Whole-device tunnel, heavy entitlements, conflicts with the user's own VPN.
3. **Userspace node with `tsnet`, scoped to the app.** No permissions, no conflicts; only Labrador's traffic is tunnelled.

## Decision
Option 3. A Go library `labrador-core` wraps `tsnet`, exposes a token-guarded loopback HTTP/SOCKS5 proxy for Dart and WebViews, and a small C ABI for control (start, login URL, status, peers, logout). Built as `c-shared` (Android, desktop) and `c-archive`/xcframework (iOS). Supports Tailscale and Headscale control servers. Evaluate the `tailscale` pub.dev package in the Phase 0 spike and adopt it if it can gain Windows support.

## Update 2026-12-15: more than Tailscale
Labrador targets every homelab, and many self-hosters use plain WireGuard (64% in the r/selfhosted 2025 survey against 34% for Tailscale) or a public reverse proxy. `labrador-core` therefore also runs a userspace `wireguard-go` tunnel on the same gVisor netstack, imported from a `.conf` file or QR code, and supports direct LAN and public-URL connections behind the same loopback proxy. Tailscale/Headscale stays the default and the smoothest path.

## Consequences
- Works on every platform without OS-level VPN permissions.
- The node only runs while the app runs; background alerts need the optional agent.
- Adds Go toolchain to the build; CI publishes prebuilt core binaries.
- If the device already runs Tailscale, a "Use system network" toggle bypasses the embedded node.
