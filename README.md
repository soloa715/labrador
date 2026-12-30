# Labrador•

A loyal remote for your homelab.

Labrador is a single app for **Android, Windows, macOS and Linux** that controls anyone's homelab. It has **Tailscale and WireGuard built in** (or uses your public URL), so your phone reaches your servers without installing or configuring anything else, and it speaks the native APIs of the apps self-hosters run most: Docker, Home Assistant, Jellyfin, Plex, Proxmox, Immich, Nextcloud, Pi-hole, the arr stack and more. Anything without an integration still opens in a built-in browser tab, and anyone can add an app with a simple definition file.

> Status: Phase 1 (foundation) built: onboarding with the built-in Tailscale/Headscale/WireGuard connection, service discovery, health on Home, web UIs over the tunnel ([docs/phase1.md](docs/phase1.md)). Phase 2 done and in closed beta: native screens for Sonarr, Radarr, Prowlarr, Jellyfin, Home Assistant, qBittorrent, SABnzbd, Docker, Portainer, Proxmox, Pi-hole, AdGuard Home, Plex, Emby, Lidarr, Bazarr, Navidrome, Audiobookshelf, Immich, Nextcloud, Uptime Kuma, Seerr, Scryer, Pterodactyl, Proxmox Backup Server, Unraid, Beszel, Komodo, OPNsense, Synology DSM, UniFi Network and Tailscale, any other app from a small JSON file ([docs/integrations.md](docs/integrations.md), [docs/server-screens.md](docs/server-screens.md)), live numbers on Home, Media, Downloads and Servers tabs, ad-blocking switches and Wake-on-LAN on the Network tab, and public URLs behind Cloudflare Access or a client certificate ([docs/phase2.md](docs/phase2.md)).

**1.0** adds Transmission, NZBGet and 20+ more apps, community apps, Ctrl/Cmd K search, app lock, encrypted export and import, an Android home-screen widget, a desktop tray icon and an accessibility pass ([docs/phase4.md](docs/phase4.md)). Store listings: [docs/stores.md](docs/stores.md).

**Testing the beta?** Start with the [beta guide](docs/beta.md): install, connect, update and report problems.

**Labrador server**: set your lab up once, and everyone in the household joins with an invite code and gets every app, while the API keys stay on your server. It also sends notifications (a service down, a download finished, a new episode), shares the Docker on its own machine safely, and syncs your own setup between your devices, end-to-end encrypted ([docs/phase3.md](docs/phase3.md)). See [docs/server.md](docs/server.md). An AI coding agent can set it up for you: paste [this prompt](docs/agent-setup-prompt.md) into Claude Code, Codex, Antigravity or similar on your server.

**Download**: every platform's build is on the [releases page](https://github.com/soloa715/labrador/releases/latest), and the app updates itself from there. How releases are made: [docs/releasing.md](docs/releasing.md).

- **Plan**: [docs/PLAN.md](docs/PLAN.md)
- **Decisions**: [docs/adr](docs/adr)
- **Design system** (tokens, components, brand book): [design/system](design/system)
- **Brand**: [design/brand](design/brand)

Free and open source under the [MIT licence](LICENSE).

Works with Tailscale, Headscale and WireGuard. Labrador is not affiliated with Tailscale Inc.
