# Getting Labrador into stores

Every release already publishes installers on GitHub (Windows setup .exe, macOS .dmg, Debian .deb, Android APKs). Stores are extra ways to find and update it. Each release also attaches `labrador-store-files.zip`: the Flathub, winget and Homebrew files below with that release's version and checksums filled in (made by `packaging/stores/render.sh`).

Copies installed from a store don't update themselves: Labrador sees Flathub at run time, and builds made with `--dart-define=LABRADOR_STORE=<name>` (F-Droid, Google Play) say which store updates them.

| Store | Cost | Who does what | Effort |
| --- | --- | --- | --- |
| Obtainium (Android) | free | Nothing: people add `https://github.com/soloa715/labrador` | none |
| IzzyOnDroid (Android) | free | Kareem opens one request | 5 minutes |
| winget (Windows) | free | One pull request per release | 5 minutes |
| Homebrew (macOS) | free | Own tap now, main repo later | 5 minutes |
| Flathub (Linux) | free | One-time submission, then automatic | 30 minutes |
| F-Droid (Android) | free | Recipe pull request, F-Droid builds it | an evening, review takes weeks |
| Google Play | US$25 once | Developer account, identity check, closed test with 12 testers for 14 days | days |

## IzzyOnDroid (recommended first for Android)

IzzyOnDroid is an F-Droid-compatible repository that ships the APKs from our GitHub releases, so there is no separate build. The listing text and icon come from `fastlane/metadata/android/` in this repository.

1. Open <https://gitlab.com/IzzyOnDroid/repo/-/issues/new> (a free GitLab account is enough).
2. Title: `Labrador: io.github.soloa715.labrador`. Body: the repository link, "MIT", and that release APKs are per ABI (`labrador-android-arm64-v8a.apk` and friends).
3. Izzy usually replies within a week. Releases are picked up automatically after that.

## winget (Windows)

1. Download `labrador-store-files.zip` from the release and unzip it.
2. Fork <https://github.com/microsoft/winget-pkgs>, copy the `winget/manifests/...` folder into the same path in your fork, commit and open a pull request.
3. A bot validates it; a moderator merges it. Then `winget install soloa715.Labrador` works.

Later releases: [Komac](https://github.com/russellbanks/Komac) or `wingetcreate update soloa715.Labrador --version <v> --urls <setup.exe url> --submit` does the same in one command.

## Homebrew (macOS)

Homebrew's main cask repository wants apps to be notable and signed, which an unsigned app isn't yet, so start with our own tap:

1. Create a public repository named `homebrew-labrador` under `soloa715` with `Casks/labrador.rb` from the zip's `homebrew/` folder.
2. People install with `brew install --cask soloa715/labrador/labrador`.

Because the app isn't notarised, macOS asks the first time; `brew install --cask --no-quarantine ...` skips that.

## Flathub (Linux)

1. Fork <https://github.com/flathub/flathub>, branch from `new-pr`.
2. Add the four files from the zip's `flathub/` folder (manifest, metainfo, desktop file, two icons) at the top level.
3. Open a pull request against `new-pr` titled "Add io.github.soloa715.labrador". Reviewers check it builds and may ask questions; answer in the pull request.
4. After it's accepted, Flathub creates `flathub/io.github.soloa715.labrador`. Each release, update the version and `sha256` there (or enable the Flathub external data checker, which opens those pull requests for you).

The manifest repackages the release's `labrador-linux-x86_64.tar.gz`, as other Flutter apps on Flathub do. The app id `io.github.soloa715.labrador` is verified through the GitHub account.

## F-Droid (main repository)

F-Droid builds every app from source on its own servers. The recipe goes in [fdroiddata](https://gitlab.com/fdroid/fdroiddata) as `metadata/io.github.soloa715.labrador.yml`. A starting point:

```yaml
Categories: [Connectivity, System]
License: MIT
SourceCode: https://github.com/soloa715/labrador
IssueTracker: https://github.com/soloa715/labrador/issues
AutoName: Labrador
RepoType: git
Repo: https://github.com/soloa715/labrador.git
Builds:
  - versionName: 1.0.0
    versionCode: 10000
    commit: v1.0.0
    subdir: app
    sudo:
      - apt-get update
      - apt-get install -y -t trixie golang
    output: build/app/outputs/flutter-apk/app-release.apk
    srclibs: [flutter@<matching tag>]
    rm: [app/ios, app/macos, app/windows]
    prebuild:
      # F-Droid updates the app; drop the self-updater's permission.
      - sed -i '/REQUEST_INSTALL_PACKAGES/d' android/app/src/main/AndroidManifest.xml
    build:
      - $$flutter$$/bin/flutter build apk --release --dart-define=LABRADOR_VERSION=1.0.0 --dart-define=LABRADOR_STORE=F-Droid
AutoUpdateMode: Version
UpdateCheckMode: Tags
```

F-Droid reviewers adjust recipes with you in the merge request; expect a few rounds. The Go core is built by Flutter's native-assets hook, which needs Go and the NDK; F-Droid has both.

## Google Play

Not done: it costs US$25 once, needs a personal identity check, and new personal accounts must run a closed test with at least 12 testers for 14 days before going public. If you want it later, the same signing key works (the one backed up in your Drive), and the listing text is in `fastlane/metadata/android/en-US/`.

## Debian

The `.deb` on each release installs on Debian 12 and newer and Ubuntu 22.04 and newer, and updates itself from inside the app. Getting into Debian's own archive needs a Debian developer to sponsor the package and every Go and Dart dependency packaged separately, which isn't realistic for now.
