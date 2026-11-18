#!/usr/bin/env bash
# Does `doctor` still name a stale iCloud duplicate, and does `--check` still fail on one?
#
# The guard is shell, not Swift, so nothing in check.sh could reach it: a glob that
# stops matching "SleepTracker 2.xcodeproj" — or one that starts matching the real
# "SleepTracker.xcodeproj" — would leave every harness green while the next build
# failure was read as "cannot find 'AppPaths' in scope" in this repository again.
#
#     scripts/verify-doctor-guard.sh
#
# It runs the real command rather than a copy of the glob: a throwaway
# `ios/SleepTracker 9.xcodeproj/` must produce the warning and make `doctor --check`
# exit 4, and after removing it the `ok` line and both exits (0 / 0) must come back.
# Only that one empty directory is created — it is gitignored, a trap removes it on
# every exit path, and the real project is read, never written (its pbxproj hash is
# compared before and after).
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DECOY="ios/SleepTracker 9.xcodeproj"
REAL="ios/SleepTracker.xcodeproj/project.pbxproj"

passed=0
failed=0
OUT=""
RC=0

cleanup() { rm -rf "$DECOY"; }
trap cleanup EXIT INT TERM HUP

pass() { printf '  ok   %s\n' "$1"; passed=$(( passed + 1 )); }

# A failure prints what doctor actually said — the whole point of this harness is
# that the message is readable, so hiding it on failure would defeat it.
fail() {
    printf '  FAIL %s\n' "$1"
    failed=$(( failed + 1 ))
    printf '  ---- doctor output ----\n'
    printf '%s\n' "$OUT" | sed 's/^/  | /'
}

doctor_run() {
    OUT="$(scripts/ios.sh doctor "$@" 2>&1)"
    RC=$?
}

assert_exit() {
    if [[ "$RC" -eq "$1" ]]; then pass "$2 — exit $RC"; else fail "$2 — expected exit $1, got $RC"; fi
}

assert_line() {
    if grep -Fq -- "$1" <<<"$OUT"; then pass "$2"; else fail "$2 — no line matching '$1'"; fi
}

assert_no_line() {
    if grep -Fq -- "$1" <<<"$OUT"; then fail "$2 — unexpected line matching '$1'"; else pass "$2"; fi
}

[[ -f "$REAL" ]] || { printf '  FAIL %s missing — not the repo root?\n' "$REAL"; exit 1; }
if [[ -e "$DECOY" ]]; then
    printf '  FAIL %s already exists — remove it (leftover from an interrupted run)\n' "$DECOY"
    exit 1
fi

before_listing="$(ls -1 ios)"
before_pbx="$(shasum -a 256 "$REAL" | cut -d' ' -f1)"

printf '==> baseline: no duplicate in ios/\n'
doctor_run
assert_exit 0 "default doctor is informational"
assert_line "no stale duplicate project in ios/" "the real project is not called a copy"
assert_no_line "stale duplicate project:" "baseline reports no copy"

printf '==> throwaway ios/SleepTracker 9.xcodeproj/\n'
mkdir "$DECOY" || exit 1
doctor_run
assert_exit 0 "default doctor still exits 0 while warning"
assert_line "stale duplicate project: ios/SleepTracker 9.xcodeproj" "the copy is named"

doctor_run --check
assert_exit 4 "doctor --check fails on a stale copy"
assert_line "stale duplicate project: ios/SleepTracker 9.xcodeproj" "--check names the copy too"

printf '==> duplicate removed again\n'
rm -rf "$DECOY"
doctor_run --check
assert_exit 0 "doctor --check passes again"
assert_line "no stale duplicate project in ios/" "the ok line is back"

if [[ -e "$DECOY" ]]; then fail "the throwaway copy survived"; else pass "nothing left behind"; fi

if [[ "$(ls -1 ios)" == "$before_listing" ]]; then
    pass "ios/ listing is unchanged"
else
    fail "ios/ listing changed"
fi

if [[ "$(shasum -a 256 "$REAL" | cut -d' ' -f1)" == "$before_pbx" ]]; then
    pass "the real project.pbxproj is untouched"
else
    fail "the real project.pbxproj changed"
fi

printf '\n%s assertion(s) passed, %s failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
