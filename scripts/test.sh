#!/bin/bash
# Runs the tests. With only the Command Line Tools installed, Swift Testing needs explicit search paths.
cd "$(dirname "$0")/.."
export KARB_DATA_DIR="$(mktemp -d)"
trap 'rm -rf "$KARB_DATA_DIR"' EXIT
F="$(xcode-select -p)/Library/Developer"
if [[ -d "$F/Frameworks/Testing.framework" ]]; then
  swift test --scratch-path .build/tests -Xswiftc -F -Xswiftc "$F/Frameworks" -Xlinker -F -Xlinker "$F/Frameworks" \
    -Xlinker -rpath -Xlinker "$F/Frameworks" -Xlinker -rpath -Xlinker "$F/usr/lib" "$@"
else
  swift test --scratch-path .build/tests "$@"
fi
