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

The image runs as a non-root user (uid 65532), and a new named volume such as `labrador-server` is ready for it. For a bind mount (`-v /srv/labrador:/data`), make the directory writable for that user first: `sudo chown 65532:65532 /srv/labrador`, or run the container as the directory's owner with `--user <uid>:<gid>`. If it can't write, the server says which directory and uid, and how to fix it, then stops.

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
| How often to check services for notifications (`0`: never) | `-watch` | `LABRADOR_WATCH` | `1m` |
| Docker socket to share as "Docker on <name>" (empty: none) | `-docker` | `LABRADOR_DOCKER` | `/var/run/docker.sock`, if mounted |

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

### Locked out?

If every admin device was removed or lost, make a new admin invite (or token) on the machine itself. Nothing else changes: members, invites and shared services stay.

```sh
docker exec labrador-server /labrador-server invite -role admin       # prints a one-use code, valid 24 hours
docker exec labrador-server /labrador-server token -name "My laptop"  # prints an admin token once
```

Without Docker: `labrador-server invite -data <dir>`. Options: `-role admin|member|viewer`, `-uses N`, `-hours N` (at most 720), `-note TEXT`. They read the data directory directly, need no network or token, and work whether the server is running or not: a running server picks the change up at the next sign-in, a stopped one when it starts. As with invites from the app, only a hash of the code or token is stored.

## AI agents (MCP)

