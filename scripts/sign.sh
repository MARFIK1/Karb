#!/bin/bash
# Signs an app with Karb's own key: scripts/sign.sh <app>
# The key comes from KARB_SIGNING_KEY (the text) or KARB_SIGNING_FILE, see signing-key.sh. Without one the signature is
# ad-hoc: the app works, but macOS forgets its permissions after every build.
# With KARB_SIGNER only the key with this fingerprint will do.
set -euo pipefail
APP="$1"
FILE="${KARB_SIGNING_FILE:-$HOME/Library/Application Support/Karb signing/karb-signing.pem}"
if [[ -z "${KARB_SIGNING_KEY:-}" && ! -f "$FILE" ]]; then
  [[ -z "${KARB_SIGNER:-}" ]] || { echo "error: the signing key is missing"; exit 1; }
  codesign --force --sign - "$APP"
  echo "Signed ad-hoc"
  exit
fi
umask 077
D="$(mktemp -d)"
trap 'rm -rf "$D"' EXIT
if [[ -n "${KARB_SIGNING_KEY:-}" ]]; then printf '%s\n' "$KARB_SIGNING_KEY" > "$D/both"; else cp "$FILE" "$D/both"; fi
unset KARB_SIGNING_KEY
/usr/bin/openssl pkey -in "$D/both" -out "$D/key.pem" 2>/dev/null || { echo "error: the signing key cannot be read"; exit 1; }
/usr/bin/openssl x509 -in "$D/both" -out "$D/cert.pem"
ID="$(/usr/bin/openssl x509 -in "$D/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':' | tr 'A-F' 'a-f')"
[[ -z "${KARB_SIGNER:-}" || "$KARB_SIGNER" == "$ID" ]] || { echo "error: this is another signing key ($ID)"; exit 1; }
# A home and a keychain of its own, so the ones of whoever runs this stay as they are and nothing asks for a password.
mkdir -p "$D/home/Library/Preferences" "$D/home/Library/Keychains"
own() { HOME="$D/home" "$@"; }
K="$D/karb.keychain-db"
own security create-keychain -p karb "$K"
own security set-keychain-settings "$K"
own security unlock-keychain -p karb "$K"
own security list-keychains -s "$K"
own security import "$D/key.pem" -k "$K" -T /usr/bin/codesign >/dev/null
own security import "$D/cert.pem" -k "$K" -T /usr/bin/codesign >/dev/null
own security set-key-partition-list -S apple-tool:,apple: -s -k karb "$K" >/dev/null 2>&1
own codesign --force --sign "$ID" --keychain "$K" "$APP" 2>&1 | grep -v "replacing existing signature" || true
own security delete-keychain "$K"
codesign --verify --strict --deep "$APP"
codesign -d -r- "$APP" 2>&1 | grep -q "certificate leaf = H\"$ID\"" || { echo "error: the app was not signed with the key"; exit 1; }
echo "Signed by $ID"
