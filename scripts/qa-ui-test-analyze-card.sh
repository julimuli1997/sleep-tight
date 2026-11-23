#!/usr/bin/env bash
# QA gate driver: taps the analyse button through XCUITest while a screenshot loop
# records a filmstrip, so the completion hold and the exit can be measured, not assumed.
#
#   scripts/qa-ui-test-analyze-card.sh <simulator-udid> [out-dir]
#
# Seeds a recorded night and a loopback provider (scripts/provider-stub.py, scenario
# "ok") into the app container, then runs SleepTrackerUITests/AnalyzeCardUITests.
# Exits with the test's status; the filmstrip survives either way.
set -Eeuo pipefail

UDID="${1:?simulator udid}"
OUT="${2:-shots}"
PORT=8904
BUNDLE=com.julimuli1997.SleepTracker
DEST="platform=iOS Simulator,id=$UDID"
mkdir -p "$OUT"

stage() { printf '\n===== %s\n' "$*"; }

# macOS ships neither `timeout` nor (on a clean runner) coreutils; a watchdog that only
# exists when the tool does is better than a 127 half an hour into a gate.
TMO=""
if command -v timeout >/dev/null 2>&1; then TMO=timeout
elif command -v gtimeout >/dev/null 2>&1; then TMO=gtimeout
fi
tmo() {
    local secs="$1"; shift
    if [ -n "$TMO" ]; then "$TMO" "$secs" "$@"; else "$@"; fi
}


python3 scripts/provider-stub.py --port "$PORT" --scenario ok >"$OUT/stub.log" 2>&1 &
STUB=$!
trap 'kill "$STUB" 2>/dev/null || true' EXIT
sleep 1

# The UI test target is generated from project.yml, which the app's project does not
# carry on the shipped branch.
scripts/ios.sh gen --force >"$OUT/gen.log" 2>&1

echo "==> build-for-testing"
stage "boot $UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true
tmo 300 xcrun simctl bootstatus "$UDID" -b >/dev/null

stage "build-for-testing"
tmo 900 xcodebuild build-for-testing -project ios/SleepTracker.xcodeproj -scheme SleepTrackerQA \
    -destination "$DEST" -derivedDataPath .build/ios-ui \
    CODE_SIGNING_ALLOWED=NO >"$OUT/build.log" 2>&1 || {
        tail -30 "$OUT/build.log"; exit 1;
    }

APP=.build/ios-ui/Build/Products/Debug-iphonesimulator/SleepTracker.app
stage "install + seed"
xcrun simctl uninstall "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
xcrun simctl install "$UDID" "$APP"
DATA="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)"
python3 scripts/qa-probe-analyze-card.py seed --data "$DATA" --udid "$UDID" \
    --base-url "http://127.0.0.1:$PORT/v1"

# The provider client insists on a stored key even for loopback, and an unsigned
# simulator build cannot write one through the app. Store it from inside the simulator
# instead, in the same service/account the app reads.
stage "store a provider key"
xcrun simctl spawn "$UDID" security add-generic-password -U \
    -s com.julimuli1997.SleepTracker -a providerKey -w sk-qa-stub 2>&1 || \
    echo "security add-generic-password failed"
xcrun simctl spawn "$UDID" security find-generic-password \
    -s com.julimuli1997.SleepTracker -a providerKey 2>&1 | head -3 || true

echo "==> xcodebuild test"
stage "test (background, so the filmstrip can follow the tap)"
set +e
tmo 600 xcodebuild test-without-building -project ios/SleepTracker.xcodeproj -scheme SleepTrackerQA \
    -destination "$DEST" -derivedDataPath .build/ios-ui \
    -only-testing:SleepTrackerUITests/AnalyzeCardUITests >"$OUT/test.log" 2>&1 &
TEST_PID=$!

# Film from the moment the test starts: the tap is a second or two in, and a run that
# never reaches the stub still has something to show (the error line on the card).
stage "filmstrip"
(
    i=0
    while [ "$i" -lt 150 ] && kill -0 "$TEST_PID" 2>/dev/null; do
        i=$((i + 1))
        xcrun simctl io "$UDID" screenshot "$OUT/raw-$(printf %03d "$i").png" >/dev/null 2>&1 || true
    done
) &
LOOP=$!

stage "watch for the analysis request"
STUB_LOG="/tmp/provider-stub-$PORT.log"
for _ in $(seq 1 200); do
    [ -s "$STUB_LOG" ] && break
    kill -0 "$TEST_PID" 2>/dev/null || break
    sleep 1
done

wait "$TEST_PID"
STATUS=$?
set -e

[ -n "${LOOP:-}" ] && { kill "$LOOP" 2>/dev/null || true; wait "$LOOP" 2>/dev/null || true; }
cp "$STUB_LOG" "$OUT/stub-requests.log" 2>/dev/null || true

# Keep only frames that differ from their predecessor: a static screen is a wasted
# 3 MB, and the interesting part is a handful of frames around the tap. The last 24
# distinct frames are kept — the run, not the launch, is what this filmstrip is for.
distinct=()
prev=""
for f in "$OUT"/raw-*.png; do
    [ -e "$f" ] || continue
    sum="$(md5sum "$f" | cut -d' ' -f1)"
    [ "$sum" != "$prev" ] && distinct+=("$f")
    prev="$sum"
done
total=${#distinct[@]}
start=$(( total > 24 ? total - 24 : 0 ))
kept=0
for f in "${distinct[@]:$start}"; do
    cp "$f" "$OUT/frame-$(printf %03d "$kept").png"
    kept=$((kept + 1))
done
rm -f "$OUT"/raw-*.png
echo "kept $kept distinct frame(s) of $total"

grep -E "Test Case|Executed|error:|failed" "$OUT/test.log" | tail -20 || true
exit "$STATUS"
