#!/usr/bin/env bash
# =============================================================================
# Restores the app/widget keychain entitlement — the one line that turns the widget
# from decoration into a control.
#
#   scripts/widget-entitlements.sh          write both files
#   scripts/widget-entitlements.sh --check  exit 1 if either file lost the group
#
# Why this exists: Xcode owns these two files. On a signing run in which the target's
# provisioning profile cannot grant `keychain-access-groups`, `ProcessProductPackaging`
# rewrites the file to `<dict/>` — comments and all — and the build still succeeds.
# The widget then reads a keychain space the app never wrote, which presents as "the
# tile never updates", not as a build error. Measured on this Mac 2026-11-18: both
# files were emptied by a signing run while `git status` showed nothing else wrong.
#
# So the file is not source of truth; this script is. It runs before a device build
# (scripts/ios.sh) and the gate (`scripts/check.sh`) asserts the group is still there.
#
# The group is `<TEAM>.com.julimuli1997.SleepTracker.shared`: the team is the OU of the
# Apple Development certificate, exactly like scripts/ios.sh derives it, because the
# parenthesised value in the certificate's CN is the individual's id, not the team.
# =============================================================================
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_ENTITLEMENTS="$REPO_ROOT/ios/SleepTight.entitlements"
WIDGET_ENTITLEMENTS="$REPO_ROOT/ios/SleepTrackerWidget/SleepTrackerWidget.entitlements"
GROUP_SUFFIX="com.julimuli1997.SleepTracker.shared"

team_id() {
    if [[ -n "${TEAM_ID:-}" ]]; then printf '%s' "$TEAM_ID"; return; fi
    local pem; pem="$(mktemp)"
    if security find-certificate -a -c "Apple Development" -p >"$pem" 2>/dev/null; then
        local team
        team="$(openssl x509 -noout -subject -in "$pem" 2>/dev/null \
            | grep -oE 'OU=[A-Z0-9]{10}' | cut -d= -f2 | head -1)"
        rm -f "$pem"
        [[ -n "$team" ]] && { printf '%s' "$team"; return; }
    else
        rm -f "$pem"
    fi
    # No certificate on this machine (CI, a fresh laptop): the value is stable for this
    # project and the entitlement is inert until it is signed anyway.
    printf '%s' "MGUHXFAC67"
}

write_file() {
    local path="$1" group="$2" note="$3"
    cat >"$path" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<!-- $note

	     Written by scripts/widget-entitlements.sh, not by hand: Xcode rewrites this file
	     to \`<dict/>\` on any signing run whose profile cannot grant the group. Edit the
	     script, then re-run it. -->
	<key>keychain-access-groups</key>
	<array>
		<string>$group</string>
	</array>
</dict>
</plist>
PLIST
}

main() {
    local group; group="$(team_id).$GROUP_SUFFIX"

    if [[ "${1:-}" == "--check" ]]; then
        local failed=0
        for file in "$APP_ENTITLEMENTS" "$WIDGET_ENTITLEMENTS"; do
            if ! grep -Fq "$group" "$file" 2>/dev/null; then
                printf 'missing: %s does not carry %s\n' "${file#"$REPO_ROOT"/}" "$group" >&2
                failed=1
            fi
        done
        if (( failed )); then
            printf 'run: scripts/widget-entitlements.sh\n' >&2
            exit 1
        fi
        printf 'keychain group present in both entitlements (%s)\n' "$group"
        return 0
    fi

    write_file "$APP_ENTITLEMENTS" "$group" \
        "One keychain item, shared with the widget: the snapshot of what the night is
	     doing and the one pending press. Nothing secret, nothing large — the audio and
	     the transcripts never leave the app's own container."
    write_file "$WIDGET_ENTITLEMENTS" "$group" \
        "The same group as the app's entitlements: that pairing is the whole bridge.
	     A widget extension cannot see the app's container, and this Mac's team cannot
	     provision an App Group (docs/widget.md §3), so one keychain item is the channel."
    printf 'wrote both entitlements with %s\n' "$group"
}

main "$@"
