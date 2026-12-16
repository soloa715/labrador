# Releases and updates

## Making a release

1. Bump `version:` in `app/pubspec.yaml` (for example `0.2.0+200` to `0.3.0+300`; the release workflow recomputes the build number from the version, so the part after `+` only matters for local builds).
2. Merge to `main`.

[`.github/workflows/release.yml`](../.github/workflows/release.yml) then builds every platform and publishes GitHub release `v<version>` with notes made from the merged pull requests. If that release already exists, it does nothing, so other changes to `pubspec.yaml` are safe. It can also be started by hand from the Actions tab (Release, Run workflow).

| File | What it is |
| --- | --- |
| `labrador-android-arm64-v8a.apk` | Most Android phones. `armeabi-v7a` for old 32-bit phones, `x86_64` for emulators and Chromebooks. |
| `labrador-windows-x64.zip` | Unzip anywhere you can write to (not Program Files) and run `labrador.exe`. |
| `labrador-macos.zip` | Universal (Apple silicon and Intel). Unsigned: the first time, right-click the app and choose Open. |
| `labrador-linux-x64.tar.gz` | The `bundle` folder; run `bundle/labrador`. Built on Ubuntu 22.04, runs on Debian 12. |
| `labrador-server-<os>-<arch>` | The [Labrador server](server.md) for Linux (amd64, arm64, arm), macOS and Windows. |
| `SHA256SUMS` | Checksums. The app's updater refuses a download that doesn't match. |

The server image goes to `ghcr.io/soloa715/labrador-server:<version>` and `:latest` (amd64 and arm64). **After the first release**, open the package on GitHub (your profile, Packages, labrador-server, Package settings) and set its visibility to **Public**, or `docker pull` asks for a login.

## How the app updates itself

Release builds check `https://api.github.com/repos/soloa715/labrador/releases/latest` when they start and every 12 hours. When there's a newer version, Home shows a banner and **Settings, Updates** shows **Install**. Builds from a branch or CI (version `dev`) only check when you press **Check now**.

- **Android**: downloads the APK for the phone's CPU, checks it against `SHA256SUMS`, and opens Android's installer. The first time, Android asks to allow Labrador to install apps.
- **Windows and Linux**: download, check, quit, replace the files in the app's folder (a small PowerShell or shell script waits for the app to quit), and start the new version. Settings and keys are kept: they live outside the app's folder.
- **macOS**: the same, replacing `labrador.app` where it is. This is why the macOS build isn't sandboxed.
- When the app's folder isn't writable (a system package, Program Files) or there's no build for the device (Linux on ARM), the button opens the release page instead.

## Android signing (do this once)

Android only installs an update over an existing app when both are signed with the **same key**. Without the secrets below, each release is signed with a throwaway debug key, the workflow prints a warning, and every update needs an uninstall first (which loses the app's settings).

1. Make a key, once, and keep the file and passwords somewhere safe (a password manager). Losing it means users must reinstall.

   ```sh
   keytool -genkeypair -v -keystore labrador.jks -alias labrador \
     -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Labrador"
   base64 -w0 labrador.jks > labrador.jks.b64     # macOS: base64 -i labrador.jks -o labrador.jks.b64
   ```

2. In the repository on GitHub: **Settings, Secrets and variables, Actions, New repository secret**, add:

   | Secret | Value |
   | --- | --- |
   | `ANDROID_KEYSTORE_BASE64` | the contents of `labrador.jks.b64` |
   | `ANDROID_KEYSTORE_PASSWORD` | the keystore password you chose |
   | `ANDROID_KEY_ALIAS` | `labrador` |

   The key password is the keystore password (keytool's default). If you set a different one, also add it as `ANDROID_KEY_PASSWORD`.

Desktop builds aren't signed. macOS shows an "unidentified developer" warning on first launch; Windows SmartScreen may show "More info, Run anyway".
