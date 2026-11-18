#!/usr/bin/env bash
# =============================================================================
# iOS build helper — one command per job, no stale project, no stale team.
#
#   scripts/ios.sh doctor        what is installed, what is signed, what is connected
#   scripts/ios.sh doctor --check  same report, but exit 4 on a stale duplicate project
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

  doctor [--check]  toolchain, signing identity, team mismatch, profile expiry,
                    connected device, project staleness or stale copies — run this first
                    --check: exit 4 if a stale duplicate project exists (informational
                    otherwise, so a wrapper or CI can gate on the status alone)
  build             simulator build (persistent cache in .build/ios)
  run [--logs]      build + install + launch in the simulator
  device            build + install + launch on the connected iPhone
  console           attach to the running app's output (ctrl-c to detach)
  symbols           verify every SF Symbol name resolves
  version [args]    version number: show | bump minor|patch|major | set X.Y.Z
                    (scripts/version.sh; see docs/versioning.md)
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

# The team ID is the certificate's OU field. The parenthesised value in the CN
# ("Apple Development: name (XXXXXXXXXX)") is the individual's ID, not the team -
# parsing the CN produced a team with no Xcode account and broke the device build.
keychain_team() {
    local pem; pem="$(mktemp)"
    if ! security find-certificate -a -c "Apple Development" -p 2>/dev/null >"$pem"; then
        rm -f "$pem"
        return 1
    fi
    openssl x509 -noout -subject -in "$pem" 2>/dev/null \
        | grep -oE 'OU=[A-Z0-9]{10}' | cut -d= -f2 | head -1
    rm -f "$pem"
}

