# Labrador server

Set your homelab up once, and give everyone in the household every app.

The Labrador server is a small program you run at home (or anywhere that can reach your services). An admin shares their services to it from the Labrador app. Everyone else joins with an invite code and gets the same services on Home, Media, Downloads and Servers, ready to use. **The API keys and passwords stay on the server**: members' devices never receive them, and their requests go through the server, which adds the key on the way.

```
 member's phone ──X-Labrador-Token──▶ labrador-server ──API key──▶ Sonarr, Jellyfin, qBittorrent…
                                       (keys, members,
                                        invites, roles)
```

| Admin, after sharing | An invite to pass on |
| --- | --- |
| ![Settings with a Labrador server](server/settings-admin.png) | ![Invite code](server/invite-code.png) |
| ![Pick the services to share](server/share-services.png) | ![Members](server/members.png) |

## Run it

### The quick way: let an AI agent do it

Open Claude Code, Codex, Antigravity or any coding agent on the machine that runs your apps (over SSH is fine) and paste [the setup prompt](agent-setup-prompt.md). The same prompt is one tap away in the app under **Settings, Labrador server, Set up with an AI agent**. The agent installs the server, claims it, finds your apps, reads their API keys from their config files (and asks you for the ones only you can make), shares them, checks each one through the server, and hands you an admin invite code. It asks before anything it can't undo, and removes its own access once you've joined.

### By hand

Docker, with the image each release publishes:

```sh
docker run -d --name labrador-server --restart unless-stopped \
  -p 8470:8470 -v labrador-server:/data ghcr.io/soloa715/labrador-server:latest
docker logs labrador-server   # shows the one-time setup code
```

Or build it from this repository: `docker build -t labrador-server -f core/cmd/labrador-server/Dockerfile core`.

