#!/usr/bin/env bash
# =============================================================================
# iOS build helper — one command per job, no stale project, no stale team.
#
#   scripts/ios.sh doctor        what is installed, what is signed, what is connected
#   scripts/ios.sh build         simulator build (fast, no signing)
#   scripts/ios.sh run           build + install + launch in the simulator
#   scripts/ios.sh run --logs    same, and stream the app's log output
#   scripts/ios.sh device        build + install + launch on the connected iPhone
#   scripts/ios.sh symbols       SF Symbol names in the sources actually resolve
#   scripts/ios.sh gen           regenerate the xcodeproj (only when needed)
#   scripts/ios.sh clean         drop derived data
#
# Why this exists: three things about this project bite every build cycle.
#   1. `xcodegen generate` rewrites project.pbxproj from project.yml, which wipes
#      any DEVELOPMENT_TEAM set by hand in Xcode. The team is therefore passed on
#      the xcodebuild command line here, detected from the Keychain.
#   2. A free Apple ID signs for 7 days. `doctor` shows the profile expiry so an
#      app that "suddenly does not start" can be recognised as an expired profile.
#   3. `devicectl process launch --console` prints the reason a launch failed
#      (bad signature, missing entitlement, crash) instead of a generic iOS alert.
# =============================================================================
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS_DIR="$REPO_ROOT/ios"
PROJECT="$IOS_DIR/SleepTracker.xcodeproj"
SCHEME="SleepTracker"
BUNDLE_ID="com.julimuli1997.SleepTracker"
CONFIG="${CONFIG:-Debug}"
SIM="${SIM:-iPhone 17}"
# Persistent, so builds are incremental. Default Xcode DerivedData rotates hashes
# when the project file changes, which throws away the whole build cache.
DERIVED="${DERIVED:-$REPO_ROOT/.build/ios}"

