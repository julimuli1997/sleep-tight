#!/usr/bin/env bash
# Runs every logic harness that does not need a simulator.
#
# `scripts/ios.sh build` proves the app compiles. This proves the parts whose arithmetic
# *is* the feature still do what the README says: the event economy, the noise floor, the
# egress whitelist and the reply validator. All four are deliberately framework-free, so
# they compile with plain swiftc and run in a second.
#
# The last one is shell, not Swift: `scripts/verify-doctor-guard.sh` runs the real
# `ios.sh doctor` against a throwaway stale copy, because a broken glob there is
# invisible to every compile-time check and costs a whole debugging round.
#
#     scripts/check.sh              # all of them
#     scripts/check.sh economy      # just the ones whose name matches
#
# Exit code is 0 only when every harness prints ALL PASS and every shell check exits 0.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

OUT="${TMPDIR:-/tmp}/sleep-tight-checks"
mkdir -p "$OUT"
passed=0
failed=0
filter="${1:-}"

run() {
    local name="$1"
    shift
    if [[ -n "$filter" && "$name" != *"$filter"* ]]; then
        return
    fi
    printf '==> %s\n' "$name"
    if ! swiftc -parse-as-library -O -o "$OUT/$name" "$@" >"$OUT/$name.log" 2>&1; then
        printf '    COMPILE FAILED — log: %s\n' "$OUT/$name.log"
        sed -n '1,25p' "$OUT/$name.log"
        failed=$((failed + 1))
        return
    fi
    if "$OUT/$name"; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
    fi
    printf '\n'
}

# Shell checks have nothing to compile — the script either exits 0 or it does not.
# They report their own assertions, so there is no ALL PASS line to grep for.
run_shell() {
    local name="$1"
    shift
    if [[ -n "$filter" && "$name" != *"$filter"* ]]; then
        return
    fi
    printf '==> %s\n' "$name"
    if "$@"; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
    fi
    printf '\n'
}

run economy \
    scripts/verify-event-economy.swift \
    ios/SleepTracker/Services/EventEconomy.swift

run noise-floor \
    scripts/verify-noise-floor.swift \
    ios/SleepTracker/Services/NoiseFloorEstimator.swift

run payload \
    scripts/verify-payload-sanitize.swift \
    ios/SleepTracker/Services/PayloadBuilder.swift \
    ios/SleepTracker/Services/LLMSettings.swift \
    ios/SleepTracker/Services/AudioFeatures.swift \
    ios/SleepTracker/Models/SleepSession.swift

run analysis-parse \
    scripts/verify-analysis-parse.swift \
    ios/SleepTracker/Services/AnalysisEngine.swift \
    ios/SleepTracker/Services/ProviderClient.swift \
    ios/SleepTracker/Services/TransportPolicy.swift \
    ios/SleepTracker/Services/RequestBudget.swift \
    ios/SleepTracker/Services/PayloadBuilder.swift \
    ios/SleepTracker/Services/LLMSettings.swift \
    ios/SleepTracker/Services/AudioFeatures.swift \
    ios/SleepTracker/Services/ClipLocator.swift \
    ios/SleepTracker/Services/AppPaths.swift \
    ios/SleepTracker/Services/LocalSettings.swift \
    ios/SleepTracker/Services/KeychainHelper.swift \
    ios/SleepTracker/Services/StableHash.swift \
    ios/SleepTracker/Models/SleepSession.swift

# The sleep score is a pure function over the chart summary, so it needs exactly the
# two files that define its input types — no session, no files, no simulator.
run score \
    scripts/verify-sleep-score.swift \
    ios/SleepTracker/Services/SleepScore.swift \
    ios/SleepTracker/Models/SleepStage.swift

# The sync hash is the idempotency key: it must not move when an array is
# reordered, and it must move when content changes.
run sync-hash \
    scripts/verify-sync-hash.swift \
    ios/SleepTracker/Services/SyncAPI.swift \
    ios/SleepTracker/Services/AuthAPI.swift \
    ios/SleepTracker/Services/ServerConfig.swift \
    ios/SleepTracker/Models/SleepSession.swift \
    ios/SleepTracker/Services/AudioFeatures.swift \
    ios/SleepTracker/Services/ClipLocator.swift \
    ios/SleepTracker/Services/AppPaths.swift

# Premium is a decision, not a network call: which entitlement id counts, whether sync is
# blocked, which order the paywall shows products in and which of its four states is on
# screen. All pure, so this runs without a RevenueCat account or a simulator. The sandbox
# proof (does the dashboard really grant `sleep_tight_pro`) is not covered here.
run entitlement \
    scripts/verify-entitlement-policy.swift \
    ios/SleepTracker/Services/EntitlementPolicy.swift

