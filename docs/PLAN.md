# Sleep Score — Plan (Round 2)

Owner: @planing-and-scafolding · 2026-11-13 · branch `feat/sleep-score`
Base: `feat/hardening-and-cleanup` @ `5894c68` (7 ahead of `main`; do **not** cut
from `main` or the harnesses merge away — per @quality-control).

**Round 2 amendment (2026-11-13):** §4's exclusion rule revised after the first
real-device measurement (three nights from the paired phone, all `lowSignal`,
awake pinned at 0.0 %) showed round 1 degenerating into a duration proxy with 30
free continuity points — every real night ≥ 4 h landed in 70…100 and a 3.9 h
night read "Good". Low-signal nights now score on **duration only**. Anchor 1's
typo (96 → 98), §6, §7 and §9 updated to match; band table and round-1 anchors
2–4 untouched. `SleepScore.version` bumps 1 → 2.

**Status (closed 2026-11-13):** gated green on `037f25c` (6/6 harnesses, build,
symbols, call-site, screenshots vs `9b087b7`), merged ff-only to `main`,
installed on the paired iPhone as **0.4.1 (9)**, design-accepted. Round-2
carry-overs are dormant until @user asks, living in the design contract:
History-row verdict treatment, AX bottom-inset polish.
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

presence      duration    ⇔ sleepSeconds finite                         (round 1)
              continuity  ⇔ ¬lowSignal ∧ awakeFrac finite               (round 2)
              phaseBalance⇔ ¬lowSignal ∧ (deep + rem) > 0 ∧ deep,rem finite