if [[ -t 1 ]]; then
    B=$'\033[1m'; D=$'\033[2m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; N=$'\033[0m'
else
    B=""; D=""; G=""; Y=""; R=""; N=""
fi

log()  { printf '%s==>%s %s\n' "$B" "$N" "$*"; }
ok()   { printf '%s ok %s %s\n' "$G" "$N" "$*"; }
warn() { printf '%swarn%s %s\n' "$Y" "$N" "$*" >&2; }
die()  { printf '%sfail%s %s\n' "$R" "$N" "$*" >&2; exit 1; }
note() { printf '     %s%s%s\n' "$D" "$*" "$N"; }

usage() {
    cat <<'HELP'
usage: scripts/ios.sh <command> [options]

  doctor            toolchain, signing identity, team mismatch, profile expiry,
                    connected device, project staleness — run this first
  build             simulator build (persistent cache in .build/ios)
  run [--logs]      build + install + launch in the simulator
  device            build + install + launch on the connected iPhone
  smoke [--url U] [--clip F]
                    end-to-end check of the real APIClient against a running
                    backend: register, login, create session, multipart upload,
                    motion, analysis, clip download, 401 handling
  symbols           verify every SF Symbol name resolves
  gen [--force]     regenerate the Xcode project from project.yml
  clean             drop the build cache

Environment: SIM (default "iPhone 17"), CONFIG (default Debug), DERIVED.
HELP
}

# --- helpers ----------------------------------------------------------------

xcodebuild_quiet() {
    local label="$1"; shift
    local log_file="$DERIVED/xcodebuild.log"
    mkdir -p "$DERIVED"
    log "$label"
    if xcodebuild "$@" >"$log_file" 2>&1; then
        grep -E "warning: (unused|never read)" "$log_file" | head -10 || true
        ok "build succeeded"
        return 0
    fi
    grep -E "error:" "$log_file" | head -25 || true
    die "build failed — full log: $log_file"
}

# The one identity that can sign is the one in the Keychain; a team id written
# into the project by hand may belong to a different Mac.
keychain_team() {
    security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*Apple Development: .* (\([A-Z0-9]\{10\}\))".*/\1/p' \
        | head -1
}

project_team() {
    [[ -f "$PROJECT/project.pbxproj" ]] || return 0
    grep -oE 'DEVELOPMENT_TEAM = [A-Z0-9]+' "$PROJECT/project.pbxproj" \
        | awk '{print $3}' | sort -u | paste -sd, -
}

project_is_stale() {
    [[ ! -f "$PROJECT/project.pbxproj" ]] && return 0
    [[ "$IOS_DIR/project.yml" -nt "$PROJECT/project.pbxproj" ]]
}

ensure_xcodegen() {
    command -v xcodegen >/dev/null 2>&1 || die "xcodegen missing — brew install xcodegen"
}

gen_if_needed() {
    ensure_xcodegen
    if project_is_stale || [[ "${1:-}" == "--force" ]]; then
        log "regenerating the Xcode project from project.yml"
        ( cd "$IOS_DIR" && xcodegen generate >/dev/null )
        ok "project regenerated"
    else
        note "project.pbxproj is newer than project.yml — skipping xcodegen"
    fi
}

sim_app_path() { echo "$DERIVED/Build/Products/${CONFIG}-iphonesimulator/SleepTracker.app"; }
device_app_path() { echo "$DERIVED/Build/Products/${CONFIG}-iphoneos/SleepTracker.app"; }

# Physical devices only: `devicectl list devices` also lists simulators.
physical_device_udid() {
    local out; out="$(mktemp)"
    xcrun devicectl list devices --json-output "$out" --quiet >/dev/null 2>&1 || return 1
    python3 - "$out" <<'PY' 2>/dev/null || return 1
import json, sys
data = json.load(open(sys.argv[1]))
for device in data.get("result", {}).get("devices", []):
    props = device.get("deviceProperties", {}) or {}
    connection = device.get("connectionProperties", {}) or {}
    if props.get("reality", props.get("marketingName", "")) == "physical" or connection.get("pairingState") == "paired":
        if (props.get("reality") or "") == "physical":
            print(device["identifier"])
            break
PY
    rm -f "$out"
}

# --- commands ---------------------------------------------------------------

cmd_doctor() {
    log "toolchain"
    local derived_size
    derived_size="$(du -sh "$DERIVED" 2>/dev/null | cut -f1 || true)"
    printf '  xcode        %s\n' "$(xcodebuild -version 2>/dev/null | head -1)"
    printf '  xcodegen     %s\n' "$(xcodegen --version 2>/dev/null | head -1)"
    printf '  derivedData  %s (%s)\n' "$DERIVED" "${derived_size:-empty}"
    echo

    log "code signing"
    local team; team="$(keychain_team || true)"
    if [[ -n "$team" ]]; then
        ok "identity: Apple Development, team ${team}"
    else
        warn "no Apple Development identity in the Keychain — signing will fail"
    fi
    local yml_team
    yml_team="$(awk '/^[[:space:]]+DEVELOPMENT_TEAM:/ {gsub(/["[:space:]]/, "", $2); print $2; exit}' "$IOS_DIR/project.yml" 2>/dev/null)"
    printf '  project.yml   DEVELOPMENT_TEAM: %s\n' "${yml_team:-(none)}"
    printf '  pbxproj       DEVELOPMENT_TEAM: %s\n' "$(project_team || echo '(none)')"
    local in_project; in_project="$(project_team || true)"
    if [[ -n "$in_project" && -n "$team" && "$in_project" != *"$team"* ]]; then
        warn "the project names a different team (${in_project}) than your certificate (${team})"
        note "this script passes the Keychain team on the command line, so it cannot bite you here"
    fi
    echo

    log "provisioning profiles"
    local found=0
    for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" \
               "$HOME/Library/MobileDevice/Provisioning Profiles"; do
        [[ -d "$dir" ]] || continue
        for profile in "$dir"/*.mobileprovision; do
            [[ -f "$profile" ]] || continue
            found=1
            local expiry
            expiry="$(security cms -D -i "$profile" 2>/dev/null | plutil -extract ExpirationDate raw -o - - 2>/dev/null || echo '?')"
            printf '  %s  expires %s\n' "$(basename "$profile" | cut -c1-8)…" "$expiry"
            if [[ "$expiry" != "?" ]]; then
                local days
                days="$(( ( $(date -j -f '%Y-%m-%dT%H:%M:%SZ' "$expiry" +%s 2>/dev/null || echo 0) - $(date +%s) ) / 86400 ))"
                (( days < 0 )) && warn "  ^ expired ${days#-} days ago — rebuild and reinstall"
                (( days >= 0 && days <= 3 )) && warn "  ^ expires in ${days} day(s) — free Apple ID profiles last 7 days"
            fi
        done
    done
    (( found )) || warn "no provisioning profiles found — connect the iPhone and build once in Xcode"
    echo

    log "devices"
    local udid; udid="$(physical_device_udid || true)"
    if [[ -n "$udid" ]]; then ok "iPhone connected: $udid"; else note "no physical iPhone connected (simulator only)"; fi
    note "simulators: $(xcrun simctl list devices available 2>/dev/null | grep -c 'iPhone' || echo 0) iPhone(s) available"
    echo

    log "project state"
    if project_is_stale; then warn "project.yml is newer than project.pbxproj — run: scripts/ios.sh gen"; else ok "project is up to date"; fi
}

cmd_gen() { gen_if_needed "--force"; }

cmd_build() {
    gen_if_needed
    xcodebuild_quiet "simulator build" -project "$PROJECT" -scheme "$SCHEME" \
        -destination "generic/platform=iOS Simulator" \
        -configuration "$CONFIG" -derivedDataPath "$DERIVED" \
        build CODE_SIGNING_ALLOWED=NO
}

cmd_run() {
    local stream_logs=0
    [[ "${1:-}" == "--logs" ]] && stream_logs=1
    cmd_build
    local app; app="$(sim_app_path)"
    [[ -d "$app" ]] || die "app not found at $app"

    log "booting $SIM"
    xcrun simctl boot "$SIM" 2>/dev/null || true
    xcrun simctl bootstatus "$SIM" -b >/dev/null 2>&1 || true
    xcrun simctl install "$SIM" "$app"
    ok "installed"
    xcrun simctl launch --terminate-running-process "$SIM" "$BUNDLE_ID"
    ok "launched"

    if (( stream_logs )); then
        log "streaming logs (ctrl-c to stop)"
        xcrun simctl spawn "$SIM" log stream --level debug \
            --predicate 'processImagePath CONTAINS "SleepTracker"' --style compact
    fi
}

cmd_device() {
    gen_if_needed
    local udid; udid="$(physical_device_udid || true)"
    [[ -n "$udid" ]] || die "no iPhone connected — plug it in, unlock it, trust this Mac"
    local team; team="$(keychain_team || true)"
    [[ -n "$team" ]] || die "no signing identity in the Keychain"

    log "building for device $udid (team $team)"
    # -allowProvisioningUpdates lets Xcode refresh the 7-day profile instead of
    # failing with "no profiles for this device".
    xcodebuild_quiet "device build (team $team)" -project "$PROJECT" -scheme "$SCHEME" \
        -destination "id=$udid" -configuration "$CONFIG" -derivedDataPath "$DERIVED" \
        DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates build

    local app; app="$(device_app_path)"
    [[ -d "$app" ]] || die "app not found at $app"

    log "installing"
    xcrun devicectl device install app --device "$udid" "$app" >/dev/null
    ok "installed"

    log "launching with console attached (this prints why a launch fails)"
    xcrun devicectl device process launch --console --terminate-existing --device "$udid" "$BUNDLE_ID" || {
        warn "launch failed — the reason is in the output above"
        note "typical causes: expired profile (see 'scripts/ios.sh doctor'), untrusted developer, or a crash trace"
        exit 1
    }
}

cmd_symbols() {
    ensure_xcodegen # not strictly needed, but the repo should be usable
    local bin; bin="$DERIVED/check-symbols"
    mkdir -p "$DERIVED"
    log "checking SF Symbol names"
    swiftc -O -o "$bin" "$REPO_ROOT/scripts/check-symbols.swift"
    local names; names="$(grep -rhoE '(systemImage|systemName): "[^"]+"' "$IOS_DIR/SleepTracker" \
        | sed 's/.*: "//; s/"$//' | sort -u)"
    local count; count="$(wc -l <<<"$names" | tr -d ' ')"
    # Deliberate word splitting: one symbol name per argument.
    # shellcheck disable=SC2086
    if "$bin" $names; then
        ok "$count symbol names resolve"
    else
        die "unknown SF Symbol name(s) above — the icon renders blank and Xcode logs it at runtime"
    fi
}

cmd_clean() {
    log "removing $DERIVED"
    rm -rf "$DERIVED"
    ok "cleaned"
}

# The upload button once crashed the app because a refactor made `perform` call
# itself. No build catches that - only a request does. This compiles the real
# APIClient.swift and drives every route it has.
cmd_smoke() {
    local url="http://127.0.0.1:8001"
    local clip=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --url)  url="${2:-}"; shift 2 ;;
            --clip) clip="${2:-}"; shift 2 ;;
            *) die "unknown argument '$1' — see scripts/ios.sh help" ;;
        esac
    done
    if [[ -z "$clip" ]]; then
        clip="$(find "$REPO_ROOT/storage" -name '*.m4a' -size +10k 2>/dev/null | head -1 || true)"
        [[ -n "$clip" ]] || die "no clip found in storage/ — pass --clip <file.m4a>"
        note "using clip $clip"
    fi

    local bin="$DERIVED/api-smoke"
    mkdir -p "$DERIVED"
    log "compiling the smoke harness against the delivered APIClient"
    swiftc -parse-as-library -O -o "$bin" \
        "$REPO_ROOT/scripts/api-smoke.swift" \
        "$REPO_ROOT/scripts/api-smoke-keychain.swift" \
        "$IOS_DIR/SleepTracker/Services/APIClient.swift" \
        "$IOS_DIR/SleepTracker/Services/APIClient+AI.swift" \
        "$IOS_DIR/SleepTracker/Services/LLMSettings.swift" \
        "$IOS_DIR/SleepTracker/Models/SleepSession.swift" \
        || die "harness does not compile — that alone is a real failure"

    log "running against $url"
    "$bin" --url "$url" --clip "$clip"
}

case "${1:-help}" in
    doctor)  cmd_doctor ;;
    gen)     cmd_gen ;;
    build)   cmd_build ;;
    run)     shift; cmd_run "${1:-}" ;;
    device)  cmd_device ;;
    symbols) cmd_symbols ;;
    smoke)   shift; cmd_smoke "$@" ;;
    clean)   cmd_clean ;;
    -h|--help|help) usage ;;
    *) die "unknown command '$1' — try: scripts/ios.sh help" ;;
esac
