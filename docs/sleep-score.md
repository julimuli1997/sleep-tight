# The sleep score (v3)

One headline number per analysed night, `0…100`, or an explicit absence. This note is
the specification; `ios/SleepTracker/Services/SleepScore.swift` is the implementation and
`scripts/verify-sleep-score.swift` is the executable proof of every number on this page.

```
score     = allowance × quality
allowance = 100 × min(1, sleepSeconds / 8 h)          "how much did I sleep"
quality   = Σ(weight × credit) / Σ weight             "how well did it go"   (0…1)
```

Both halves are computed from fields the app already measures — no stored copy, no
server, no model call. `SleepScore.Breakdown` returns the working: the allowance, every
surviving component with its credit and weight, the resulting quality and the score, so
a disputed number can be interrogated instead of guessed at.

## Why v2 was not good enough

v2 averaged three terms — duration (40), continuity (30), phase balance (30) — and every
term scored on its own. Two problems followed, and both were visible in the harness:

| night | v2 | v3 | what was wrong |
| --- | --- | --- | --- |
| 8 h covered, 4 % awake, good phases | 98 | 96 | v2 rounded a clean night to 98; the plateau is honest at 96 |
| 4 h, good signal, no phase claims | **71 · Good** | **50 · Low** | a night half the target length read "Good" because two saturated terms outvoted it |
| 8 h in bed, 30 % of it awake | 58 | 54 | both land in `Fair`; v2 got there through a 30-weight continuity term, v3 through allowance × quality |
| 8 h covered in a 5.2 h session (gap) | 79 | 58 | v2 credited duration over *covered* time only |

`docs/PLAN.md` §8.1 booked the first of these as v3's job and asked the design question:
*"what is the shortest session that deserves a verdict at all?"* The answer taken here is
**fifteen minutes of measured sleep** (below that: `nil`), plus the structural fix that
no amount of quality can lift a night above its duration allowance.

## The allowance

`100 × min(1, sleepSeconds / 8 h)`, where `sleepSeconds = coveredSeconds − awake`.

* **Sleep, not time in bed.** A night where you lay awake for two hours slept less.
* **8 h is a plateau, not a peak.** Reaching it scores full marks; oversleeping is not
  punished (and not rewarded). A "too much sleep" term is a later round, if ever: the
  app cannot tell a long night from a Sunday morning.
* **Missing recording counts as zero sleep**, because hours nobody recorded may or may
  not have been sleep. v2 took duration over covered time and let a 5.2 h gap night read
  79; that was optimism dressed as arithmetic. The gap is already visible in the chart,
  in the coverage gate and in the gap list — the score does not need to hide it too.
* The coverage gate is unchanged: a night whose summary covers less than half of it is
  not scored at all (`nil`), because the summary then describes a minority of the night.

## The quality components

| component | weight | credit runs from 0 → 1 | rationale |
| --- | --- | --- | --- |
| efficiency | 20 | sleep share 60 % → 90 % of *covered* time | the one measure actigraphy takes directly; 90 % is the usual clinical "normal" |
| fragmentation | 15 | 4 → 0.5 awake episodes per hour | *how often* the night broke, independent of how long the breaks were |
| phases | 15 | deep 0→10 %, REM 0→18 % of covered (full inside 10–25 % / 18–30 %, falling to zero at 40 % / 45 %) | the phase mix is estimated, and both edges matter: too much deep is an estimator artefact |
| consistency | 15 | midpoint spread 2 h → 0.5 h across up to 7 nights | regularity is measured, but it is a fact about the week, not the night |
| subjective | 5 | always 0 — **penalty only** | the morning note may lower the number, never raise it |

Weights are relative trust, not percentages of a fixed budget: they sum to 70 and are
renormalised over whichever components survive. Efficiency carries the most because it is
the least inferred. Fragmentation and phases tie because both are estimated, with the
phase mix the weaker of the two (`SleepPhaseEstimator` caps deep/REM confidence at 0.60).

The morning note is deliberately asymmetric. `NightSelfReport` already states the rule for
confidence — *a self-report is not evidence about REM* — and the score follows it: a
"Woke often" note adds a 5-weight component at zero credit, while "Felt rested" adds
nothing at all. On an otherwise perfect 8 h night that moves 96 → 89; it cannot buy back a
single point.

## What is measured, and where

