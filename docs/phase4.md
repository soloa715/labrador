# Phase 4: Labrador 1.0

Status: built, released as 1.0.0. Everything from the plan's Phase 4 row, in one pull request.

## What a user can do now

| | |
| --- | --- |
| **More download clients** | Transmission and NZBGet join qBittorrent and SABnzbd on the Downloads tab: speeds, pause and resume (all or one), remove with or without files, speed limit, history (NZBGet). |
| **22 more apps** | Shipped as files ([integrations.md](integrations.md)): Deluge, Vaultwarden, Nginx Proxy Manager, Gitea, Forgejo, TrueNAS, authentik, Authelia, Frigate, Gatus, Komga, Mealie, BookStack, Scrutiny, Node-RED, File Browser, Dockge, n8n, Open WebUI, Miniflux, Headscale and Pterodactyl. |
| **Community apps** | Settings > Integrations > Browse community apps lists apps other people described in [`community/`](../community). Add downloads the file, checks it and adds the app straight away; it loads on every start after that. |
| **Search** | Ctrl K (Cmd K on a Mac) or the sidebar's Search finds services, tabs and actions; arrows and Enter pick. Phones have a search button on Home. |
| **App lock** | Settings > Privacy and backup: fingerprint, face, Windows Hello or the device PIN when Labrador opens and after a minute in the background. Android, Windows and macOS (Linux has no system prompt to use). |
| **Export and import** | One file with this device's services, keys and Wake-on-LAN devices, encrypted with a passphrase you choose. Import on another device adds what's new. |
| **Home-screen widget** (Android) | "7 of 8 up", which are down, and when it last checked. Tap opens Labrador. |
| **Tray icon** (desktops) | The same status in the tray or menu bar, with Open, Check now and Quit. |
| **Stores** | Files and steps for IzzyOnDroid, F-Droid, Flathub, winget and Homebrew: [stores.md](stores.md). |

## How it's built

| Piece | Notes |
| --- | --- |
| Transmission (`lib/integrations/transmission`) | JSON-RPC at `/transmission/rpc`, basic auth when set. A 409 hands over `X-Transmission-Session-Id`, kept in the API's session and sent from then on; the first call of a refresh goes alone so a new session shakes hands once. Limits are kB/s (1000 bytes). |
| NZBGet (`lib/integrations/nzbget`) | JSON-RPC at `/jsonrpc` with basic auth. `editqueue` GroupPause/GroupResume/GroupDelete/GroupFinalDelete; `rate` in KiB/s, 0 = unlimited. |
| Community catalogue (`lib/community`, `community/`) | `community/index.json` is generated from the files by `test/community/community_test.dart` (`UPDATE_COMMUNITY_INDEX=1`), which also checks every file parses and clashes with nothing shipped. The app fetches from raw.githubusercontent.com, parses before saving, and refuses a file whose id doesn't match its entry. |
| Search (`lib/ui/palette.dart`) | `CallbackShortcuts` on the shell, with a `Focus` that holds focus when nothing else does. Ranking: name starts, then word starts, then substrings, then letters in order. |
| App lock (`lib/security/lock.dart`) | `local_auth` 3. `MainActivity` is now a `FlutterFragmentActivity` and the launch theme AppCompat, as the plugin needs. The app stays mounted under the lock screen but is hidden from sight and screen readers. Turning the lock on asks first, so nobody locks themselves out. |
| Export (`lib/security/backup.dart`) | Same crypto as sync: PBKDF2-HMAC-SHA256 300,000 rounds with a random salt stored in the file, AES-256-GCM. `file_picker` saves and opens. |
| Widget and tray (`lib/platform`) | One `labStatusProvider` from the health checks feeds both. Android: `home_widget` plus `LabStatusWidget.kt` (RemoteViews). Desktops: `tray_manager` 0.9 (on nativeapi, built from source by a build hook; skipped on Android). Linux needs `libx11-dev libxi-dev` to build; the tray is a StatusNotifierItem, which GNOME shows with the AppIndicator extension. |
| Accessibility | `test/ui/accessibility_test.dart` runs Flutter's tap-target (48 px), label and contrast guidelines on every tab, phone and desktop. Fixes: service tiles announce name and state, the connection chip and sidebar rows are 48 high, text fields at least 48. |
| Localisation | `flutter gen-l10n` (`app/l10n.yaml`, `lib/l10n/app_en.arb`, class `L`); navigation, search and lock strings go through it. English only for now; the same test lays every tab out right to left and expects no overflow. |
| Store-managed copies | `--dart-define=LABRADOR_STORE=<name>` or Flatpak's `FLATPAK_ID` turns the self-updater off and Settings says which store updates it. |
| Releases | Also attach `labrador-linux-x86_64.tar.gz` (for Flathub) and `labrador-store-files.zip` (filled-in manifests). |

## Choices and limits

- **Transmission and NZBGet use POST for reading.** On a shared server, viewers can only send GET (and, since 1.1, GraphQL queries and Komodo's reads), so they don't see those two; members and admins do.
- **Deluge is status-only.** Its web API does everything, sign-in included, as JSON-RPC calls to one path, which the server's relay can't sign in to on members' behalf.
- **Community files are reviewed in pull requests.** They can only describe HTTP calls to the service you point them at; they can't run code.
- **The widget updates while Labrador runs** (it checks every 30 seconds while open) and shows when it last checked. A background refresh would need Labrador to keep running on the phone.
- **Translations:** the strings are ready for them, but none are shipped yet. Contributions go in `app/lib/l10n/app_<lang>.arb`.
- **Google Play** costs US$25 and needs a 14-day closed test with 12 testers; not done ([stores.md](stores.md)).

## Tests

- `test/integrations/phase4_downloads_test.dart`: Transmission's session handshake, list, stop, limit; NZBGet's queue, history, pause and rate.
- `test/community/community_test.dart`, `test/ui/palette_test.dart`, `test/security/lock_backup_test.dart`, `test/platform/status_test.dart`, `test/ui/accessibility_test.dart`.
- Not automated: the biometric prompt itself, the Android widget on a launcher, and tray icons on real desktops (CI builds all of them).
