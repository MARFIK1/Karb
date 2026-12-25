#!/bin/bash
# Makes the key that Karb is signed with. Run once, by whoever publishes Karb; everyone else can build without it.
#   scripts/signing-key.sh [file]
# macOS keeps the permissions of an app whose signature stays the same, and Karb installs only updates with the same one.
# So keep a copy of the file, never publish it, and paste its text into the KARB_SIGNING_KEY secret on GitHub.
set -euo pipefail
FILE="${1:-$HOME/Library/Application Support/Karb signing/karb-signing.pem}"
[[ -e "$FILE" ]] && { echo "There is a key already: $FILE"; exit 1; }
umask 077
mkdir -p "$(dirname "$FILE")"
D="$(mktemp -d)"
trap 'rm -rf "$D"' EXIT
cat > "$D/conf" <<'C'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=Karb
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 9125 -config "$D/conf" -keyout "$D/key" -out "$D/cert" 2>/dev/null
cat "$D/key" "$D/cert" > "$FILE"
echo "Made $FILE"
echo "Signer: $(/usr/bin/openssl x509 -in "$D/cert" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':' | tr 'A-F' 'a-f')"
