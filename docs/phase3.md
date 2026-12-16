# Phase 3: notifications, Docker through the server, encrypted sync

Status: built. The plan had a separate `labrador-agent` for this phase. The Labrador server ([server.md](server.md)) already runs 24/7 at home, holds the keys and reaches every service, so it took the agent's job instead of adding a second container ([ADR 0006](adr/0006-server-is-the-agent.md)). Everything below needs a Labrador server; the app works without one, as before.

## What a user can do now

| | |
| --- | --- |
| **Notifications** | A service went down or came back, Sonarr, Radarr or Lidarr imported something new, qBittorrent or SABnzbd finished (or SABnzbd failed) a download. In the app on every platform while it's open; on Android also while it's closed, through UnifiedPush (ntfy and friends, no Google), encrypted for the phone. Each device picks the kinds it wants. Settings lists recent ones and sends a test. |
| **Household targets** | Admins add an ntfy topic, a Gotify app or a JSON webhook (Home Assistant automations, scripts) that gets everything, or the kinds they pick. |
| **Docker on the server's machine** | Mount the socket into the server and everyone gets "Docker on Home": containers, logs, stats, start, stop, restart. Only those calls get through; creating containers, `exec`, pulling images and the like are refused. |
| **Sync between your own devices** | One passphrase on each device: services you added yourself, their keys and your Wake-on-LAN devices appear everywhere. The server keeps only a sealed copy it can't open. |

## How it's built

| Piece | Notes |
| --- | --- |
| Watcher (`core/server/watch.go`) | Every minute (`LABRADOR_WATCH`), up to four services at a time, through the server's own relay as an internal admin, so it signs in exactly like members' requests (qBittorrent's session included). Health path from the catalogue; down after two misses. Imports from the arrs' `history` (eventType 3, Lidarr 8), completed torrents, SABnzbd history. The first poll of each source is a baseline. |
| Feed | The last 200 events in memory. `GET /api/events?after=&wait=` long-polls (up to 55 s); an app that's ahead of a restarted server gets everything at once. |
| Delivery (`watch.go`, `webpush.go`) | UnifiedPush endpoints per device (`PUT /api/push`), encrypted with RFC 8291 when the device gives its keys (UnifiedPush 3 apps do); 404/410 forgets the endpoint. ntfy (title, tags, high priority for down and failed), Gotify (`/message`, priority 8 or 5), webhook (`{"event", "text"}`). |
| Docker (`core/server/docker.go`) | `LABRADOR_DOCKER` (default `/var/run/docker.sock` when it's a socket). A built-in service `labrador-docker` with integration `docker`, so the app's Docker screens work unchanged. Allowlist on the path without its API version; `follow` dropped from logs, `stream=false` forced on stats, only `t` kept on stop/restart; no request body passes. |
| Sync storage (`core/server/sync.go`) | `sync/<id>.json` next to the state file, 2 MB each, 500 at most. `base` makes a write fail with 409 if another device wrote since. |
| App: events (`lib/state/events.dart`) | Long-polls while a server is joined; restarts on join, switch or leave. Shows `flutter_local_notifications` for wanted kinds; the notification id is the event id, so the same event from push and feed shows once. |
| App: push (`lib/notify/push.dart`) | `unifiedpush_android` directly (not the `unifiedpush` package, which pulls a Linux implementation with a heavy native crypto build). Android starts `main` with `--unifiedpush-bg` for a message while closed: `main.dart` then only shows it, if this device's settings still want that kind. |
| App: sync (`lib/sync/sync.dart`, `lib/state/sync.dart`) | PBKDF2-HMAC-SHA256 (300,000 rounds, in an isolate; about 2 s on a laptop) over the passphrase and the server's salt gives the AES-256-GCM key; the blob id is SHA-256 of the key, so neither leaves the device. Merge adds what's new on either side; same-id items keep the local copy; keys are written for new services, or where this device has none. |

## Choices and limits

- **The server is the agent.** One container instead of two, and it already had the credentials and the network position. A household without a Labrador server keeps everything from Phases 1 and 2.
- **No FCM or APNs relay.** UnifiedPush covers Android without Google, and a hosted relay would be a Labrador cloud (ADR 0004). iOS isn't a target.
- **Push needs a distributor app** (ntfy is the usual one). Without one, Android gets notifications while Labrador is open, like the desktops.
- **ntfy, Gotify and webhooks carry plain text**, as those tools always do; only device push is end-to-end encrypted.
- **Sync doesn't propagate deletions** and doesn't sync the tailnet identity, WireGuard config or server membership; each device joins those itself.
- The watcher's state (what it has seen) is in memory: after a server restart the first check is a new baseline, so nothing is replayed, and something that finished during the restart isn't announced.

## Tests

- Go (`core/server`): `watch_test.go`, `docker_test.go`, `sync_test.go` (also decrypts a push the way a phone does). `go test -race`.
- App (`app/test/notify`): feed following and filtering, push registration, Settings card and notifier editor, two-device sync and its merge rules.
- Not automated: a real ntfy distributor on a real phone (UnifiedPush needs a second app installed), and Windows and macOS system notifications, which CI builds but can't look at.