Or the binary for your system (`labrador-server-linux-amd64`, `-linux-arm64` for a Raspberry Pi, `-darwin-arm64`, `-windows-amd64.exe`…) from the [latest release](https://github.com/soloa715/labrador/releases/latest), then `labrador-server -data ./data`.

| Setting | Flag | Environment | Default |
| --- | --- | --- | --- |
| Listen address (empty: tailnet only) | `-listen` | `LABRADOR_LISTEN` | `:8470` |
| State directory | `-data` | `LABRADOR_DATA` | `./labrador-data` |
| Name shown in the app | `-name` | `LABRADOR_NAME` | `Home` |
| First admin's setup code | `-setup-code` | `LABRADOR_SETUP_CODE` | random, printed in the log |
| Join a tailnet with this auth key | | `TS_AUTHKEY` | off |
| Name on the tailnet | `-hostname` | `TS_HOSTNAME` | `labrador` |
| Headscale URL | `-control-url` | `TS_CONTROL_URL` | Tailscale |

### Reaching it

- **On the tailnet**: set `TS_AUTHKEY` and the server joins your tailnet as `http://labrador` with Tailscale built in (no Tailscale container needed), and reaches services on the tailnet itself. Members whose app is on the tailnet use `http://labrador`.
- **At a public address**: put it behind your reverse proxy with HTTPS (Caddy, Traefik, Nginx Proxy Manager, Cloudflare Tunnel). Members then need **no Tailscale account at all**: their app talks only to the server, and the server talks to your services at home. Use HTTPS here; the device tokens travel in a header.
- **On the home network**: `http://<host>:8470`.

## Set up and share

1. In Labrador on your own device, open **Settings, Labrador server, Join or set up a server**, enter the server's address and the setup code from its log. You become its admin. The code works once.
2. **Share services**: tick the services everyone should get. Their keys are sent to the server. Share again whenever you add or change one.
3. **Invite someone**: pick what they can do (Member, View only or Admin) and send the invite link (**Copy invite**). Codes work once and expire after three days.
4. They tap the link (Android and macOS open Labrador with everything filled in), or paste it into **I have an invite to a Labrador server** on Labrador's first screen (or the same button in Settings). Typing the address and the code still works. Their app shows every shared service at once.

### Invites that work away from home

When the server is on a tailnet (`TS_AUTHKEY`), the invite can **include Tailscale** (or Headscale); it's ticked by default. Joining with such a link brings the person's device onto the tailnet with Labrador's built-in client: their browser opens the Tailscale sign-in once. From then on the app knows both of the server's addresses, home and tailnet. When one stops answering (a phone leaving Wi-Fi for mobile data, or coming home), the very next request goes to the other and stays there, so there's nothing to reconnect.

- Their Tailscale account has to be able to reach the server: invite them to your tailnet, or share the server's machine with them from the Tailscale admin console.
- To spare them an account, add a single-use **auth key** to the invite (Tailscale admin console, Settings, Keys; or `headscale preauthkeys create`). It travels inside the link, so send it privately.
- If their app is already on a tailnet, it stays on it and uses the server's tailnet address through it.
- Joining from mobile data works too: the app finishes the sign-in first, then joins over the tailnet.

**Members** manage who's in: change a role or remove a device, which locks it out immediately. Removed devices need a new invite.

## Roles

| | Admin | Member | View only |
| --- | --- | --- | --- |
| See every shared service, live numbers, queues, logs | ✓ | ✓ | ✓ |
| Pause downloads, add shows, restart containers, toggle lights | ✓ | ✓ | |
| Wake a sleeping PC or server (Wake-on-LAN) | ✓ | ✓ | |
| Share services, invite, manage members | ✓ | | |

View-only members can send only reads (GET and HEAD) through the server, plus sign-in requests to apps that need them (qBittorrent).

## How it works and what it keeps

- One JSON file in the data directory, readable only by the server's user: members (device name, role, a SHA-256 hash of their token), invites (hash of the code, role, expiry, uses left), the shared services and their credentials. Back it up like any other secret; anyone with the file has your keys.
- Credentials are worked out by the admin's app, which knows each app's sign-in scheme: a header (`X-Api-Key`, `Authorization: Bearer`, Jellyfin's `MediaBrowser`, Proxmox's `PVEAPIToken`), a query parameter (SABnzbd's `apikey`), or a sign-in form the server fills in (qBittorrent). So the server needs no code per app, and new integrations work with it unchanged.
- `/proxy/<service>/<path>` relays a request: it drops the device token, adds the credentials, and rewrites `Origin`/`Referer` to the app's own address (qBittorrent checks them). If a service has several addresses, the first that accepts a connection is used until it fails.
- Setup and invite codes are 12 characters (about 59 bits), and each address gets 10 tries a minute.
- Public URL protection (a Cloudflare Access service token or a client certificate) is shared too, and only used for https addresses. The server checks the certificate opens when it's shared.
- Web UIs (opening an app's own page) still go straight to the service's address, so members need a route to it for that. Native screens work through the server.

API (all JSON; `X-Labrador-Token` on everything but the first three): `GET /api/info`, `POST /api/setup`, `POST /api/join`, `GET /api/me`, `DELETE /api/me`, `GET|PUT /api/services`, `GET|POST /api/invites`, `DELETE /api/invites/{id}`, `GET /api/members`, `PATCH|DELETE /api/members/{id}`, `POST /api/wake` (`{"mac", "broadcast", "port"}`: sends a Wake-on-LAN packet from the server's network; needs `--network host` in Docker), any method on `/proxy/{service}/{path}`.

## Tested

- `core/server`: Go tests for setup, invites, roles, removal, the relay (headers, query keys, form sign-in, encoded paths, address fallback) and rate limits.
- `app/test/contract` (Labrador server group): the real server binary in front of the real apps of the contract lab. An admin shares Sonarr, Jellyfin, Home Assistant, qBittorrent, SABnzbd and Docker; a member uses each through it without any key; a view-only member is refused a container restart; a removed member is locked out.
- `app/integration_test/server_test.dart`: the real Linux app claims a fresh server, shares the lab and makes an invite (the screenshots above).
- `app/test/integrations/lab_server_test.dart`: joining from Settings, shared services on Home and their screens through the server, sharing sends the right credentials.
