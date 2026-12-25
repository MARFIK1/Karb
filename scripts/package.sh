#!/bin/bash
# Makes build/Karb.dmg for Apple Silicon and Intel. Settings for build.sh are passed on.
set -euo pipefail
cd "$(dirname "$0")/.."
UNIVERSAL=1 scripts/build.sh
D="$(mktemp -d)"
trap 'rm -rf "$D"' EXIT
cp -R build/Karb.app "$D/"
ln -s /Applications "$D/Applications"
# How the window looks: the picture, and where the icons stand. Made by scripts/disk-window.swift, which expects the names used here.
mkdir "$D/.background"
cp Resources/disk/karb.tiff "$D/.background/"
cp Resources/disk/DS_Store "$D/.DS_Store"
hdiutil create -quiet -ov -volname Karb -srcfolder "$D" -format UDZO build/Karb.dmg
echo "Made build/Karb.dmg"
