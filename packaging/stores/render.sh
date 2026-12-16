#!/bin/sh
# Fills in the store files for a release from the built files in <dist>:
#   packaging/stores/render.sh <version> <dist> <out dir>
# Writes <out>/flathub, <out>/winget/manifests/s/soloa715/Labrador/<version>
# and <out>/homebrew, ready to submit (docs/stores.md).
set -eu
version=$1 dist=$2 out=$3
here=$(cd "$(dirname "$0")" && pwd)
sum() { if [ -f "$dist/$1" ]; then sha256sum "$dist/$1" | cut -d' ' -f1; else echo "MISSING-$1"; fi; }
fill() {
  sed -e "s/@VERSION@/$version/g" -e "s/@DATE@/$(date -u +%Y-%m-%d)/g" \
    -e "s/@SHA_LINUX_TAR@/$(sum labrador-linux-x86_64.tar.gz)/g" \
    -e "s/@SHA_WINDOWS@/$(sum labrador-windows-x64-setup.exe)/g" \
    -e "s/@SHA_MACOS@/$(sum labrador-macos.dmg)/g" "$1" > "$2"
}
mkdir -p "$out/flathub" "$out/homebrew"
for f in io.github.soloa715.labrador.yml io.github.soloa715.labrador.metainfo.xml; do
  fill "$here/flathub/$f" "$out/flathub/$f"
done
cp "$here/../linux/labrador.desktop" "$out/flathub/labrador.desktop"
icons="$here/../../app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
cp "$icons/app_icon_256.png" "$out/flathub/icon-256.png"
cp "$icons/app_icon_512.png" "$out/flathub/icon-512.png"
w="$out/winget/manifests/s/soloa715/Labrador/$version"
mkdir -p "$w"
for f in "$here"/winget/*.yaml; do fill "$f" "$w/$(basename "$f")"; done
fill "$here/homebrew/labrador.rb" "$out/homebrew/labrador.rb"