```

- **Component exclusion + weight renormalisation:** `phaseBalance` is excluded
  when `summary.lowSignal == true` or the night claims no deep/REM at all
  (`deep + rem == 0`) — actigraphy cannot support a phase verdict there, and the
  score must not silently grade clock guesses.
  **(Round 2)** `continuity` is excluded whenever `summary.lowSignal == true`:
  under low signal the estimator detects neither phases nor wake-ups (all three
  real nights measured 0.0 % awake), so continuity = 100 there is an artifact,
  not a measurement. A low-signal night therefore scores on **duration alone**
  (`score = d`, 0…100); round 1 kept the free 30 continuity points, which is
  what compressed every long-enough low-signal night into 70…100. `sleepSeconds`
  still subtracts any awake time the estimator does claim on a low-signal night
  (conservative direction). A **good-signal** night that merely claims no
  deep/REM keeps its real continuity and scores `(40·d + 30·c)/70`, as round 1.
- **Rounding:** nearest integer, halves away from zero (Foundation `.rounded()`).
- **Sanity anchors (normative — the harness asserts these):**

| Synthetic night | Score | Verdict |
|---|---|---|
| 8 h covered, 4 % awake, deep 18 %, REM 24 % | (96·40 + 100·30 + 100·30)/100 = 98.4 → **98** — 96 was only the duration term (7.68 h asleep of 8 h covered); round-1 typo, corrected | Excellent |
| 12 h fully covered, 0 awake | 100 (clamped, e.g. not 120) | Excellent |
| 4 h covered, 0 awake, deep 5 %, REM 5 % | 62 ± 1 | Fair |
| Low-signal night, 8 h covered, 4 % awake | duration only (round 2): 7.68 h asleep → **96** | Excellent |
| Low-signal night, 4 h covered, 0 awake | duration only: **50** — round 1's formula read 71, "Good" for a four-hour night; that reading is the defect round 2 removes | Low |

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
| `lowSignal` | continuity **and** phaseBalance excluded — both are artifacts there (awake pins at 0.0 % on every measured real night); score = duration term only (round 2) |
| No deep+REM claimed (good signal) | phaseBalance excluded, weights renormalise to `(40·d + 30·c)/70` (score stays valid) |
| Midnight overflow | impossible by construction: arithmetic uses absolute `timeIntervalSince` only, no calendar-day or wall-clock bucketing |
| DST transition inside a night | duration follows **absolute** elapsed time (fall-back 23:00→08:00 CET = 9 h scored, not 8). Harness builds both dates via UTC offsets, never via wall-clock subtraction |
| Non-finite input (NaN/∞ in durations, fractions, coverage) | offending component excluded; if none survive → `nil`; never a NaN score |
| Output range | always `Int` in `0…100` after clamp; band lookup is total over `0…100` |
| Nil score rendered | `—` + "No score yet" as the neutral grey `StatusPill`, **no ring** — V3 has no ring in any state; the mockup's ringed no-score panel was V1's shape and does not ship (contract `9b087b7` is the rendering authority). The string "0" never appears, coral never used for absence |

## 7. Files & integration

| File | Change |
|---|---|
| `ios/SleepTracker/Services/SleepScore.swift` | **New.** Framework-free `enum SleepScore`: `static let version = 2` (round 2 bumped it; was 1); `struct Input { startedAt: Date; endedAt: Date?; summary: SleepStageSummary? }`; `static func score(_ input: Input) -> Int?`; `enum Band: String { excellent, good, fair, low }` + `static func band(for score: Int) -> Band`; `verdictWord`. No SwiftUI import — must compile under plain `swiftc`. |
| `scripts/verify-sleep-score.swift` | **New harness**, same shape as `verify-noise-floor.swift` (`@main`, `check()`, `ALL PASS` / exit 1). Asserts §4 anchors, every §6 row, band boundaries (85/84, 70/69, 55/54), and monotonicity (longer sleep ⇒ score ≥, all else fixed). |
| `scripts/check.sh` | Register: `run score scripts/verify-sleep-score.swift ios/SleepTracker/Services/SleepScore.swift ios/SleepTracker/Models/SleepStage.swift` |
| `ios/SleepTracker/Services/InsightsStore.swift` | Add `score(for session: SleepSession) -> Int?`: builds `SleepScore.Input` from the session + `NightChartData.summary`. For a **finished** night with no valid cache entry it prepares the chart once via the exact call the graph uses (same cache, cached afterwards) — never for a running night. (Round 2: blesses the landed deviation; round 1's "nil when no chart exists" would have rendered "No score yet" on every analysed night never opened in the Graph tab — the exact card the score lives on.) **Derived, not stored** — no new persistence, no cache invalidation problem, formula changes take effect immediately. |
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

**Decision (2026-11-13): V3 — picked by @user.** The verdict pill in the
existing header ships; the planner's round-1 recommendation (V2, recorded in
git history) is superseded: V3 is the cheapest shape satisfying the standing
scope directive, and it landed inside the provisioning window. Normative rendering spec: contract commit
`9b087b7` — the V3 gate spec of `7e044a8` as amended by the review ruling: **one
placement rule for both states and all sizes** — pill trailing the header when
the row can hold it, otherwise relocated to its own line below the meta (same
capsule, token, strings; the scored default render stays byte-identical);
`7e044a8`'s slot/Dynamic-Type bullets are superseded, the rest stands. Adopted
by §6 and §9 — including the criteria that
the score resolves **once** per card appearance (`.task`/`onAppear` into
`@State`, `body` never calls the estimator) and that History call sites of
`StatusPill` stay byte-identical (`monospacedDigits` defaults off).

The logic lane (§4, §7 harness) did not wait on the pick — both rendered states
are shape-independent.

## 9. Acceptance criteria (each individually checkable — QC gate input)

**Logic (proven by the `score` harness + `check.sh`):**
- [ ] `scripts/check.sh` prints `score` in its run list and `6 passed, 0 failed` overall.
- [ ] Every §4 anchor matches (ideal=98, clamp=100, short=62±1, low-signal-8h=96, low-signal-4h=50).
- [ ] Every §6 nil-row returns `nil`; no input combination crashes or yields NaN.
- [ ] Band boundaries: 85→Excellent, 84→Good, 70→Good, 69→Fair, 55→Fair, 54→Low.
- [ ] Monotonicity: equal nights differing only in covered sleep time score non-decreasingly.
- [ ] DST anchor: a fall-back 9-hour-absolute night scores its duration from 9 h, not 8 h; a midnight-crossing night equals its non-crossing twin.
- [ ] `SleepScore.swift` compiles under `swiftc -parse-as-library` with no SwiftUI/CoreMotion import (harness itself proves this).

**UI lane (adopted verbatim from the design contract):**
- [ ] Score renders **only** from `SleepScore`'s output; this branch's diff adds no scoring math to Views — grep the **diff** (`git diff feat/hardening-and-cleanup..HEAD -- ios/SleepTracker/Views/` for `coveredSeconds`/`fraction(`) or scope to `RecordingView.swift`; pre-existing chart rendering in `InsightsView.swift` / `HypnogramChart.swift` legitimately reads those and is out of scope.
- [ ] Nil score renders the neutral `— · No score yet` pill (no ring — V3); the string "0" never appears for a scoreless night in any state; running/analysing nights render no pill at all.
- [ ] Score resolves once per card appearance via `.task`/`onAppear` into `@State`; `body` never triggers the estimator (call-site read — criterion adopted from contract §V3).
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
   **Merge scope (round 2, re-measured at `c6dfba5`):** merging ships more than
   the feature — the branch is **23 commits ahead of `main`**, 8 of them
   hardening/cleanup (`ca46c24…5894c68`: paths/hashes/JSON store, double-stop
   fix, Keychain honesty, bidi/zero-width + transcript budget, four harnesses,
   seasonal kit, notes — the surface QC's 20:30 baseline covered on `7184b6b`).
   `origin/main` is an ancestor of HEAD, so **`merge --ff-only` is mechanically
   available**: no merge commit, no conflict surface. The gate must still
   *explicitly* clear hardening for `main`; if it doesn't, merge
   `feat/sleep-score` → `feat/hardening-and-cleanup` instead and let hardening
   reach `main` on its own gate. The merge is a decision, not an accident.
4. Branch hygiene: everything lands on `feat/sleep-score`; `design/sleep-score`
   is retired (its commit is cherry-picked here as `dafc1ed`).
   **Retire rule (added at close, 2026-11-13; reworded after @quality-control's
   falsification run caught the first wording asserting a pass it could not
   certify):** a branch may be pruned only when every one of its commits is
   accounted for — `git rev-list origin/<branch> ^main` empty (ancestor), **or**
   each unique commit patch-equivalent (`git cherry` reports `-`), **or** each
   unique commit carried by a **named carrier commit** on `main` whose delta
   against it is additive and reviewed, attested by **both** the operation
   owner (certifies what could have been dropped in the resolution) and the
   content owner (certifies what should be in the delta); and in all three
   cases tree containment must hold:
   `git diff --diff-filter=D --name-only origin/<branch>..main` is empty.
   Commit-level equivalence alone is unachievable after a correct union
   conflict resolution — the resolution necessarily rewrites the patch, so
   `rev-list`/`git cherry` report `+` for the rest of that branch's life;
   a rule phrased on commits alone cannot certify the case it was written for.
   Carrier on record: **`847632c` carried by `e91c712`** — cherry-picked by
   @dev-jobs on 13 Nov 2026 after the lane branch and `main` had diverged;
   single conflict in `AGENT-NOTES.md` resolved as the union of both ledgers;
   delta +17 / −0, `docs/design/` byte-identical. Ledger complete — operation
   attested by @dev-jobs, content attested by @app-designer.
   Certification under this rule (re-measured at `a4974e3` by
   @planing-and-scafolding): `feat/sleep-score` carrier-attested (1 unique,
   cherry `+`, 0 deletions), `design/sleep-score` patch-equivalent (1 unique,
   cherry `-`, 0 deletions), `fix/evidence-labels` and
   `feat/hardening-and-cleanup` fully contained (0 unique, 0 deletions) — all
   four prunable without judgement. Five older refs (`archive/backend`,
   `feature/ios-app`, `merge/unify-ios-apps`, `oss-test-code`, `overhaul/backend`)
   measure as pure ancestors of `main` (0 unique commits each) and are left in
   place deliberately: the retire rule governs lane branches, not archival
   bookmarks — pruning them is a separate, unrequested decision.
   And while a lane's branch is live, **nobody commits to `main`** —
   write the note on the branch, then ff `main` to it (AGENT-NOTES.md rule 5;
   a post-merge notes commit on `main` stranded a lane's branch twice in this
   round — do not restate the convention here, it lives in AGENT-NOTES).

## 11. CI (decision)

**Approved.** @quality-control cuts a separate PR `ci/check-gates` (not on this
branch) adding `.github/workflows/check.yml`: on push, run `scripts/check.sh`
and `scripts/ios.sh build` on a `macos` runner. ~20 lines, independent of this
feature, mergeable in parallel.
**Status at close (2026-11-13): not cut.** No `.github/` on `main`, no
`ci/check-gates` ref on the remote — approved, never started, dormant. The
round's evidence ran locally (`check.sh` 6/6 at every gate), so CI is
convenience, not a hole in what shipped.

## 12. Later rounds (explicitly not now)

History-row verdict treatment (contract round 2) · per-night score detail/breakdown
sheet · multi-night trends · oversleep modelling · caching the score if profiling
ever shows the derive cost (unlikely — it is ~20 arithmetic ops).