The server is also an [MCP](https://modelcontextprotocol.io) server, so Claude or any other MCP client can run the homelab: check what's downloading, add a show, restart a container, toggle a light, invite someone. It is at `/mcp` on the server's address (Streamable HTTP).

1. Give the agent its own member: make an invite in the app (pick **View only** for an agent that should only look), then exchange the code for a token: `curl -s -X POST http://<server>:8470/api/join -H 'Content-Type: application/json' -d '{"code":"<code>","device":"Claude"}'`. Or on the server: `labrador-server token -name Claude` (admin).
2. Add the server to the agent with the token as a bearer header. Claude Code: `claude mcp add --transport http labrador http://<server>:8470/mcp --header "Authorization: Bearer <token>"`. Other clients: URL `http://<server>:8470/mcp`, header `Authorization: Bearer <token>` (or `X-Labrador-Token: <token>`).

| Tool | What it does |
| --- | --- |
| `list_services` | The shared apps with their ids and integrations. |
| `call_service` | Any request to an app's own API (`service`, `method`, `path`, `query`, `body`). The server adds the app's key, so the agent never sees it. |
| `labrador_api` | The server's own API under `/api/` (members, invites, notifications, shared services). |
| `wake_device` | Wake-on-LAN from the home network. |

Every tool goes through the same checks as the app, so the agent can do exactly what its role allows: a view-only agent can read but not change anything, and only an admin agent can manage the server. Remove the agent's device under **Settings, Labrador server, Members** to cut it off at once. Use HTTPS (or the tailnet) when the agent isn't on the same machine, because the token travels in a header.

## Notifications

The server checks every shared service once a minute and tells the household when:

- a service **goes down** (two missed checks in a row, so a restart doesn't page anyone) and when it's **back**,
- **Sonarr, Radarr or Lidarr imported** a new episode, movie or album ("Severance S02E03 is ready"),
- **qBittorrent or SABnzbd finished** a download, or SABnzbd **failed** one.

Where the notifications show:

- **In the app, while it's open** (every platform). Settings, Notifications picks which kinds this device shows and lists recent ones.
- **On Android while Labrador is closed**, through [UnifiedPush](https://unifiedpush.org): install a distributor app such as [ntfy](https://ntfy.sh) and tap **Turn on** under Notifications. No Google account or Firebase involved. Messages are encrypted for the phone (Web Push, RFC 8291), so the push service only relays ciphertext. The ntfy app can use ntfy.sh or your own ntfy server.
- **Anywhere else, for everyone**: an admin adds targets under Settings, Notifications, **ntfy, Gotify and webhooks**: an ntfy topic (`https://ntfy.sh/my-lab`, with an optional access token), a Gotify app token, or any webhook that takes JSON (`{"event": {...}, "text": "Sonarr is down"}`), each with the kinds it wants. These carry the text in the clear, like any ntfy or Gotify message.

**Send a test** in the app checks the whole path. The first check after the server starts only notes what's already there, so a restart doesn't replay old imports.

## Docker on this server

Mount the Docker socket into the server and its containers show up for everyone as **Docker on Home**, with the same container list, logs, start, stop and restart as any Docker service:

```sh
docker run -d --name labrador-server --restart unless-stopped \
  -p 8470:8470 -v labrador-server:/data \
  -v /var/run/docker.sock:/var/run/docker.sock \
  --group-add $(stat -c %g /var/run/docker.sock) \
  ghcr.io/soloa715/labrador-server:latest
```

(`--group-add` lets the server's unprivileged user open the socket.) The socket itself is never exposed. The server passes on only these calls and refuses everything else, so nobody can create containers, `exec` into one, pull images or touch volumes through it:

- reads: `/_ping`, `/version`, `/info`, `/system/df`, `/containers/json`, `/containers/{id}/json|logs|stats|top`, `/images/json`, `/networks`, `/volumes`;
- `POST /containers/{id}/start|stop|restart` (not for view-only members).

Logs come as a snapshot (`follow` is dropped) and stats as one reading. You can still share a Docker on another machine through a socket proxy as before.

## Sync between your own devices

Settings, **Sync between your devices**: choose a passphrase, use the same one on your phone and your computer, and the services you added yourself (with their keys), and your Wake-on-LAN devices, appear on each. **Sync now** brings both sides up to date.

- The app turns the passphrase and a random value from the server into a key (PBKDF2-HMAC-SHA256, 300,000 rounds) and seals the setup with AES-256-GCM. The server keeps the sealed copy under an id derived from that key: it never sees the passphrase, the key or what's inside. Nobody can recover a forgotten passphrase.
- Anything new on either device is added to the other. A service both have keeps this device's version, and removing one doesn't remove it elsewhere. Services the server shares aren't synced (everyone gets them anyway).
- Stopping sync on a device keeps everything there.

## Roles

| | Admin | Member | View only |
| --- | --- | --- | --- |
| See every shared service, live numbers, queues, logs | ✓ | ✓ | ✓ |
| Pause downloads, add shows, restart containers, toggle lights | ✓ | ✓ | |
| Wake a sleeping PC or server (Wake-on-LAN) | ✓ | ✓ | |
| Notifications on their own devices, encrypted sync of their own setup | ✓ | ✓ | ✓ |
| ntfy, Gotify and webhook targets for everyone | ✓ | | |
| Share services, invite, manage members | ✓ | | |

View-only members can send only reads (GET and HEAD) through the server, plus sign-in requests to apps that need them (qBittorrent) and POSTs that can only read: GraphQL queries (Scryer, Unraid) and Komodo's `/read/` calls. A GraphQL document with a mutation in it is refused.

## How it works and what it keeps

- One JSON file in the data directory, readable only by the server's user: members (device name, role, a SHA-256 hash of their token), invites (hash of the code, role, expiry, uses left), the shared services and their credentials, devices' push addresses and the notification targets. Back it up like any other secret; anyone with the file has your keys. Synced setups are separate, sealed files in `sync/`.
- Credentials are worked out by the admin's app, which knows each app's sign-in scheme: a header (`X-Api-Key`, `Authorization: Bearer`, Jellyfin's `MediaBrowser`, Proxmox's `PVEAPIToken`), a query parameter (SABnzbd's `apikey`), or a sign-in form the server fills in (qBittorrent). So the server needs no code per app, and new integrations work with it unchanged.
- `/proxy/<service>/<path>` relays a request: it drops the device token, adds the credentials, and rewrites `Origin`/`Referer` to the app's own address (qBittorrent checks them). If a service has several addresses, the first that accepts a connection is used until it fails.
- Setup and invite codes are 12 characters (about 59 bits), and each address gets 10 tries a minute.
- Public URL protection (a Cloudflare Access service token or a client certificate) is shared too, and only used for https addresses. The server checks the certificate opens when it's shared.
- Web UIs (opening an app's own page) go through the server too: the app's built-in forwarder serves `/proxy/<service>` on a loopback port and adds the device token to every request, which a web view can't send itself. View-only members can look at a web UI but not change anything in it.

API (all JSON; `X-Labrador-Token` on everything but the first three): `GET /api/info`, `POST /api/setup`, `POST /api/join`, `GET /api/me`, `DELETE /api/me`, `GET|PUT /api/services` (`PUT` replaces the whole list), `PUT|DELETE /api/services/{id}` (`PUT` takes `{"service", "credentials"}` and adds or updates one app; credentials left out are kept), `GET|POST /api/invites`, `DELETE /api/invites/{id}`, `GET /api/members`, `PATCH|DELETE /api/members/{id}`, `POST /api/wake` (`{"mac", "broadcast", "port"}`: sends a Wake-on-LAN packet from the server's network; needs `--network host` in Docker), `GET /api/events?after=<id>&wait=<seconds>` (recent events; with `wait`, held until one arrives, 55 s at most), `PUT /api/push` (`{"url", "kinds", "p256dh", "auth"}`: this device's UnifiedPush endpoint and Web Push keys) and `DELETE /api/push?url=`, `GET|PUT /api/notifiers` (admins), `POST /api/notify/test`, `GET /api/sync` (the salt), `GET|PUT|DELETE /api/sync/{id}` (`{"data", "base"}`; 409 when another device synced since `base`), any method on `/proxy/{service}/{path}`, where `labrador-docker` is the server's own Docker, and `/mcp` for AI agents (`Authorization: Bearer <token>` also works there).

## Tested

- `core/server`: the MCP tools through the official Go SDK client (roles kept, keys never returned, sign-in routes refused), offline invites and tokens (running and stopped server, role, expiry, no plain-text codes), per-service add, update and delete. `tools/server-image-test.sh` in CI: the image starts on a brand-new volume, `docker exec … invite` and `token` work, `/mcp` answers, and a root-owned bind mount prints the fix.

- `core/server`: Go tests for setup, invites, roles, removal, the relay (headers, query keys, form sign-in, encoded paths, address fallback) and rate limits; the watcher against fake Sonarr, qBittorrent and SABnzbd (first check as a baseline, then new imports and downloads; down after two misses, then back), the long-polled feed, push (decrypted as a phone would), ntfy, Gotify and webhook formats; the Docker allowlist on a real unix socket; sync storage and its conflict check.
- `app/test/notify`: the app following the feed (only new events, only wanted kinds), registering a push endpoint with its keys, the Settings card and the notifier editor; sync between two devices (keys travel, local edits win, wrong passphrases don't open), turned off and deleted.
- `app/test/contract` (Labrador server group): the real server binary in front of the real apps of the contract lab. An admin shares Sonarr, Jellyfin, Home Assistant, qBittorrent, SABnzbd and Docker; a member uses each through it without any key; a view-only member is refused a container restart; a removed member is locked out.
- `app/integration_test/server_test.dart`: the real Linux app claims a fresh server, shares the lab and makes an invite (the screenshots above).
- `app/test/integrations/lab_server_test.dart`: joining from Settings, shared services on Home and their screens through the server, sharing sends the right credentials.