| input | source | when it is absent |
| --- | --- | --- |
| `sleepSeconds` | `coveredSeconds − durations["awake"]` | non-finite → the night is `nil` (the allowance is uncomputable) |
| efficiency | the same two numbers | `lowSignal` → excluded |
| `awakeEpisodes` | awake segments ≥ 5 min, counted by `SleepPhaseEstimator.summarise` | `nil` (v2 cache, degraded night) → excluded |
| `deep` / `rem` shares | `SleepStageSummary.durations` | `lowSignal`, or no deep and no REM → excluded |
| midpoints | `InsightsStore.midpointMinutes` over `InsightsStore.consistencyWindow` | fewer than 3 nights, or any non-finite value → excluded |
| subjective | `MorningNoteStore` | no note → no component |

"Excluded" always means the weight leaves the average. It never means zero credit:
missing data is not a bad night, and this is the one error the file exists to prevent.

### Wake bouts

A wake bout is an awake segment of at least five minutes — the usual sleep-medicine
threshold, and well above the estimator's 60-second smoothing floor, so a turn-over or a
stretch is drawn in the chart but never counted as an interruption. The count is stored in
the summary (`SleepStageSummary.awakeEpisodes`) because the score only sees summaries, and
`nil` there means *not counted*, not *none*.

### Consistency, and why the circle matters

The midpoint of a night (start + duration / 2) is converted to local-clock minutes of day
by `InsightsStore` — the only place a `Calendar` appears in the score's inputs — and spread
with a circular standard deviation: `sqrt(−2 ln R)` over the mean resultant length of the
midnight angles. Linear statistics would call 23:55 and 00:05 a 1 430-minute gap; the
circle calls it ten minutes. Fewer than three nights cannot show a habit, so the component
is excluded, never "perfect by default".

The window is **this night plus up to six before it**, strictly backwards. A night's score
therefore never changes because a later night was recorded: regularity is a fact about the
week that led to it, and two builds (or two screens) agree on a past night forever. Nights
that cannot describe a routine are dropped — shorter than an hour, longer than sixteen
hours, or more than a fortnight older than the night being scored.

## Rounding, clamping, and the absence state

* The final value is `min(100, max(0, Int(raw.rounded())))`, where `.rounded()` is "nearest,
  halves away from zero".
* `nil` is a first-class result and renders as `— · No score yet` in a neutral pill. It is
  never `0` and never coral: "no data" is not "slept badly".
* Bands are unchanged from v2: `≥ 85` Excellent, `70…84` Good, `55…69` Fair, `< 55` Low.
  Because the score is capped by the allowance, `Excellent` needs about 6.8 h of measured
  sleep *and* a quality above 0.85 — the band now means what it says.

## Verification

```
swiftc -parse-as-library -O -o /tmp/verify-score \
  scripts/verify-sleep-score.swift \
  ios/SleepTracker/Services/SleepScore.swift \
  ios/SleepTracker/Models/SleepStage.swift && /tmp/verify-score

swiftc -parse-as-library -O -o /tmp/verify-window \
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
  ios/SleepTracker/Services/AudioFeatures.swift && /tmp/verify-window
```

`scripts/check.sh score` runs the first. The expected integers in the harness were
computed from this page with an independent reference implementation, not by re-calling
the code under test — a harness that recomputes what it checks proves only that the code
equals itself.

## Known limits, stated on purpose

* **A short, clean night still reads low, not `nil`.** 1.5 h of sleep is 18 · Low; the
  number is the length, and the card shows the duration next to it. `nil` is reserved for
  "no usable estimate", and a measured night is an estimate.
* **The subjective term is small.** 5 of 70 moves a perfect night 96 → 89. It exists to let
  a bad-feeling night lose a band, not to let the app claim it knows how you felt.
* **One night is not a trend.** Consistency needs three nights; before that the score
  describes the night alone, and says so by leaving the term out.
* **The phase mix still inherits the estimator's humility.** Deep and REM are inferred from
  stillness and time of night; the 15-weight, two-sided credit is deliberately gentler than
  it would be for a measured hypnogram.
* **v2 → v3 re-scores old nights.** The score is derived, never stored, so nothing needs
  migrating — but a number remembered from before this round will move. `SleepScore.version`
  records the change (`2` → `3`), and `SleepPhaseEstimator.version` went `2` → `3` as well:
  a cached chart from v2 decodes `awakeEpisodes` as `nil`, and a night must not be scored
  without its fragmentation term merely because its chart was opened earlier.
