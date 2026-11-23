# Insights: the night as a graph

One night, one chart, three layers on a shared time axis:

```
Awake ┤                                  ███
REM   ┤              ▒▒▒        ▒▒▒▒
Light ┤  ██████▒▒▒▒      ██████▒▒▒    ███▒▒▒
Deep  ┤        ████                ███
──────┼─────────────────────────────────────
Sound ┤   ● snore     ● talk    ✕ noise
───────┼─────────────────────────────────────
Move  ┤   ▁▂▇▇▂▁        ▁▇▇▂▁
└───────┴─────────────────────────────────────
   01:00        03:00        05:00       07:00
```

The tab is called **Insights**, the axis shows **absolute clock times**, the phases
are **awake / light / deep / REM**, and Apple Health is an **optional overlay**.

## The honest premise

This app has a 1 Hz accelerometer and the sounds the microphone heard. It has **no
EEG and no heart rate.** So:

* **Phases are inferred, not measured.** Actigraphy is a real, decades-old technique
  (movement plus time of night), but it mislabels *your* nights until it knows your
  phone's stillness. Every phase therefore carries a confidence, and the chart draws
  that confidence as fill opacity. A phase can never be read without it.
* **The graph's value is correlation, not diagnosis.** "Moved a lot and snored at
  03:20, then still until 06:30" is useful and true. "You were in REM" is a guess with
  a number attached — and the number is capped at 0.60, because deep and REM are both
  still and only the clock separates them.
* **A recording gap is drawn as a gap.** Missing samples become `unknown` segments,
  percentages are shares of *covered* time, and the gaps are listed under the chart.
  A chart that silently bridges missing data invents sleep.

## What is on screen

| Element | Behaviour |
| --- | --- |
| Phase bands | 4 levels; band position and axis label are the primary encoding, colour is secondary (readable with colour blindness) |
| Fill opacity | the segment's confidence, 0.30 → 0.92 |
| Sound row | one pin per event, coloured by type; pins closer than ~2.5 % of the visible span collapse into a count badge |
| Motion strip | downsampled to ≤ 360 bars, normalised **within the night**; hidden with the waveform button |
| Overview strip | the whole night in miniature; drag it to move the visible window |
| Cursor | drag horizontally on the chart; the card shows time, phase, confidence and the nearest sounds |
| Pin | tap plays the clip (the same `ClipPlaybackController` as History) |
| Count badge | tap zooms to that cluster |
| Zoom | `Night · 1 h · 30 m · 10 m`, plus pinch |
| Night switcher | chevrons and a menu, newest first; a running night is included and marked "recording" |
| Morning note | "Felt rested" / "Woke often", stored locally; it can only *lower* confidence |
| AI findings | chips jump to the cited event and highlight it (the citation is about a moment, so it works after the clip is gone too) |
| Apple Health | read-only overlay of Apple's stages, thin mint ticks over the estimate; off in this build |

Deep links: History → *View night graph* opens the tab at that night; a finding chip's
chart button opens it at that event.

## The estimator (`Services/SleepPhaseEstimator.swift`)

Deterministic, framework-free, no I/O — it takes plain values and returns plain values,
so the whole pipeline runs in a macOS harness.

1. **Bucket** 1 Hz samples into 30 s epochs: mean (trimmed by the highest sample),
   p95, burst count (`|a| − 1 > 0.15`, the same threshold the detector uses), density.
2. **Winsorise** each epoch's p95 at the night's own 99.5th percentile: one phone
   pickup is one or two epochs out of hundreds, so a 99th percentile would still be
   the spike.
3. **Baseline** — *your* stillness is the **stillest fifth** of the night, not its
   median. The median of a night that is half movement describes the movement; using
   it raised the resting level 4× on a mixed night. The value blends with a stored
   personal baseline (weight capped at 5 nights). A ratio outside 0.35…2.8 is treated
   as a **placement change** (mattress vs nightstand): reset, and say so in the UI.
