# Sleep Score — Plan (Round 1)

Owner: @planing-and-scafolding · 2026-11-13 · branch `feat/sleep-score`
Base: `feat/hardening-and-cleanup` @ `5894c68` (7 ahead of `main`; do **not** cut
from `main` or the harnesses merge away — per @quality-control).
Companion: `docs/design/sleep-score-contract.md` (UI lane, @app-designer) — its
acceptance criteria are adopted verbatim in §9.

This plan is the single source of truth for the feature: the score's definition,
its edge-case behaviour, the harness that proves it, and who does what. Numbers
in the design mockup were mock data; the tables below are final unless this file
is amended on this branch.

---

## 1. Goal

One headline number per analysed night — **0…100 or a visible absence** — rendered
on the existing analysis card, computed on-device from data the app already has.

**Non-goals (round 1):**

- No history-row treatment (round 2, designed separately — per contract §Placement).
- No multi-night trends, baselines, or "vs. your average" comparisons.
- No persistence, no schema change, no backend involvement (local-first stands).
- No acoustic event weighting (snore/talk counts already influence the phase
  estimate; weighting them again would double-count).
- No oversleep penalty. v1 rewards reaching 8 h and plateaus there.

## 2. What the score is — and what it must never be

A weighted sum of three independently measurable sub-scores of the *estimated*
night. Two honesty rules, non-negotiable:

1. **`nil` is a first-class output.** A missing score means "no usable estimate",
   rendered as `—` / "No score yet" — **never** as `0`, never coral. "No data"
   is not "slept badly" (contract, QC gate).
2. **The UI never computes or repairs a value.** Views consume
   `SleepScore.score(for:) -> Int?` and `SleepScore.band(for:) -> Band` as-is
   (contract §Source of truth).

## 3. Inputs (all already on hand)

| Input | Type | Source |
|---|---|---|
| Session start / end (absolute timestamps) | `Date?, Date?` | `SleepSession.startedAt/endedAt` |
| Phase durations, coverage, gaps, flags | `SleepStageSummary` | cached `NightChartData.summary` (via `InsightsStore`) |

Derived: `awake`, `deep`, `rem` fractions are taken **per covered time** via the
existing `summary.fraction(_:)` — never per session length, so a three-hour gap
cannot inflate phase percentages. `sleepSeconds = max(0, coveredSeconds − awakeSeconds)`.

No `SleepSession`, no files, no CoreMotion inside the score type — plain values
only, same discipline as `SleepPhaseEstimator.Input`.

## 4. Formula (final — implement verbatim)

```
sleepSeconds  = max(0, summary.coveredSeconds − summary.seconds(.awake))
duration      = 100 · min(1, sleepSeconds / 8h)                    weight 40
continuity    = 100 · clamp((0.25 − awakeFrac) / 0.20, 0, 1)       weight 30
                 awakeFrac = summary.fraction(.awake)
phaseBalance  = (deepCredit + remCredit) / 2                       weight 30
   deepCredit(f): f≤0→0 | 0<f<0.10→f/0.10 | 0.10…0.25→1 | 0.25<f<0.40→(0.40−f)/0.15 | ≥0.40→0   (×100)
   remCredit(f):  f≤0→0 | 0<f<0.18→f/0.18 | 0.18…0.30→1 | 0.30<f<0.45→(0.45−f)/0.15 | ≥0.45→0   (×100)
score         = round( Σ(w·c)/Σw )  over present components, clamped 0…100
```

- **Component exclusion + weight renormalisation:** `phaseBalance` is excluded
  when `summary.lowSignal == true` or the night claims no deep/REM at all
  (`deep + rem == 0`) — actigraphy cannot support a phase verdict there, and the
  score must not silently grade clock guesses. Weights of the remaining
  components renormalise (`score = (40·d + 30·c)/70`).
- **Rounding:** nearest integer, halves away from zero (Foundation `.rounded()`).
- **Sanity anchors (normative — the harness asserts these):**

