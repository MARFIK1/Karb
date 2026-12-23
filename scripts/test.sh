#!/bin/bash
# Runs the tests. With only the Command Line Tools installed, Swift Testing needs explicit search paths.
set -o pipefail
cd "$(dirname "$0")/.."
export KARB_DATA_DIR="$(mktemp -d)"
LOG="$(mktemp)"
trap 'rm -rf "$KARB_DATA_DIR" "$LOG"' EXIT
F="$(xcode-select -p)/Library/Developer"
X=()
if [[ -d "$F/Frameworks/Testing.framework" ]]; then
  X=(-Xswiftc -F -Xswiftc "$F/Frameworks" -Xlinker -F -Xlinker "$F/Frameworks"
    -Xlinker -rpath -Xlinker "$F/Frameworks" -Xlinker -rpath -Xlinker "$F/usr/lib")
fi
swift test --scratch-path .build/tests ${X[@]+"${X[@]}"} "$@" 2>&1 | tee "$LOG"
R=$?
# On GitHub, show the reason on the run's page, where it can be read without signing in.
if [[ $R != 0 && -n "${GITHUB_ACTIONS:-}" ]]; then
  grep -E "recorded an issue|error:|Fatal error|expanded code originates here" "$LOG" | sort -u | head -10 | sed 's/^/::error::/'
fi
exit $R
