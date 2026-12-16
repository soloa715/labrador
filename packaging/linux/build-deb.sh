#!/bin/sh
# Builds labrador_<version>_amd64.deb from a Flutter Linux release bundle.
#   packaging/linux/build-deb.sh <version> <bundle dir> <out.deb>
# The app goes to /opt/labrador, with `labrador` on the PATH, a menu entry,
# an icon and the labrador:// link handler.
set -eu
version=$1 bundle=$2 out=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"

mkdir -p "$root/DEBIAN" "$root/opt/labrador" "$root/usr/bin" \
  "$root/usr/share/applications" "$root/usr/share/icons/hicolor/256x256/apps" \
  "$root/usr/share/icons/hicolor/512x512/apps"
cp -a "$bundle/." "$root/opt/labrador/"
ln -s /opt/labrador/labrador "$root/usr/bin/labrador"
install -m 644 "$here/labrador.desktop" "$root/usr/share/applications/labrador.desktop"
icons="$here/../../app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
install -m 644 "$icons/app_icon_256.png" "$root/usr/share/icons/hicolor/256x256/apps/labrador.png"
install -m 644 "$icons/app_icon_512.png" "$root/usr/share/icons/hicolor/512x512/apps/labrador.png"

size=$(du -sk "$root/opt" "$root/usr" | awk '{s+=$1} END {print s}')
cat > "$root/DEBIAN/control" <<CONTROL
Package: labrador
Version: $version
Architecture: amd64
Maintainer: Labrador <https://github.com/soloa715/labrador>
Installed-Size: $size
Depends: libgtk-3-0 | libgtk-3-0t64, libsecret-1-0, libx11-6, libxi6
Recommends: gnome-keyring | kwalletmanager
Section: net
Priority: optional
Homepage: https://github.com/soloa715/labrador
Description: Remote control for your homelab
 Labrador controls the apps self-hosters run (the arr stack, Jellyfin,
 Plex, Docker, Proxmox, Home Assistant, Pi-hole and more) from one app,
 with Tailscale, Headscale and WireGuard built in.
CONTROL
cat > "$root/DEBIAN/postinst" <<'POST'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null && update-desktop-database -q /usr/share/applications || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q /usr/share/icons/hicolor || true
POST
chmod 755 "$root/DEBIAN/postinst"
dpkg-deb --root-owner-group --build "$root" "$out"
