# Labrador closed beta

Thanks for trying Labrador. This page is everything a tester needs: install, connect, keep it updated, and tell us what breaks. It takes about ten minutes.

Downloads are on the [latest release](https://github.com/soloa715/labrador/releases/latest). Labrador is free, has no account and sends nothing anywhere except to your own lab (and GitHub, to check for updates).

## 1. Install

| Device | File | First run |
| --- | --- | --- |
| Android phone or tablet | `labrador-android-arm64-v8a.apk` (old 32-bit phones: `armeabi-v7a`; Chromebooks: `x86_64`) | Open the file. Android asks once to allow installing apps from your browser or file app: allow it, then Install. Play Protect may say it doesn't know the app: choose "Install anyway". |
| Windows 10 or 11 | `labrador-windows-x64-setup.exe` | Run it. If SmartScreen appears: More info, Run anyway. It installs for you only (no admin prompt) and adds Labrador to the Start menu. Uninstall from Settings, Apps. |
| macOS 14 or later (Apple silicon or Intel) | `labrador-macos.dmg` | Open it and drag Labrador to Applications. The first time, right-click Labrador and choose Open, then Open again. If macOS still refuses: System Settings, Privacy & Security, Open Anyway. |
| Debian 12+ or Ubuntu 22.04+ (x64) | `labrador-linux-amd64.deb` | Double-click it to open in the software installer, or `sudo apt install ./labrador-linux-amd64.deb`. Then start Labrador from the menu. To keep keys after closing the app, a keyring must be running (GNOME Keyring or KWallet; the package recommends one). |

iPhone and iPad aren't supported.

To check a download, compare it with `SHA256SUMS` from the same release (`sha256sum -c SHA256SUMS --ignore-missing`). The app's updater does this for you.

## 2. Connect to your lab

Pick the case that fits:

- **Someone runs a Labrador server for you**: tap their invite link (Android and macOS), or paste it into Settings, Labrador server, Join or set up a server. With "Connect with Tailscale too" ticked, the app signs in to their tailnet as well, so it keeps working on mobile data.
- **You run the lab yourself**: follow onboarding. On your home Wi-Fi, Discover finds most apps by itself. For away from home, sign in to Tailscale or Headscale inside the app (no Tailscale app or VPN permission needed), import a WireGuard config, or use public URLs.
- **Your apps are behind Cloudflare Access or need a client certificate**: edit the service, open Public URL protection, and add the service token or the `.p12`/`.pem` file.
- **You want to share your lab with family**: set up the [Labrador server](server.md). The quickest way is to give [this prompt](agent-setup-prompt.md) to an AI agent on your server.

Each app needs its API key or sign-in once. The editor says where to find it in that app.

## 3. What to try

These are the parts that most need real labs:

- Home: does every service show the right health and numbers? Anything marked down that isn't?
- Media, Downloads, Servers: search and add a show or movie, pause a download, restart a container.
- Network: switch ad blocking off and on, wake a sleeping PC, leave Wi-Fi and see if the app keeps working.
- Shared lab: join someone's Labrador server with an invite, and try what your role allows.
- Updates: when a new version is out, Home shows a banner. Install it from there.

## 4. Updates

The app checks for a new release when it starts and twice a day. Press **Install** on the banner or in Settings, Updates.

- Android opens its installer; confirm.
- Windows and macOS download and check the new installer, install it and restart. Linux asks for your password, then installs the new package. Your services and keys are kept.
- If you installed Labrador for all users on Windows, the button opens the release page instead; download it by hand.

## 5. Report a problem

In the app: **Settings, Troubleshooting, Report a problem or ask for an app**. It opens a GitHub form with your version filled in (a free GitHub account is needed).

- Say what you did, what happened and what you expected. Steps to see it again help most.
- For connection problems, attach diagnostics: Settings, Troubleshooting, Diagnostics, then the bug button copies them. **Reports are public**: read what you paste, and leave out passwords, API keys, invite codes and your public addresses.
- To ask for an app Labrador doesn't know yet, use the "Add an app" form. Many apps only need a [small JSON file](integrations.md) that you can write yourself.

## Known limits in this beta

- Web pages opened inside Labrador can't present a client certificate, and on Windows and Linux they open in your normal browser, which signs in on its own.
- The macOS and Windows builds aren't signed, hence the first-run warnings above.
- Android release builds are signed with one key: if you installed a pre-release or debug build, uninstall it before installing the beta (this removes its settings).
