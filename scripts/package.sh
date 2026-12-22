#!/bin/bash
# Makes build/Karb.dmg for Apple Silicon and Intel. SIGN_ID is passed on to build.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
UNIVERSAL=1 scripts/build.sh
D="$(mktemp -d)"
trap 'rm -rf "$D"' EXIT
cp -R build/Karb.app "$D/"
ln -s /Applications "$D/Applications"
hdiutil create -quiet -ov -volname Karb -srcfolder "$D" -format UDZO build/Karb.dmg
echo "Made build/Karb.dmg"
