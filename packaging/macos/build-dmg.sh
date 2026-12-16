#!/bin/sh
# Packs labrador.app into a disk image with an Applications shortcut.
#   packaging/macos/build-dmg.sh <labrador.app> <out.dmg>
set -eu
app=$1 out=$2
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Labrador.app"
ln -s /Applications "$stage/Applications"
rm -f "$out"
hdiutil create -volname Labrador -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$out"