4. **Label** epochs awake / light / still:
   * awake needs *sustained* movement — mean above the restless band, or ≥ 25 % of the
     samples moving;
   * a sharp shake alone is awake **unless** sound was happening within the epoch —
     a snore shakes the phone without waking the sleeper;
   * one sample out of thirty cannot lift an epoch (trimmed mean), so a pickup does not
     become a wake-up.
5. **Resolve still** into deep or REM by night progress and 90-minute cycles: deep
   clusters early, REM after the second cycle and toward morning; the first ten
   minutes after sleep onset are never deep.
6. **Smooth**: no phase shorter than 10 minutes (awake: 60 s) — short runs merge into
   their longer neighbour, so a turn-over does not produce a barcode.
7. **Confidence** per segment: 0.40 × density + 0.35 × distance from the decision
   boundary + 0.25 × duration, × baseline factor (1.0 with ≥ 3 nights, 0.85 with two,
   0.70 on the first), × 0.85 next to a gap, × 0.85 after "woke often",
   × 0.60 on a **low-signal night** (fewer than 3 movement bursts per hour: the cycles
   are invisible, so stillness alone is all there is).
   Caps: 0.85 for awake/light, **0.60 for deep/REM**.

The summary also counts **wake bouts** — awake stretches of five minutes or more — because
"woke four times" and "woke once for forty minutes" are different nights with the same
awake seconds. Shorter awake runs stay in the chart but are not counted as interruptions;
`nil` in `SleepStageSummary.awakeEpisodes` means *not counted*, never *none*.
`docs/sleep-score.md` says what the score does with them.

Everything the estimator needs is derived from the session; nothing is uploaded. The
prepared chart is cached per night in
`Application Support/SleepTracker/Insights/<session>.json` and deleted with the night.
`sessions.json` keeps the raw samples and does not grow.

**Measured on real data** (the 7-hour night of 8 Nov 2026, 24 155 samples, 32 events):
03:15–03:25 light, 03:25–06:45 deep, 07:05–07:45 REM, 08:29–09:59 REM, 09:59–10:14 gap;
deep 49 %, REM 32 %, light 18 %, awake 0 %. **One movement burst in the whole night** —
the first version claimed that at 0.59 average confidence, which was too much. It is now
flagged low-signal and drawn at 0.28–0.42, with a sentence on the card saying why. That
is the honest version of a night where the phone recorded stillness and almost nothing
else.

**A cached chart does not change when a later night improves the baseline** — the
baseline is snapshotted into the night it was computed for. The cache key is the
estimator version plus the session's shape, never the baseline.

## Verification

Synthetic nights are the only way to check the arithmetic — a real night cannot tell
you which of two explanations is right:

```bash
swiftc -parse-as-library -O -o /tmp/verify-phases \
  scripts/verify-phase-estimator.swift \
  ios/SleepTracker/Models/SleepStage.swift \
  ios/SleepTracker/Services/SleepPhaseEstimator.swift
/tmp/verify-phases      # 30 checks, exit 1 on failure
```

The checks cover: a scripted six-hour night reconstructed as deep/light/REM, coverage
without holes, no non-awake phase under 10 minutes, deep/REM confidence caps, the
placement reset, baseline-driven confidence, a 4 g pickup that must not erase an hour
of deep sleep, a snore-with-event versus the same shake without one, a 60-minute gap
that must stay a gap and leave the percentages alone, a night without data that claims
nothing, "woke often" lowering confidence, and a flicker night that must not become a
barcode.

Rendering was verified on a simulator with a seeded night (full-night chart, 10-minute
zoom, cursor card, highlight, a night with no motion data) and on the phone itself
(0.3.0 build 5, dark mode). **Gestures were not tapped** — `simctl` cannot send touches
and Simulator.app is absent — so pinch/scrub/tap are code-reviewed, not click-tested.