# Server analysis result -> local SessionAnalysis: envelope, ISO dates, and the
# payload-index -> local-event-id citation mapping.
run analysis-mapping \
    scripts/verify-analysis-mapping.swift \
    ios/SleepTracker/Services/AnalysisAPI.swift \
    ios/SleepTracker/Services/AuthAPI.swift \
    ios/SleepTracker/Services/AuthSessionStore.swift \
    ios/SleepTracker/Services/AuthStore.swift \
    ios/SleepTracker/Services/KeychainHelper.swift \
    ios/SleepTracker/Services/ServerConfig.swift \
    ios/SleepTracker/Services/AnalysisEngine.swift \
    ios/SleepTracker/Services/ProviderClient.swift \
    ios/SleepTracker/Services/TransportPolicy.swift \
    ios/SleepTracker/Services/RequestBudget.swift \
    ios/SleepTracker/Services/PayloadBuilder.swift \
    ios/SleepTracker/Services/LLMSettings.swift \
    ios/SleepTracker/Services/AudioFeatures.swift \
    ios/SleepTracker/Services/ClipLocator.swift \
    ios/SleepTracker/Services/AppPaths.swift \
    ios/SleepTracker/Services/LocalSettings.swift \
    ios/SleepTracker/Services/StableHash.swift \
    ios/SleepTracker/Models/SleepSession.swift

# The score's consistency term reads a window of nights that the *store* chooses, so the
# choice is asserted too: backwards only, seven nights at most, one to sixteen hours each,
# a fortnight of lookback, and a midpoint that is local clock time rather than UTC.
run score-window \
    scripts/verify-score-window.swift \
    ios/SleepTracker/Services/InsightsStore.swift \
    ios/SleepTracker/Services/SleepScore.swift \
    ios/SleepTracker/Services/SleepPhaseEstimator.swift \
    ios/SleepTracker/Services/JSONFileStore.swift \
    ios/SleepTracker/Services/AppPaths.swift \
    ios/SleepTracker/Services/StableHash.swift \
    ios/SleepTracker/Services/MorningNoteStore.swift \
    ios/SleepTracker/Models/SleepSession.swift \
    ios/SleepTracker/Models/SleepStage.swift \
    ios/SleepTracker/Services/AudioFeatures.swift

# The retention harness owns its own root directory (it must not touch the real clip
# library), which is why it takes five files and a @MainActor main.
run retention \
    scripts/verify-sound-retention.swift \
    ios/SleepTracker/Services/AudioClipStore.swift \
    ios/SleepTracker/Services/ClipLocator.swift \
    ios/SleepTracker/Services/AppPaths.swift \
    ios/SleepTracker/Models/SleepSession.swift \
    ios/SleepTracker/Services/AudioFeatures.swift

# A deleted night must leave nothing readable. `AnalysisStore.delete` shipped with zero
# call sites, so the analysis file and its payload snapshot outlived the row it belonged
# to; clips were removed by a path iOS invalidates on reinstall. This harness runs the
# real purge against a temporary tree, injects an undeletable file and retries it.
run purge \
    scripts/verify-session-purge.swift \
    ios/SleepTracker/Services/SessionPurge.swift \
    ios/SleepTracker/Services/ClipLocator.swift \
    ios/SleepTracker/Services/AppPaths.swift \
    ios/SleepTracker/Models/SleepSession.swift \
    ios/SleepTracker/Services/AudioFeatures.swift

# Where a credential may go, and where a night may go. The end-to-end proof is
# `scripts/verify-credential-transport.py` (needs a signed build and a booted simulator);
# this one covers the classification, including the `[::1]` form a URL stub cannot
# produce and the `.local` name that must *not* count as local.
run transport \
    scripts/verify-transport-policy.swift \
    ios/SleepTracker/Services/TransportPolicy.swift

# The bar's clearance is arithmetic, so the arithmetic is testable. The geometry still
# needs a capture (SwiftUI applying the inset is not observable from a unit test), but a
# capture that disagrees with these numbers is a layout bug, not a wrong constant.
run clearance \
    scripts/verify-bar-clearance.swift \
    ios/SleepTracker/Services/BarClearance.swift

# One analysis run, two requests, ninety seconds — and `Retry-After` as a floor, not a
# suggestion. The network proof is `scripts/verify-provider-resilience.py` (stub + signed
# build); this pins the arithmetic and both header forms, including the HTTP-date one.
run request-budget \
    scripts/verify-request-budget.swift \
    ios/SleepTracker/Services/RequestBudget.swift

# One analysis per night, and the file is the memory. The graph row and the guarded
# entry point both read the stored analysis, so a repeat must come back with the stored
# result before anything is enriched or sent — and a forced re-run must replace that
# file behind the same in-flight guard. This drives the real gate and the real store
# against a temporary tree with a spy in the provider's place. The row itself still
# needs a capture; this pins the rule behind it.
run analysis-one-shot \
    scripts/verify-analysis-one-shot.swift \
    ios/SleepTracker/Services/AnalysisOneShot.swift \
    ios/SleepTracker/Services/AnalysisStore.swift \
    ios/SleepTracker/Services/JSONFileStore.swift \
    ios/SleepTracker/Services/AnalysisEngine.swift \
    ios/SleepTracker/Services/ProviderClient.swift \
    ios/SleepTracker/Services/TransportPolicy.swift \
    ios/SleepTracker/Services/RequestBudget.swift \
    ios/SleepTracker/Services/PayloadBuilder.swift \
    ios/SleepTracker/Services/LLMSettings.swift \
    ios/SleepTracker/Services/AudioFeatures.swift \
    ios/SleepTracker/Services/ClipLocator.swift \
    ios/SleepTracker/Services/AppPaths.swift \
    ios/SleepTracker/Services/LocalSettings.swift \
    ios/SleepTracker/Services/KeychainHelper.swift \
    ios/SleepTracker/Services/StableHash.swift \
    ios/SleepTracker/Models/SleepSession.swift

