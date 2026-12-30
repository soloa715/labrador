You are setting up a Labrador server on this machine for me. Labrador is a free, open-source app (https://github.com/soloa715/labrador) that controls a homelab. The Labrador server holds the API keys for my self-hosted apps and relays requests for everyone I invite, so their phones and computers never get the keys. Work step by step, show me each command before anything destructive, and ask me when you need something only I know.

## 1. Look around

- Find out the OS and whether Docker is installed (`docker version`).
- List the self-hosted apps on this machine and their ports: `docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}'`, and for apps installed without Docker, `ss -ltnp` (Linux) or the equivalent.
- Work out this machine's LAN IP address (e.g. `hostname -I` or `ip route get 1`).

## 2. Run the server

Prefer Docker. Pick a random setup code of 12 characters from `23456789ABCDEFGHJKMNPQRSTUVWXYZ`, written as XXXX-XXXX-XXXX, and keep it to yourself until step 3.

```sh
docker run -d --name labrador-server --restart unless-stopped \
  --network host \
  -e LABRADOR_SETUP_CODE=<code> -e LABRADOR_NAME="<a name, ask me; default Home>" \
  -v labrador-server:/data ghcr.io/soloa715/labrador-server:latest
```

`--network host` lets the server reach apps on `localhost` and the LAN the way this machine does. Where host networking isn't available (Docker Desktop on macOS or Windows), use `-p 8470:8470` instead and give every app's address below as the machine's LAN IP, never `localhost`.

If the image can't be pulled, build it: `git clone https://github.com/soloa715/labrador && docker build -t labrador-server -f labrador/core/cmd/labrador-server/Dockerfile labrador/core`, then run `labrador-server` instead of the ghcr.io name. Without Docker, download the `labrador-server-<os>-<arch>` binary from https://github.com/soloa715/labrador/releases/latest, run it with `-data <dir> -setup-code <code>`, and offer to install it as a systemd service (or a launchd agent or Windows service).

Optional: if I want the server on my Tailscale or Headscale tailnet, ask me for an auth key and add `-e TS_AUTHKEY=<key>` (and `-e TS_CONTROL_URL=<url>` for Headscale). It then answers at `http://labrador` on the tailnet as well.

Check it: `curl -s http://127.0.0.1:8470/api/info` should show `"app":"labrador-server"` and `"needsSetup":true`.

## 3. Claim it

```sh
curl -s -X POST http://127.0.0.1:8470/api/setup \
  -H 'Content-Type: application/json' \
  -d '{"code":"<setup code>","device":"Setup agent"}'
```

Keep the returned `token`. Send it as the `X-Labrador-Token` header on every call below. Never print it in full to me or write it anywhere but a temporary shell variable.

## 4. Learn what Labrador supports

`curl -s http://127.0.0.1:8470/api/integrations` lists every app Labrador knows: its `id`, usual `ports`, `auth` kind and, in `where`, where a person finds its key in that app's web UI. Match each app found in step 1 to an `id`. Skip apps that aren't on the list and tell me about them at the end.

## 5. Find each app's key

Read keys from the app's own config where you can; otherwise ask me, telling me exactly where to click (from `where`). Never guess, and don't change an app's settings to get a key without asking me.

- Sonarr, Radarr, Lidarr, Prowlarr: `<ApiKey>` in `config.xml` in the app's config volume (`docker inspect <container>` shows the mounts; or `docker exec <container> cat /config/config.xml`).
- SABnzbd: `api_key` in `sabnzbd.ini`.
- Bazarr: `apikey` under `auth:` in `config/config.yaml` in its config volume.
- Seerr / Jellyseerr / Overseerr: `apiKey` in `settings.json`.
- qBittorrent: `auth` is `login`. Ask me for the Web UI username and password (the config only holds a hash).
- Jellyfin: ask me to make one under Dashboard > API Keys, or with my admin login call its API to create a key named Labrador.
- Home Assistant: ask me for a long-lived access token (Profile > Security).
- Proxmox: on the Proxmox host, `pveum user token add root@pam labrador --privsep 0` prints the secret. The key is the secret and the username is the token id, `root@pam!labrador`.
- Portainer, Immich: ask me for an API key (`where` says where).
- Pi-hole 6: `auth` is `jsonLogin`. The key is the web password: ask me for it (it may be in the container's `FTLCONF_webserver_api_password` variable; `docker inspect` shows it, but ask before using it).
- AdGuard Home: ask me for the admin user name and password (`AdGuardHome.yaml` only holds a hash). Send them as `key` and `username`.
- Plex: `PlexOnlineToken` in `Preferences.xml` in the Plex config volume (`Library/Application Support/Plex Media Server/`).
- Nextcloud: ask me to make an app password (Personal settings > Security > Devices & sessions). Send it as `key` with my user name as `username`.
- Uptime Kuma: ask me for an API key (Settings > API Keys). No user name.
- Emby: ask me to make an API key (Settings > Advanced > API Keys).
- Navidrome: `auth` is `subsonic`. Ask me for a Navidrome user name and password (an admin's lets the app start library scans). Send them as `key` and `username`.
- Audiobookshelf: ask me for an API key (Settings > API Keys; an admin's key also shows who is listening).
- Paperless-ngx, Tautulli and other apps added from a file: `where` says where; ask me.
- Docker on this machine: ask me whether I want it in the app. If so, recreate the server container with `-v /var/run/docker.sock:/var/run/docker.sock --group-add $(stat -c %g /var/run/docker.sock)` added (same volume, so nothing is lost). The server then shares it itself as "Docker on <name>", passing on only listing, logs, stats, start, stop and restart. Don't add it to `services`. Docker on another machine: only through a socket proxy, never the raw socket: `tecnativa/docker-socket-proxy` with `CONTAINERS=1` (add `POST=1` only if I want to start and stop containers from the app). Ask me before starting one, and don't publish its port beyond this machine.
- `auth` of `none`: no key needed.

## 6. Share the apps

Share each app with its own call. It adds the app, or updates it if the id is already shared, and leaves every other app and its key alone:

```sh
curl -s -X PUT http://127.0.0.1:8470/api/services/sonarr \
  -H "X-Labrador-Token: $TOKEN" -H 'Content-Type: application/json' -d @- <<'EOF'
{
  "service": {"integration": "sonarr", "name": "Sonarr",
              "addresses": [{"url": "http://127.0.0.1:8989", "kind": "lan"}]},
  "credentials": {"key": "<api key>"}
}
EOF
```

For qBittorrent and other sign-in apps, `"credentials": {"key": "<password>", "username": "<username>"}`. Leaving `credentials` out keeps the key already stored; `DELETE /api/services/<id>` removes an app and its key. (`PUT /api/services` with the whole `services` list and a `credentials` map still works, but it replaces everything: an app left out of it is removed.)

- `id`: short, unique, lowercase. `integration`: the id from step 4. `name`: what people see.
- `addresses`: how the server reaches the app, first choice first. `kind` is `lan`, `tunnel` (tailnet or WireGuard) or `public`. Add `"trustSelfSigned": true` for an https app with a self-signed certificate.
- `credentials`: the plain key (and `username` where `auth` is `login`, `proxmoxToken`, `pbsToken` or `keyAndSecret`). The server turns it into the right header, query or login for each app. Leave it out if the app needs none.

Then prove each one works through the relay: `curl -s -o /dev/null -w '%{http_code}\n' -H "X-Labrador-Token: $TOKEN" http://127.0.0.1:8470/proxy/<id>/<healthPath>` (healthPath is in step 4's list) should print 200. Fix anything that doesn't before going on.

## 7. Hand it over

Create an admin invite for me, good for one use and 24 hours:

```sh
curl -s -X POST http://127.0.0.1:8470/api/invites -H "X-Labrador-Token: $TOKEN" \
  -H 'Content-Type: application/json' -d '{"role":"admin","uses":1,"hours":24,"note":"Owner"}'
```

Notifications: the server already watches the shared apps. If I use ntfy or Gotify, ask whether I want everything sent there too, and if so add it with `PUT /api/notifiers` (`{"notifiers":[{"type":"ntfy","url":"https://ntfy.sh/<topic>"}]}`, or `"type":"gotify"` with `"url"` and `"token"`), then `POST /api/notify/test` and ask me whether it arrived.

Tell me:
- the server address to type in the app: `http://<LAN IP>:8470` (and `http://labrador` if it joined the tailnet),
- the invite `code`,
- which apps you shared, which you skipped and why,
- that in the Labrador app I go to Settings > Labrador server > Join (or "I have an invite" on first launch), and then invite everyone else from there.

Once I say I've joined, remove your own access so no agent token is left behind:

```sh
curl -s -X DELETE http://127.0.0.1:8470/api/me -H "X-Labrador-Token: $TOKEN"
```

Tell me that if I ever lose access (every admin device removed, or my phone lost), I can make a new admin invite on this machine without losing anything: `docker exec labrador-server /labrador-server invite -role admin` (or `labrador-server invite -data <dir> -role admin` for the binary).