Three launch arguments make the interactive states reviewable without a finger (all
inert unless passed):

```bash
xcrun simctl launch booted com.julimuli1997.SleepTracker \
  -ui.tab insights -insights.probe YES -insights.probePlay YES
```

* `-ui.tab insights` starts in the tab (the simulator here is headless, so there is
  nothing to click).
* `-insights.probe YES` jumps to the first event: 10-minute window, highlighted rule,
  cursor card.
* `-insights.probePlay YES` also plays it, which opens the inline player.
* `-insights.layoutProbe YES` appends this page's real width to
  `Documents/insights-layout.log` (window, screen, text size, page width). It is how the
  citation-chip overflow below was found.

**A child wider than the screen stretches the whole page.** A finding that cited twenty
events put twenty chips in one non-wrapping `HStack`: the row's ideal width was 862 pt,
the SwiftUI stack grew to 862 pt on a 402 pt screen, and every card — chart included —
was drawn centred and clipped on both edges. The simulator looked fine because the
seeded night had no analysis. Chips are now capped at four plus a `+N`; the measurement
that proved it (page width 370 → 868 → 370) came from the layout probe, not from staring
at screenshots.

The whole page fits on a 13-inch iPad simulator, which is how the summary, the
cross-check card and the explainer were checked in one screenshot.

## Apple Health: read-only, opt-in, and switched off

HealthKit needs `com.apple.developer.healthkit`, and a free Apple ID does not grant it.
**Measured on this Mac:** the signed device build carries only
`application-identifier`, `com.apple.developer.team-identifier` and `get-task-allow` —

```bash
codesign -d --entitlements :- .build/ios/Build/Products/Debug-iphoneos/SleepTracker.app
```

An earlier version of this file claimed the opposite ("the profile carries it even on a
free Apple ID"); that claim did not survive the check and is the reason the capability is
now off rather than "wired in and switched on". The empty
`ios/SleepTight.healthkit.entitlements` stays in the repo as the placeholder: with a paid
team it needs `com.apple.developer.healthkit = true`, the `entitlements:` line back in
`ios/project.yml`, and `SleepTightHealthKitEnabled: true`. Until then:

* `ios/project.yml` has **no** `entitlements:` entry and `SleepTightHealthKitEnabled: false`.
* `Services/HealthSleepStages.swift` guards every call with
  `isEnabledInBuild && HKHealthStore.isHealthDataAvailable()`, so nothing reaches HealthKit.
* The **Cross-check** card says *"Apple Health is compiled in but not enabled in this
  build: the HealthKit entitlement needs a paid Apple developer account. The chart works
  without it."* — the feature is honest about its absence instead of hidden.

The tab shows a *Compare with Apple Health* toggle in the **Cross-check** card. Tapping
it asks for read access once; Apple's stages then appear as thin mint ticks **over** the
estimate, so the disagreement is visible in place. Nothing is uploaded and nothing is
written back to Health.

What was *not* verified: granting the permission and reading a real Apple Health night —
that needs a tap on a system sheet, which this setup cannot do. The toggle and the
availability path render (verified on an iPad simulator where the whole page fits); the
authorization handshake itself is exercised only by the user.

## Not done (and deliberately so)

* **No threshold tuning from the morning note.** The note is collected and lowers
  confidence, but it does not move any threshold — doing that honestly needs many
  labelled nights.
* **No phase claim for a night shorter than ~4 minutes of motion data** (it is one
  grey band and a sentence).
* **No cycle detection without movement.** A night with fewer than 3 bursts per hour is
  flagged low-signal and drawn paler rather than dressed up with invented cycles.
* **No swipe between nights.** A horizontal swipe on the chart is the scrub gesture;
  swiping the night away under the finger would be worse than chevrons.
* **No event icons inside the pins.** Pins are coloured dots; the type is named on the
  cursor card and in the player. Icons at pin size were unreadable.