| Synthetic night | Score | Verdict |
|---|---|---|
| 8 h covered, 4 % awake, deep 18 %, REM 24 % | 96 | Excellent |
| 12 h fully covered, 0 awake | 100 (clamped, e.g. not 120) | Excellent |
| 4 h covered, 0 awake, deep 5 %, REM 5 % | 62 ± 1 | Fair |
| Low-signal night, 8 h covered, 4 % awake | (96·40 + 100·30)/70 = 97.7 → **98** (phase excluded) | Excellent |

## 5. Band table (final — planner-owned per contract §Verdict bands)

| Score | Verdict | Colour |
|---|---|---|
| 85…100 | Excellent | `Theme.mint` |
| 70…84 | Good | `Theme.mint` |
| 55…69 | Fair | `Theme.goldInk` |
| 0…54 | Low | `Theme.coral` |

Excellent/Good share mint deliberately: the verdict **word** carries the
meaning, colour is the second encoding (same pattern as the hypnogram). No new
palette tokens.

## 6. Edge cases (specified behaviour — QC's gate list, all harness-covered)

| Case | Behaviour |
|---|---|
| `endedAt == nil` (still recording) | `nil` |
| `end ≤ start` (zero/negative duration) | `nil` |
| `summary == nil` (no analysis) | `nil` |
| `coveredSeconds ≤ 0` (estimator's degraded path) | `nil` |
| Coverage `< 0.5` of session length (gap-dominant) | `nil` — more than half the night unknown ⇒ no claim |
| Missing phases / no deep+REM, or `lowSignal` | phaseBalance excluded, weights renormalise (score stays valid) |
| Midnight overflow | impossible by construction: arithmetic uses absolute `timeIntervalSince` only, no calendar-day or wall-clock bucketing |
| DST transition inside a night | duration follows **absolute** elapsed time (fall-back 23:00→08:00 CET = 9 h scored, not 8). Harness builds both dates via UTC offsets, never via wall-clock subtraction |
| Non-finite input (NaN/∞ in durations, fractions, coverage) | offending component excluded; if none survive → `nil`; never a NaN score |
| Output range | always `Int` in `0…100` after clamp; band lookup is total over `0…100` |
| Nil score rendered | `—` + "No score yet", track-only ring; the string "0" never appears, coral never used for absence (contract) |

## 7. Files & integration

| File | Change |
|---|---|
| `ios/SleepTracker/Services/SleepScore.swift` | **New.** Framework-free `enum SleepScore`: `static let version = 1`; `struct Input { startedAt: Date; endedAt: Date?; summary: SleepStageSummary? }`; `static func score(_ input: Input) -> Int?`; `enum Band: String { excellent, good, fair, low }` + `static func band(for score: Int) -> Band`; `verdictWord`. No SwiftUI import — must compile under plain `swiftc`. |
| `scripts/verify-sleep-score.swift` | **New harness**, same shape as `verify-noise-floor.swift` (`@main`, `check()`, `ALL PASS` / exit 1). Asserts §4 anchors, every §6 row, band boundaries (85/84, 70/69, 55/54), and monotonicity (longer sleep ⇒ score ≥, all else fixed). |
| `scripts/check.sh` | Register: `run score scripts/verify-sleep-score.swift ios/SleepTracker/Services/SleepScore.swift ios/SleepTracker/Models/SleepStage.swift` |
| `ios/SleepTracker/Services/InsightsStore.swift` | Add `score(for session: SleepSession) -> Int?`: builds `SleepScore.Input` from the session + cached `NightChartData.summary` (nil when no chart exists). **Derived, not stored** — no new persistence, no cache invalidation problem, formula changes take effect immediately. |
| `ios/SleepTracker/Views/…` | UI per contract, **after @user picks V1/V2/V3** (see §8). Views hold zero scoring math. |
| Xcode project | `scripts/ios.sh gen` after adding files; verify with `ios.sh build`. |

Rationale for deriving in `InsightsStore`: the summary already lives in the
fingerprinted chart cache next to the analysis; the score is a pure function of
it. Storing a duplicate per night would buy nothing and create a stale-cache
surface (the same reason `SleepPhaseEstimator` bumps `version` instead of
trusting old output).

## 8. UI decision — one open pick

The contract fixes everything except the element's shape on the analysis card:

- **V1** — 48 pt ring replaces the card's header icon (least surface added)
- **V2** — 84 pt ring on its own row, "Sleep quality / <verdict>" (most presence)
- **V3** — verdict pill in the existing header (lightest touch)

**Planner's recommendation: V2.** The score is the app's headline metric; a
header pill undersells it, and V1's number fights the icon slot. V2 is one row —
the risk delta over V1 is trivial within this branch's scope. If the 48-hour
provisioning window (profile expires 15.11.) squeezes the merge, fall back to V1.

The logic lane (§4, §7 harness) does **not** wait on this pick — both rendered
states are shape-independent. **@user: one word — V1, V2 or V3.**

## 9. Acceptance criteria (each individually checkable — QC gate input)

**Logic (proven by the `score` harness + `check.sh`):**
- [ ] `scripts/check.sh` prints `score` in its run list and `6 passed, 0 failed` overall.
- [ ] Every §4 anchor matches (ideal=96, clamp=100, short=62±1, low-signal=98).
- [ ] Every §6 nil-row returns `nil`; no input combination crashes or yields NaN.
- [ ] Band boundaries: 85→Excellent, 84→Good, 70→Good, 69→Fair, 55→Fair, 54→Low.
- [ ] Monotonicity: equal nights differing only in covered sleep time score non-decreasingly.
- [ ] DST anchor: a fall-back 9-hour-absolute night scores its duration from 9 h, not 8 h; a midnight-crossing night equals its non-crossing twin.
- [ ] `SleepScore.swift` compiles under `swiftc -parse-as-library` with no SwiftUI/CoreMotion import (harness itself proves this).

**UI lane (adopted verbatim from the design contract):**
- [ ] Score renders **only** from `SleepScore`'s output; Views contain no scoring math (grep-verifiable: no arithmetic on phase data in Views).
- [ ] Nil score renders `—` + "No score yet"; the string "0" never appears for a scoreless night in any state.
- [ ] Verdict word + colour follow the band table; word and colour never disagree; unknown bands fall back to secondary styling, not coral.
- [ ] VoiceOver labels match the contract strings ("Sleep quality: 78. Good." / "Sleep quality: no score yet."); Dynamic Type up to AX5 keeps the element readable without clipping.
- [ ] The analysis card's other content (title, meta, Analyze button, error row) is unchanged; no other screen element is modified.

**Integration:**
- [ ] `scripts/ios.sh build` green on the simulator; `scripts/ios.sh symbols` still resolves.
- [ ] No change to `sessions.json` format, `AnalysisStore`, or the backend (diff shows none).

## 10. Work split & merge order

1. **@dev-jobs** (this branch): `SleepScore.swift` + `verify-sleep-score.swift` +
   `check.sh` registration + `InsightsStore.score(for:)`. Then the View for the
   picked shape, per contract. Run `scripts/check.sh` and `ios.sh gen; ios.sh build`.
2. **@user**: V1/V2/V3 pick (unblocks the View lane only).
3. **@quality-control**: full gate matrix on `feat/sleep-score` (5 existing
   harnesses + score + build + symbols), then merge to `main`, then
   `ios.sh device`. Note the provisioning profile expires **15.11.** — merge and
   device-install the same day.
4. Branch hygiene: everything lands on `feat/sleep-score`; `design/sleep-score`
   is retired (its commit is cherry-picked here as `dafc1ed`).

## 11. CI (decision)

**Approved.** @quality-control cuts a separate PR `ci/check-gates` (not on this
branch) adding `.github/workflows/check.yml`: on push, run `scripts/check.sh`
and `scripts/ios.sh build` on a `macos` runner. ~20 lines, independent of this
feature, mergeable in parallel.

## 12. Later rounds (explicitly not now)

History-row verdict treatment (contract round 2) · per-night score detail/breakdown
sheet · multi-night trends · oversleep modelling · caching the score if profiling
ever shows the derive cost (unlikely — it is ~20 arithmetic ops).
