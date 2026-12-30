# Adding an app with a file

Labrador has hand-built screens for the most popular self-hosted apps. For everything else, anyone can describe an app in one small JSON file: how to find it, how it signs in, which numbers to show and which buttons to offer. No Dart, no rebuild.

Files are read from two places when the app starts:

- `app/assets/integrations/*.json`, shipped with Labrador. Send a pull request to add one for everybody.
- The `integrations` folder in Labrador's app-support folder on your device, for your own apps:
  - Linux: `~/.local/share/io.github.soloa715.labrador/integrations/`
  - Windows: `%APPDATA%\io.github.soloa715\labrador\integrations\`
  - macOS: `~/Library/Application Support/io.github.soloa715.labrador/integrations/`
  - Android has no folder people can reach, so only shipped files load there.

A file whose `id` matches a built-in app is ignored, so a file can't replace a hand-built screen. A broken file is skipped and the reason is logged; the rest still load.

The Labrador server embeds the shipped files too, so members of a shared lab get them with the keys kept on the server.

## Example

```json
{
  "id": "tautulli",
  "name": "Tautulli",
  "category": "media",
  "ports": [8181],
  "fingerprints": [{"title": "Tautulli"}],
  "health": "/status",
  "auth": {
    "type": "query",
    "query": "apikey",
    "hint": "Settings > Web Interface > API (turn on Enable API)."
  },
  "stats": [
    {"label": "Streams", "path": "/api/v2?cmd=get_activity", "field": "response.data.stream_count"},
    {"label": "Bandwidth (kbps)", "path": "/api/v2?cmd=get_activity", "field": "response.data.total_bandwidth"}
  ],
  "actions": [
    {"label": "Back up the database", "method": "GET", "path": "/api/v2?cmd=backup_db"}
  ]
}
```

## Fields

| Field | Required | Meaning |
| --- | --- | --- |
| `id` | yes | Lower-case letters, digits and `-`. |
| `name` | yes | What people see. |
| `category` | no | One of `smartHome`, `media`, `mediaAutomation`, `downloads`, `photos`, `files`, `containers`, `hypervisor`, `network`, `monitoring`, `other` (default). |
| `ports` | no | Usual ports, tried during discovery. |
| `https` | no | `true` if the app normally serves https. |
| `fingerprints` | no | How discovery recognises the app. `{"title": "Tautulli"}` matches the page title; `{"path": "/x", "contains": "text", "in": "body"}` matches a body (or `headers`, `title`). |
| `health` | no | Path that answers 200 when the app is up. Default `/`. |
| `version` | no | `{"path": "/api/info", "field": "version", "needsAuth": false}`. |
| `auth` | no | See below. Default no sign-in. |
| `stats` | no | Numbers shown on the app's screen and on Home. |
| `actions` | no | Buttons. |
| `web` | no | Path of the web UI (default `/`), or `false` if there is none. |

### `auth`

| `type` | Sends |
| --- | --- |
| `none` | Nothing. |
| `apiKeyHeader` | `X-Api-Key: <key>`. |
| `bearer` | `Authorization: Bearer <key>`. |
| `header` | `<header>: <prefix><key>`, for example `"header": "Authorization", "prefix": "Token "`. |
| `query` | `?<query>=<key>` on every request (`query` defaults to `apikey`). |
| `basic` | HTTP basic auth; set `usernameLabel` to ask for a user name. |

`label` names the secret in the form (default "API key") and `hint` tells people where to find it.

### `stats`

Each stat is `{"label", "path", "field", "format"}`. Requests to the same `path` are made once.

- `field` is a dotted path into the JSON answer: `response.data.stream_count`, `0.percent` for the first item of a list, `items.length` to count a list (or an object's keys), `unread.sum` to add up its numbers. Leave it empty to use the whole answer (for an API that returns a bare number or string).
- `format` is `number` (default, `12.4k` style), `bytes`, `percent` (a 0 to 1 fraction), `percent100` (already 0 to 100), `seconds` (a duration) or `text`.

### `actions`

Each action is `{"label", "method", "path", "body", "confirm"}`. `method` is `GET`, `POST` (default), `PUT`, `PATCH` or `DELETE`; `body` is sent as JSON. With `confirm` set, Labrador asks that question before running it. Use it for anything that interrupts people.

An app with actions is level 3 (it can change things); without, level 2 (read only). On a shared server, viewers can only send `GET` requests, so give actions that change things another method.

## Shipped files

Pterodactyl moved from a file to a built-in screen in 1.1.

- [Glances](../app/assets/integrations/glances.json) 4: CPU, memory, swap, disk and uptime.
- [Paperless-ngx](../app/assets/integrations/paperless-ngx.json): documents, inbox, tags, correspondents.
- [Tautulli](../app/assets/integrations/tautulli.json): streams, transcodes, bandwidth, database backup.
- [Syncthing](../app/assets/integrations/syncthing.json): devices, folders, uptime, rescan everything.
- [Ollama](../app/assets/integrations/ollama.json): models installed and loaded.
- [Netdata](../app/assets/integrations/netdata.json): critical alerts, warnings, hosts.
- [Traefik](../app/assets/integrations/traefik.json): routers and services, with errors (needs its API enabled).
- [Prometheus](../app/assets/integrations/prometheus.json): active targets and firing alerts.
- [Grafana](../app/assets/integrations/grafana.json): dashboards and database health.
- [linkding](../app/assets/integrations/linkding.json): bookmarks, archived, tags.
- [changedetection.io](../app/assets/integrations/changedetection.json): watches, ones with errors, check everything now.
- Added for 1.0: Gitea and Forgejo (new notifications), TrueNAS (uptime, memory, alerts), authentik (users, applications), Frigate (cameras, uptime), Gatus (endpoints), Komga (libraries, series, books), Mealie (recipes), BookStack (books, pages), Scrutiny (drives), Miniflux (unread, feeds), Headscale (nodes, users), and status with web UI for Deluge, Vaultwarden, Nginx Proxy Manager, Authelia, Node-RED, File Browser, Dockge, n8n and Open WebUI.
- Media: [Kavita](../app/assets/integrations/kavita.json) (series, volumes, files, size), [Calibre-Web](../app/assets/integrations/calibre-web.json) (books, authors, series, categories), [Tdarr](../app/assets/integrations/tdarr.json) (nodes), and status for [FlareSolverr](../app/assets/integrations/flaresolverr.json).
- Network: [Technitium DNS](../app/assets/integrations/technitium.json) (queries, blocked, clients, pause blocking), [CrowdSec](../app/assets/integrations/crowdsec.json) (local bans), [WG-Easy](../app/assets/integrations/wg-easy.json) (clients).
- Monitoring: [Healthchecks](../app/assets/integrations/healthchecks.json) (checks), [Speedtest Tracker](../app/assets/integrations/speedtest-tracker.json) (download, upload, ping, run a test).
- Containers and code: [Coolify](../app/assets/integrations/coolify.json) (resources, servers, projects, deploying now), [Cup](../app/assets/integrations/cup.json) (image updates), [GitLab](../app/assets/integrations/gitlab.json) (open issues, to-dos, merge requests), and status with web UI for [Dozzle](../app/assets/integrations/dozzle.json).
- Notifications: [ntfy](../app/assets/integrations/ntfy.json) (messages sent), [Gotify](../app/assets/integrations/gotify.json) (messages, applications, clients).
- Tasks and bookmarks: [Vikunja](../app/assets/integrations/vikunja.json) (open and overdue tasks), [Karakeep](../app/assets/integrations/karakeep.json) (bookmarks, favorites, lists, tags), [Linkwarden](../app/assets/integrations/linkwarden.json) (collections, tags, pinned).
- Home and money: [Firefly III](../app/assets/integrations/firefly.json) (transactions, accounts, subscriptions, budgets), [Grocy](../app/assets/integrations/grocy.json) (expired, due soon, running low, tasks), [Tandoor Recipes](../app/assets/integrations/tandoor.json) (recipes, foods, keywords), [Homebox](../app/assets/integrations/homebox.json) (items, locations, value, warranties), and status with web UI for [Actual Budget](../app/assets/integrations/actual.json).
- Smart home: [ESPHome](../app/assets/integrations/esphome.json) (devices, new devices), and status with web UI for [Zigbee2MQTT](../app/assets/integrations/zigbee2mqtt.json) and [Homebridge](../app/assets/integrations/homebridge.json).

A file with no `stats` is fine when discovery can find the app (`fingerprints`): it still shows up or down and opens the web UI.

## Community files

Files people share for everyone live in [`community/`](../community) and are added from the app (Settings > Integrations > Browse community apps). See [community/README.md](../community/README.md).

`app/test/integrations/declared_test.dart` checks every shipped file loads. Add a recorded answer from the real app in `app/test/integrations/recorded/` when you add one with stats.