# Team of the newest unexpired provisioning profile for this bundle id. This is
# the team that can actually install on a device, which is not necessarily the
# team printed by the certificate.
profile_team_for() {
    local bundle="$1" dir file decoded team appid expiry
    local best_team="" best_expiry=""
    for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" \
               "$HOME/Library/MobileDevice/Provisioning Profiles"; do
        [[ -d "$dir" ]] || continue
        for file in "$dir"/*.mobileprovision; do
            [[ -f "$file" ]] || continue
            decoded="$(security cms -D -i "$file" 2>/dev/null)" || continue
            appid="$(plutil -extract Entitlements.application-identifier raw -o - - <<<"$decoded" 2>/dev/null || true)"
            [[ "$appid" == *"$bundle" ]] || continue
            expiry="$(plutil -extract ExpirationDate raw -o - - <<<"$decoded" 2>/dev/null || true)"
            team="$(plutil -extract TeamIdentifier.0 raw -o - - <<<"$decoded" 2>/dev/null || true)"
            [[ -n "$team" && -n "$expiry" ]] || continue
            if [[ -z "$best_expiry" || "$expiry" > "$best_expiry" ]]; then
                best_expiry="$expiry"
                best_team="$team"
            fi
        done
    done
    printf '%s' "$best_team"
}

project_team() {
    [[ -f "$PROJECT/project.pbxproj" ]] || return 0
    # Der Wert steht quoted in der pbxproj (`DEVELOPMENT_TEAM = "MGUHXFAC67";`),
    # weil ios.sh ihn nach dem Generieren stempelt — ein Muster ohne optionales
    # Anfuehrungszeichen meldet hier faelschlich "(none)".
    grep -oE 'DEVELOPMENT_TEAM = "?[A-Z0-9]+"?' "$PROJECT/project.pbxproj" \
        | sed -E 's/.*= "?([A-Z0-9]+)"?/\1/' | sort -u | paste -sd, -
}

project_is_stale() {
    [[ ! -f "$PROJECT/project.pbxproj" ]] && return 0
    [[ "$IOS_DIR/project.yml" -nt "$PROJECT/project.pbxproj" ]]
}

# iCloud ("Schreibtisch & Dokumente") drops conflict copies like
# "ios/SleepTracker 2.xcodeproj" next to the real project — the class of artefact
# .gitignore already names. Nothing in git points at them, so they are invisible
# until Xcode opens one: its file list is frozen at the day the copy was made, so
# every new source is "cannot find 'AppPaths' in scope". The number of red lines
# is not a measure of the damage — Xcode stops at the first failing compile
# batch, so the same copy reports 5, 18 or 52 errors on consecutive builds.
# Name the artefact, not its diagnostics.
stale_project_copies() {
    find "$IOS_DIR" -maxdepth 1 -type d -name 'SleepTracker [0-9]*.xcodeproj' -print 2>/dev/null | sort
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

# Physical devices only. `devicectl list devices` also lists simulators, and the
# discriminator is nested: hardwareProperties.reality is "physical" on a device
# and "simulated" on a simulator. deviceProperties has no reality key at all,
# which is why an earlier version of this function reported "no iPhone connected"
# while the phone was plugged in.
# Emits: identifier <tab> name <tab> os <tab> developerMode <tab> transport
physical_devices() {
    local out; out="$(mktemp)"
    if ! xcrun devicectl list devices --json-output "$out" --quiet >/dev/null 2>&1; then
        rm -f "$out"
        return 1
    fi
    python3 - "$out" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
for device in data.get("result", {}).get("devices", []):
    props = device.get("deviceProperties", {}) or {}
    conn = device.get("connectionProperties", {}) or {}
    hardware = device.get("hardwareProperties", {}) or {}
    if hardware.get("reality") != "physical":
        continue
    # A Mac is "physical" too, and "Designed for iPad" makes it a legal build
    # destination — which is how a disconnected iPhone turns into
    # "My Mac's macOS platform doesn't match SleepTracker.app's supported platforms"
    # instead of "no iPhone found". Only iOS-family hardware counts here.
    if hardware.get("deviceType") not in ("iPhone", "iPad"):
        continue
    print("\t".join([
        device.get("identifier", "?"),
        props.get("name", "?"),
        props.get("osVersionNumber", "?"),
        props.get("developerModeStatus", "unknown"),
        conn.get("transportType") or "?",
        conn.get("tunnelState") or "unknown",
    ]))
PY
    rm -f "$out"
}

physical_device_udid() {
    physical_devices 2>/dev/null | head -1 | cut -f1
}

# --- commands ---------------------------------------------------------------

cmd_doctor() {
    # Default stays informational and exits 0: doctor is run by hand, and a warning
    # is not a broken toolchain. `--check` is for wrappers — it turns the one
    # condition a caller can act on into a status code, and 4 rather than die's 1
    # keeps "stale copy found" distinguishable from "doctor itself failed".
    local mode="${1:-}"
    case "$mode" in
        ""|--check) ;;
        *) die "unknown doctor option '$mode' — try: scripts/ios.sh doctor [--check]" ;;
    esac

    log "toolchain"
    local derived_size
    derived_size="$(du -sh "$DERIVED" 2>/dev/null | cut -f1 || true)"
    printf '  xcode        %s\n' "$(xcodebuild -version 2>/dev/null | head -1)"
    printf '  xcodegen     %s\n' "$(xcodegen --version 2>/dev/null | head -1)"
    printf '  derivedData  %s (%s)\n' "$DERIVED" "${derived_size:-empty}"
    echo

    log "version"
    if [[ -x "$REPO_ROOT/scripts/version.sh" ]]; then
        # Same check version.sh does: a hand-edited project.yml is exactly how the
        # About row and the shipped build drift apart without anybody noticing.
        if "$REPO_ROOT/scripts/version.sh" check >/dev/null 2>&1; then
            ok "VERSION $(cat "$REPO_ROOT/VERSION") matches project.yml"
        else
            warn "$("$REPO_ROOT/scripts/version.sh" check 2>&1 | sed 's/^error //')"
        fi
    else
        warn "scripts/version.sh missing — the app cannot report its own version"
    fi
    echo

    log "code signing"
    local cert_team profile_team project_teams
    cert_team="$(keychain_team || true)"
    profile_team="$(profile_team_for "$BUNDLE_ID" || true)"
    project_teams="$(project_team || true)"
    if [[ -n "$cert_team" ]]; then
        ok "certificate  team $cert_team (from the certificate's OU)"
    else
        warn "no Apple Development certificate in the Keychain — signing will fail"
    fi
    if [[ -n "$profile_team" ]]; then
        ok "profile       team $profile_team for $BUNDLE_ID"
    else
        warn "no provisioning profile for $BUNDLE_ID — scripts/ios.sh device will ask Xcode to create one"
    fi
    printf '  project       DEVELOPMENT_TEAM: %s\n' "${project_teams:-(none)}"
    if [[ -n "$cert_team" && -n "$profile_team" && "$cert_team" != "$profile_team" ]]; then
        warn "certificate and profile disagree ($cert_team vs $profile_team)"
        note "the profile is stale; -allowProvisioningUpdates in 'device' replaces it"
    elif [[ -n "$cert_team" ]]; then
        ok "certificate and profile agree — 'device' can sign"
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
    local devices
    devices="$(physical_devices || true)"
    if [[ -n "$devices" ]]; then
        local id name os devmode transport
        while IFS=$'\t' read -r id name os devmode transport; do
            [[ -n "${id:-}" ]] || continue
            ok "$name — iOS $os via $transport (id $id)"
            if [[ "$devmode" != "enabled" ]]; then
                warn "  Developer Mode is off on $name — Settings → Privacy & Security → Developer Mode → on, then restart"
            fi
        done <<<"$devices"
    else
        note "no physical iPhone connected"
        note "plug it in with a cable, unlock it, tap 'Trust', enter the passcode"
    fi
    note "simulators: $(xcrun simctl list devices available 2>/dev/null | grep -c 'iPhone' || echo 0) iPhone(s) available"
    echo

    log "project state"
    if project_is_stale; then warn "project.yml is newer than project.pbxproj — run: scripts/ios.sh gen"; else ok "project is up to date"; fi
    local copies count=0
    while IFS= read -r copies; do
        [[ -n "$copies" ]] || continue
        count=$(( count + 1 ))
        warn "stale duplicate project: ${copies#"$REPO_ROOT"/}"
        note "frozen file list — building it reports 'cannot find <Type> in scope' for every newer source"
        note "open ios/SleepTracker.xcodeproj; move the copy out of ios/ (it is gitignored)"
    done < <(stale_project_copies)
    (( count )) || ok "no stale duplicate project in ios/"
    if [[ "$mode" == "--check" ]] && (( count > 0 )); then
        printf '%sfail%s %s stale duplicate project(s) in ios/ — move them out of ios/ and re-run\n' \
            "$R" "$N" "$count" >&2
        exit 4
    fi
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
    local line; line="$(physical_devices 2>/dev/null | head -1)"
    local udid; udid="$(printf '%s' "${line:-}" | cut -f1)"
    local tunnel; tunnel="$(printf '%s' "${line:-}" | cut -f6)"
    # Only "unavailable" is fatal: that is the device being gone. "disconnected" just
    # means no tunnel stands open right now, and xcodebuild/devicectl open one on
    # demand — treating it as an error blocked a perfectly installable locked phone.
    if [[ -z "$udid" ]] || [[ "$tunnel" == "unavailable" ]]; then
        if [[ -n "$udid" ]]; then
            warn "the iPhone is paired but unavailable (tunnel: $tunnel) — unlock it and re-seat the cable"
        else
            warn "no iPhone found"
        fi
        cat <<'CHECK' >&2
     1. plug the iPhone in with a cable (wireless pairing is not enough for install)
     2. unlock it and tap "Trust" on the phone, then enter the passcode
     3. Settings → Privacy & Security → Developer Mode → on (iOS 16+), then restart
     4. check the Mac sees it:  xcrun devicectl list devices --filter "reality = physical"
CHECK
        exit 1
    fi
    local team; team="$(keychain_team || true)"
    [[ -n "$team" ]] || die "no Apple Development certificate in the Keychain"
    local profile_team; profile_team="$(profile_team_for "$BUNDLE_ID" || true)"
    if [[ -n "$profile_team" && "$profile_team" != "$team" ]]; then
        warn "the existing profile is for team $profile_team, the certificate is $team — asking Xcode for a fresh one"
    fi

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

    log "launching"
    # --console waits until the app terminates, so it is not the default: it is
    # the fallback when the plain launch fails, and its own command otherwise.
    local launch_log="$DERIVED/launch.log"
    if xcrun devicectl device process launch --terminate-existing --device "$udid" "$BUNDLE_ID" >"$launch_log" 2>&1; then
        ok "running on the iPhone"
        return 0
    fi
    if grep -qi "unlock" "$launch_log"; then
        warn "the iPhone is locked — unlock it and run 'scripts/ios.sh device' again"
        note "the app is already installed, a second run only rebuilds what changed"
        return 1
    fi
    sed -n '1,25p' "$launch_log" >&2
    warn "launch failed — re-running with the console attached"
    xcrun devicectl device process launch --console --terminate-existing --device "$udid" "$BUNDLE_ID" || true
    note "typical causes: expired profile (scripts/ios.sh doctor), Developer Mode off, untrusted developer"
    return 1
}

# Attach to the app's stdout/stderr and the system log of the launch. Waits until
# the app exits (that is what --console does), so it is a separate command.
cmd_console() {
    local udid; udid="$(physical_device_udid || true)"
    [[ -n "$udid" ]] || die "no iPhone connected — see scripts/ios.sh help"
    log "attaching to $BUNDLE_ID on the device (ctrl-c to detach)"
    xcrun devicectl device process launch --console --terminate-existing --device "$udid" "$BUNDLE_ID"
}

cmd_symbols() {
    ensure_xcodegen # not strictly needed, but the repo should be usable
    local bin; bin="$DERIVED/check-symbols"
    mkdir -p "$DERIVED"
    log "checking SF Symbol names"
    swiftc -O -o "$bin" "$REPO_ROOT/scripts/check-symbols.swift"
    local names; names="$(grep -rhoE '(systemImage|systemName): "[^"]+"' "$IOS_DIR/SleepTracker" "$IOS_DIR/SleepTrackerWidget" \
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

case "${1:-help}" in
    doctor)  shift; cmd_doctor "${1:-}" ;;
    gen)     cmd_gen ;;
    build)   cmd_build ;;
    run)     shift; cmd_run "${1:-}" ;;
    device)  cmd_device ;;
    console) cmd_console ;;
    symbols) cmd_symbols ;;
    version) shift
             if [[ $# -eq 0 ]]; then "$REPO_ROOT/scripts/version.sh" show
             else "$REPO_ROOT/scripts/version.sh" "$@"; fi ;;
    clean)   cmd_clean ;;
    -h|--help|help) usage ;;
    *) die "unknown command '$1' — try: scripts/ios.sh help" ;;
esac
