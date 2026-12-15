# Labrador app

Flutter app for Android, Windows, macOS and Linux.

Needs Flutter 3.50+ and Go on `PATH`: the `labrador_core` package builds the Go core for the target platform during `flutter build` / `flutter run`.

```sh
flutter run -d linux        # or windows, macos, an Android device
flutter test                # unit and widget tests
../tools/e2e-linux.sh       # end-to-end against a fake lab (real core, real tunnels)
../tools/contract/up.sh && flutter test test/contract   # integrations against the real apps (Docker)
dart run tool/gen_tokens.dart   # after changing design/system/tokens.json
```

## Layout

| Folder | What's there |
| --- | --- |
| `lib/design/` | The design system: `tokens.g.dart` (generated from `design/system/tokens.json`), dark and light themes, StatusPill, ServiceTile, TailnetChip, buttons |
| `lib/model/`, `lib/data/` | Services, addresses and settings; the config file and the keychain |
| `lib/integrations/` | The integration catalogue (ports, fingerprints, health and version endpoints per app), the `Integration` interface, the service API client, and one folder per native integration (`arr/`, `prowlarr/`, `jellyfin/`, `home_assistant/`) |
| `lib/net/` | The core backend, health checks, discovery |
| `lib/state/` | Riverpod providers that tie them together; `services.dart` gives each service its API and live data |
| `lib/ui/` | Onboarding, the adaptive shell, Home, Media, service screens, Network, Settings, web tabs |
| `lib/diagnostics/` | The Phase 0 bench, now under Settings > Diagnostics |

Linux runtime packages (Debian/Ubuntu): `libgtk-3-0 libsecret-1-0 libegl1 libgles2`, plus a Secret Service (GNOME Keyring or KWallet) for saving keys. Release builds are made on Ubuntu 22.04 so they also run on Debian 12. Fonts (Bricolage Grotesque, Inter, JetBrains Mono) are bundled under the SIL Open Font License.