# The widget is a bridge, not a screen: a snapshot the app writes, a command the widget
# writes, and a palette the extension mirrors. Every one of those fails silently — a
# renamed key or a fourth phase still draws a tile, just a wrong one — so the shapes,
# the wire format and the mirrored colours are asserted here rather than eyeballed.
# The half that needs a device (does the keychain item reach the extension) is
# `-widget.probe YES`, see docs/widget.md §6.
run widget-bridge \
    scripts/verify-widget-bridge.swift \
    ios/Shared/WidgetShared.swift \
    ios/Shared/WidgetCopy.swift \
    ios/SleepTracker/Models/SleepSession.swift \
    ios/SleepTracker/Models/SleepStage.swift \
    ios/SleepTracker/Services/SleepScore.swift \
    ios/SleepTracker/Services/AudioFeatures.swift

# A pill receives a *role*, never a colour: `PillResolver` returns fill, ink and border from
# one measured call, so a label cannot be painted in its own fill. This walks every
# appearance × Increase Contrast × rendering mode × role × custom hue and fails below the
# WCAG target. The expected numbers are the ones `docs/design/color/report.txt` prints — an
# independent implementation — not a second copy of the formula.
run contrast \
    scripts/verify-pill-contrast.swift \
    ios/Shared/ColorTokens.swift

# The appearance switch is one string in `UserDefaults` and the whole app's look hangs off
# it, so the ways it can fail are all silent: a wrong raw value paints the wrong scheme, a
# fallback that throws breaks the launch, and a key the widget can also read lets the
# extension disagree with the phone. Foundation-only, so no simulator — the SwiftUI/UIKit
# half is proved by the forced-appearance captures (`-app.appearance light` on a dark
# phone), see docs/DESIGN-color-and-contrast.md §15.
run appearance \
    scripts/verify-appearance.swift \
    ios/SleepTracker/Services/AppAppearance.swift

# "The tile must not jump when the night starts" is two claims, and both are arithmetic:
# `WidgetFrame` is one function of (family, tile size) with no state input, and `WidgetPublish`
# decides per family whether a snapshot change would change the pixels. The old card changed
# the moon's presence, the value's size and the pill's height on one start; the old publisher
# reloaded both families on every ten-minute heartbeat. `scripts/render-widget.swift` draws the
# stills; this asserts the numbers behind them against the approved sheet (`t_5dccc0df` §1).
run widget-frame \
    scripts/verify-widget-frame.swift \
    ios/Shared/WidgetFrame.swift \
    ios/Shared/WidgetPublish.swift \
    ios/Shared/WidgetShared.swift \
    ios/Shared/WidgetCopy.swift \
    ios/SleepTracker/Services/SleepScore.swift \
    ios/SleepTracker/Models/SleepStage.swift

# A manual transcript is paid for twice: the audio leaves the phone and the user waits.
# Three numbers behind that path are asserted here — the 40-second part boundaries, the
# 44-byte WAV header, and the cost sentence derived from the clip's own length — plus
# the merge that stops `enrich` from erasing a transcript that arrived while it ran.
# The redirect refusal and the reply cap are delegate properties, so they are proved by
# reading the code path (`ReplyGuard`) rather than by this harness.
run speech \
    scripts/verify-speech.swift \
    ios/SleepTracker/Services/SpeechTranscriptionService.swift \
    ios/SleepTracker/Services/TransportPolicy.swift \
    ios/SleepTracker/Services/PayloadBuilder.swift \
    ios/SleepTracker/Services/LLMSettings.swift \
    ios/SleepTracker/Services/AudioFeatures.swift \
    ios/SleepTracker/Models/SleepSession.swift \
    ios/SleepTracker/Services/RequestBudget.swift \
    ios/SleepTracker/Services/ProviderClient.swift \
    ios/SleepTracker/Services/LocalSettings.swift \
    ios/SleepTracker/Services/KeychainHelper.swift \
    ios/SleepTracker/Services/StableHash.swift \
    ios/SleepTracker/Services/AppPaths.swift

# The stale-copy guard in `doctor` is shell, so it cannot have a swiftc harness: a
# glob that misses "SleepTracker 2.xcodeproj" (or one that starts matching the real
# project) would keep every harness above green while the next build failure was
# diagnosed as "cannot find 'AppPaths' in scope" again. This one runs the command.
run_shell doctor-guard scripts/verify-doctor-guard.sh

# The entitlements are the security boundary: the app's private group must stay first
# and the widget must never list it, or the widget process can read the provider key.
run_shell widget-entitlements scripts/widget-entitlements.sh --check

printf '%s check(s) passed, %s failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
