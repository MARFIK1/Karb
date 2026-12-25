#!/bin/bash
# Builds build/Karb.app. Needs only the Xcode Command Line Tools.
#   scripts/build.sh              native build, signed by sign.sh
#   DEBUG=1 scripts/build.sh      fast incremental build for development
#   UNIVERSAL=1 scripts/build.sh  Apple Silicon + Intel
#   SIGN_ID="Developer ID Application: …" scripts/build.sh
#   VERSION=0.4.9 FEED=file:///…/latest.json scripts/build.sh
#                                 for trying an update: another number, and another place to look for new versions
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -n "${UNIVERSAL:-}" ]]; then
  pids=()
  for a in arm64 x86_64; do swift build -c release --triple "$a-apple-macosx14.0" --scratch-path ".build/$a" & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p"; done
  mkdir -p build
  lipo -create -output build/Karb.bin .build/arm64/release/Karb .build/x86_64/release/Karb
  BIN=build/Karb.bin
elif [[ -n "${DEBUG:-}" ]]; then
  swift build
  BIN=.build/debug/Karb
else
  swift build -c release
  BIN=.build/release/Karb
fi

APP=build/Karb.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Karb"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/en.lproj Resources/pl.lproj "$APP/Contents/Resources/"
if [[ ! -f build/AppIcon.icns || scripts/icon.swift -nt build/AppIcon.icns ]]; then
  swift scripts/icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"
if [[ -n "${VERSION:-}" ]]; then plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"; fi
if [[ -n "${FEED:-}" ]]; then plutil -insert KarbFeed -string "$FEED" "$APP/Contents/Info.plist"; fi
if [[ -n "${SIGN_ID:-}" ]]; then codesign --force --sign "$SIGN_ID" --options runtime --entitlements Resources/Karb.entitlements "$APP"; else scripts/sign.sh "$APP"; fi
echo "Built $APP"
