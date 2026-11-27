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
# Harnesses that read the source tree find the root from here. `#filePath` is the relative
# path this script passes to swiftc, so a harness run from another directory (a reviewer
# re-running $TMPDIR/sleep-tight-checks/appearance) has no way to resolve it on its own.
export SLEEP_TIGHT_ROOT="$PWD"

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
    # Absolute source paths: `#filePath` is baked into the binary, and the two harnesses that
    # read the source tree resolve it at runtime. A relative path would tie them to the cwd
    # they are later *run* from, not the one they were compiled in.
    local sources=()
    local source
    for source in "$@"; do sources+=("$PWD/$source"); done
    if ! swiftc -parse-as-library -O -o "$OUT/$name" "${sources[@]}" >"$OUT/$name.log" 2>&1; then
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
    ios/SleepTracker/Models/SleepSession.swift

# The sleep score is a pure function over the chart summary, so it needs exactly the
# two files that define its input types — no session, no files, no simulator.
run score \
    scripts/verify-sleep-score.swift \
    ios/SleepTracker/Services/SleepScore.swift \
    ios/SleepTracker/Models/SleepStage.swift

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

# One analysis per night, and the file is the memory. The card's visibility and the
# guarded entry point both read the stored analysis, so a repeat must come back with the
# stored result before anything is enriched or sent — this drives the real gate and the
# real store against a temporary tree with a spy in the provider's place. The Sleep
# screen itself still needs a capture; this pins the rule behind it.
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

# The other half: the *screens* the value paints. Every literal colour in the fourteen
# views is either guarded by a `scheme ==` test or listed with a written reason; the two
# window/environment application points are asserted to be exactly one each; and the two
# tokens the switch's contrast defects were fixed with (`Theme.indigo`, `Theme.coralText`)
# are re-measured against the real `Surface.cardBase` from `ColorTokens.swift`.
run appearance-screens \
    scripts/verify-appearance-screens.swift \
    ios/Shared/ColorTokens.swift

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

# The stale-copy guard in `doctor` is shell, so it cannot have a swiftc harness: a
# glob that misses "SleepTracker 2.xcodeproj" (or one that starts matching the real
# project) would keep every harness above green while the next build failure was
# diagnosed as "cannot find 'AppPaths' in scope" again. This one runs the command.
run_shell doctor-guard scripts/verify-doctor-guard.sh

printf '%s check(s) passed, %s failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
