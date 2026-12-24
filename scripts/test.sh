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
WAIT="${HANG_AFTER:-${GITHUB_ACTIONS:+300}}"
W=""
if [[ -n "$WAIT" ]]; then
  (
    sleep "$WAIT"
    P="$(pgrep -f 'swiftpm-testing-helper.*KarbPackageTests' | head -1)"
    [[ -n "$P" ]] || exit 0
    sample "$P" 2 5 -file "$LOG.sample" >/dev/null 2>&1
    echo "error: tests hang"
    # The main thread is the first one. Lines of the test library itself say nothing.
    awk '/ Thread_/ { if (++t > 1) exit } t' "$LOG.sample" | sed -E 's/^[ +!:|]*//; s/ +\[0x.*//; s/ +\(in ([^)]*)\).*/  \1/' | grep -avE ' (Testing|libswift_Concurrency.dylib)$|deduplicated' | cut -c1-140 > "$LOG.main"
    cat "$LOG.main"
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
      echo "::error title=Hanging test::$(grep -a 'KarbPackageTests$' "$LOG.main" | head -25 | awk '{printf "%s%%0A", $0}')"
      echo "::error title=What it waits for::$(tail -40 "$LOG.main" | awk '{printf "%s%%0A", $0}')"
    fi
    rm -f "$LOG.main"
    rm -f "$LOG.sample"
    kill -9 "$P"
  ) &
  W=$!
  disown "$W"
fi
swift test --scratch-path .build/tests ${X[@]+"${X[@]}"} "$@" 2>&1 | tee "$LOG"
R=$?
if [[ -n "$W" ]]; then pkill -P "$W" 2>/dev/null; kill "$W" 2>/dev/null; fi
# A test process that ends halfway still reports success, so only the summary at the end counts.
if [[ $R == 0 ]] && ! grep -aq "Test run with .* passed" "$LOG"; then echo "error: the tests ended before all of them ran" | tee -a "$LOG"; R=1; fi
# On GitHub, show the reason on the run's page, where it can be read without signing in.
if [[ $R != 0 && -n "${GITHUB_ACTIONS:-}" ]]; then
  grep -E "recorded an issue|error:|Fatal error|expanded code originates here" "$LOG" | sort -u | head -10 | sed 's/^/::error::/'
fi
exit $R
