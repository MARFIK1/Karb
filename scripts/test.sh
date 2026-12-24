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
# On GitHub, a test that hangs would hold the run until its time is up and leave no reason behind. After a few minutes this
# tells which test it is and what it waits for, and stops it. HANG_AFTER (seconds) turns it on elsewhere.
WAIT="${HANG_AFTER:-${GITHUB_ACTIONS:+420}}"
W=""
if [[ -n "$WAIT" ]]; then
  (
    sleep "$WAIT"
    P="$(pgrep -f 'swiftpm-testing-helper.*KarbPackageTests' | head -1)"
    [[ -n "$P" ]] || exit 0
    sample "$P" 2 5 -file "$LOG.sample" >/dev/null 2>&1
    echo "error: tests hang, last lines: $(grep -aE " Test .* (started|passed|failed)" "$LOG" | tail -3 | tr '\n' ';')" | tee -a "$LOG"
    sed -n '/Call graph/,/Total number/p' "$LOG.sample" | head -400
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
      echo "::error title=What the main thread does::$(sed -n '/Call graph/,/Thread_.*[^)]$/p' "$LOG.sample" | sed -E 's/^[ +!:|]*//; s/ \[0x.*//' | grep -avE 'in (Testing|libswift_Concurrency)|deduplicated' | cut -c1-150 | awk 'NR <= 12 || /KarbPackageTests/ {print; next} {t[++n] = $0} END {for (i = (n > 25 ? n - 24 : 1); i <= n; i++) print t[i]}' | head -60 | awk '{printf "%s%%0A", $0}')"
    fi
    rm -f "$LOG.sample"
    kill -9 "$P"
  ) &
  W=$!
  disown "$W"
fi
swift test --scratch-path .build/tests ${X[@]+"${X[@]}"} "$@" 2>&1 | tee "$LOG"
R=$?
if [[ -n "$W" ]]; then pkill -P "$W" 2>/dev/null; kill "$W" 2>/dev/null; fi
# On GitHub, show the reason on the run's page, where it can be read without signing in.
if [[ $R != 0 && -n "${GITHUB_ACTIONS:-}" ]]; then
  grep -E "recorded an issue|error:|Fatal error|expanded code originates here" "$LOG" | sort -u | head -10 | sed 's/^/::error::/'
fi
exit $R
