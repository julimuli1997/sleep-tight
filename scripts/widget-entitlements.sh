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
#
# The app carries two groups: its own application-identifier group first (every
# app-owned secret, including the model provider key), then the shared group the widget
# needs for its non-secret snapshot and command. The widget carries only the shared
# group. Order matters: an item written without an explicit access group lands in the
# first group, so the private group must come first.
# =============================================================================
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_ENTITLEMENTS="$REPO_ROOT/ios/SleepTight.entitlements"
WIDGET_ENTITLEMENTS="$REPO_ROOT/ios/SleepTrackerWidget/SleepTrackerWidget.entitlements"
PRIVATE_SUFFIX="com.julimuli1997.SleepTracker"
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
    local path="$1" note="$2" applesignin="$3"
    shift 3
    local groups=("$@")
    local group
    {
        cat <<PLIST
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
PLIST
        for group in "${groups[@]}"; do
            printf '\t\t<string>%s</string>\n' "$group"
        done
        cat <<PLIST
	</array>
PLIST
        if [[ "$applesignin" == "yes" ]]; then
            cat <<PLIST
	<key>com.apple.developer.applesignin</key>
	<array>
		<string>Default</string>
	</array>
PLIST
        fi
        cat <<PLIST
</dict>
</plist>
PLIST
    } >"$path"
}

# First group in the array. Fixed-string grep, so a group name is never read as a regex.
first_keychain_group() {
    grep -F -A2 '<key>keychain-access-groups</key>' "$1" 2>/dev/null \
        | grep -F -m1 '<string>' \
        | sed -e 's/.*<string>//' -e 's/<\/string>.*//' || true
}

main() {
    local group private_group
    group="$(team_id).$GROUP_SUFFIX"
    private_group="$(team_id).$PRIVATE_SUFFIX"

    if [[ "${1:-}" == "--check" ]]; then
        local failed=0 first
        first="$(first_keychain_group "$APP_ENTITLEMENTS")"

        # The shared group must still reach both processes: it carries the widget bridge.
        for file in "$APP_ENTITLEMENTS" "$WIDGET_ENTITLEMENTS"; do
            if ! grep -Fq "<string>$group</string>" "$file" 2>/dev/null; then
                printf 'missing: %s does not carry %s\n' "${file#"$REPO_ROOT"/}" "$group" >&2
                failed=1
            fi
        done

        # The app must carry its own group, and it must be first.
        if ! grep -Fq "<string>$private_group</string>" "$APP_ENTITLEMENTS" 2>/dev/null; then
            printf 'missing: ios/SleepTight.entitlements does not carry %s\n' "$private_group" >&2
            failed=1
        fi
        if [[ "$first" == "$group" ]]; then
            printf 'wrong order: the app puts the shared group first; %s must come first\n' "$private_group" >&2
            failed=1
        elif [[ "$first" != "$private_group" ]]; then
            printf 'wrong order: the app puts %s first, expected %s\n' "${first:-<empty>}" "$private_group" >&2
            failed=1
        fi

        # The widget must not be able to read app-owned secrets.
        if grep -Fq "<string>$private_group</string>" "$WIDGET_ENTITLEMENTS" 2>/dev/null; then
            printf 'widget: %s must not list the private app-ID group %s\n' \
                "ios/SleepTrackerWidget/SleepTrackerWidget.entitlements" "$private_group" >&2
            failed=1
        fi

        # Sign in with Apple belongs to the app only. A signing profile that cannot
        # grant it rewrites the file to `<dict/>`; this gate is what makes that loud.
        if ! grep -Fq '<key>com.apple.developer.applesignin</key>' "$APP_ENTITLEMENTS" 2>/dev/null \
            || ! grep -F -A2 '<key>com.apple.developer.applesignin</key>' "$APP_ENTITLEMENTS" 2>/dev/null \
                | grep -Fq '<string>Default</string>'; then
            printf 'missing: ios/SleepTight.entitlements does not carry com.apple.developer.applesignin = Default\n' >&2
            failed=1
        fi
        if grep -Fq 'com.apple.developer.applesignin' "$WIDGET_ENTITLEMENTS" 2>/dev/null; then
            printf 'widget: the widget must not carry com.apple.developer.applesignin\n' >&2
            failed=1
        fi

        if (( failed )); then
            printf 'run: scripts/widget-entitlements.sh\n' >&2
            exit 1
        fi
        printf 'private group first in app; shared group present in both (%s, %s)\n' \
            "$private_group" "$group"
        return 0
    fi

    write_file "$APP_ENTITLEMENTS" \
        "Two keychain groups, private first. The app's own application-identifier group
	     holds every app-owned secret, including the model provider key; the widget is
	     not a member of it. The shared group carries only the widget snapshot and the
	     one pending press — nothing secret, nothing large. Sign in with Apple is an
	     app-only capability and must never reach the widget." \
        "yes" "$private_group" "$group"
    write_file "$WIDGET_ENTITLEMENTS" \
        "The same shared group as the app's second keychain group: that pairing is the
	     whole bridge. A widget extension cannot see the app's container, and this Mac's
	     team cannot provision an App Group (docs/widget.md §3), so one keychain item is
	     the channel. This target must never list the app's private group or the
	     Sign in with Apple capability." \
        "no" "$group"
    printf 'wrote app entitlements with %s (private, first) then %s; widget with %s\n' \
        "$private_group" "$group" "$group"
}

main "$@"
