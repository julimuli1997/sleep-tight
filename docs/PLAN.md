# Sleep Score on the Graph — Plan (Round 1)

Owner: @planing-and-scafolding · 2026-11-13 · branch `feat/score-on-graph`
Base: `main` @ `43468db` (all prior lanes closed and pruned; tree clean, 0/0 vs
`origin/main`; baseline `scripts/check.sh` **6/6** at cut).
Predecessor: the sleep-score feature plan — closed 2026-11-13, gated on `037f25c`,
merged ff-only, installed on the paired iPhone as **0.4.1 (9)**, design-accepted.
Git history holds that record; this file is now the source of truth for the
follow-up the user asked for: *the score on the graph screen*.

**This round changes no scoring logic.** `SleepScore.version` stays **2**; the
formula, edge cases, nil rules and band table are exactly as shipped. The
`verify-sleep-score.swift` harness is re-asserted, untouched — the gate below
requires zero-line diffs on every logic file.

**Amendment (2026-11-13, same day, on @dev-jobs' thread analysis):** §3's
resolve is re-pinned from the store call to the load path itself, and §4
records the adopted ruling `dc55dbb` plus the measured (not estimated) G1 row
widths. No formula, edge case, band table or honesty rule changes.

---

## 1. Goal

The night's score is visible on the graph screen (`InsightsContent`, rendered
inside History's graph mode) **for the night the user is looking at** — the same
number, verdict word, colour, capsule and strings as the analysis-card pill that
shipped in V3.

### Why this is the cheapest honest surface left

The graph renders only after `NightChartData` is prepared, and that preparation
is the score's entire input: `chart.summary`, produced by the same estimator,
keyed by the same fingerprint, read through the same store. Showing the score
here costs ~20 arithmetic operations over data already in memory — no estimator
run, no IO, no new pipeline. Today the one screen that *explains* the number is
the one screen that never shows it.

### Non-goals (round 1 — scope is the defence against this feature going wrong)

- **No score-over-time.** No trend line, no per-night series, no "vs. your
  average" — a whole-night grade does not belong on a per-slice time axis, and
  multi-night trends stay on the deferred list (closed plan §12) for their own
  round with their own design.
- **No marks inside the plot.** The hypnogram's layers (phase / sound /
  movement) are untouched; the score lives in the card chrome, not in the
  chart's marks.
- **No new components, tokens, colours or strings.** The shipped `StatusPill`,
  band tokens and copy are the entire vocabulary.
- **No persistence, no schema, no backend.** The score remains derived, never
  stored — same argument as the closed round: a stored copy is a second thing
  to keep in step with the estimator.
- `RecordingView.swift`, `HistoryView.swift` rows (the dormant contract round-2
  item), and `HypnogramChart.swift` stay byte-identical.

## 2. Visibility predicate (pinned — identical to the analysis card)

The pill renders if and only if:

- the night is finished, **and**
- `session.analyzedAt != nil`, **and** the night is not currently being
  re-analysed (`sessionManager.analyzingSessionID != session.id`).

Derived states, exactly two rendered + one hidden, per the shipped contract:

| State | Render |
|---|---|
| Finished, analysed, `SleepScore.score` returns a value | `StatusPill(text: "78 · Good", color: <band token>)` |
| Finished, analysed, score is `nil` (no honest estimate) | `StatusPill(text: "— · No score yet", color: .secondary)` — never "0", never coral |
| Running or analysing | **No pill at all** — not even the neutral one |

The graph screen includes running nights by design; `SleepScore.score` already
returns `nil` for an unfinished night, so the hidden state costs nothing and is
covered by the existing harness rows.

## 3. Source call (pinned — amended to the load path)

*Amended 2026-11-13 on @dev-jobs' analysis. The original text pinned
`InsightsStore.score(for:)` on the MainActor; that path re-reads the morning
note, re-decodes the night's cache file and re-fingerprints
(`InsightsStore.swift:81–113`) to return a value this screen already holds.*

Resolve inside the existing `Task.detached` in `load(sessionID:)`
(`InsightsView.swift:721–748`), computed from the chart that was just prepared:

```
score = SleepScore.score(
    SleepScore.Input(startedAt: session.startedAt,
                     endedAt: session.endedAt,   // nil while running → score nil
                     summary: prepared.summary)
)
```

assigned to `@State` in the same `MainActor.run` block that sets
`chart = prepared`. `body` reads state only — the per-redraw resolve QC flagged
on the headline card is rejected here by the same rule.

Why this pinning is strictly stronger than the store call:

- **Identity is structural, not inferred.** The score is computed from the same
  `SleepStageSummary` value the plot is drawn from — not from a cache entry
  believed to be fingerprint-equal to it.
- **No resolve path on this screen can ever run the estimator**, cold or warm:
  the only call site sits downstream of the single place the estimator runs for
  this screen at all.
- **The running-night state is double-covered**: `SleepScore.score` nil-guards
  `endedAt` itself (`SleepScore.swift:110`), on top of the §2 visibility
  predicate.
- The honesty rule is unchanged: the View consumes `SleepScore` output as-is
  and holds zero scoring math — the arithmetic lives in the framework-free
  type; the harness re-asserts it untouched.

Contract note: the addendum's §B ("same store path as the analysis card")
predates this amendment and is superseded by it; the guarantee that sentence
exists for (the two pills cannot disagree) now rests on a shared
fingerprint-keyed cache origin, and the §5 agreement check proves it on a real
night. The one-line §B wording update is @app-designer's to bless or veto.

## 4. Placement — the one open design item

Owned by @app-designer as an addendum to `docs/design/sleep-score-contract.md`
(graph section), on `design/score-on-graph`. Candidate slots — all reuse the
shipped capsule, tokens and strings, and all inherit the ViewThatFits rule
(trailing while the row can hold it, otherwise its own line, no state-based
branching):

- **G1** — trailing the chart card's header row ("Estimated hypnogram" ·
  "NN% confidence"). Closest to the plot it grades.
- **G2** — trailing the "This night" summary card's header (next to "of Xh Ym
  covered"). The score literally summarises those four tiles; roomier row.
- **G3** — its own line at the top of the chart card, above the header.

**Ruling received (2026-11-13):** the addendum *"Score on the graph — placement
ruling"* in `docs/design/sleep-score-contract.md` on `design/score-on-graph` @
**`dc55dbb`** (push-verified via `git ls-remote`) is adopted as this section's
normative rendering spec — §A pins both slots' `ViewThatFits` children, §B the
frozen inheritance (subject to the §3 contract note above), §C the evidence
set, §D two carry-overs (AX inset pushdown; light-mode pill ink ≈4.2:1 —
round-1's shipped treatment, slot-independent, ledger only), §E the open pick.
Ruling: **G1 recommended**, G3 rejected, G2 fully specced as fallback.

**Measured cost, recorded so the pick isn't taken on an estimate** (@dev-jobs,
CoreText over the real host-row types, thread 2026-11-13): G1's single-line
child needs **333.4 pt scored / 369.0 pt scoreless** against card columns of
311–366 pt. The trailing layout therefore fits only the 402-pt phone for short
strings and **no supported width for "— · No score yet"** — §A(b)'s relocation
is the permanent scored layout on 375/390-pt devices and the permanent
scoreless layout everywhere; a permanent second header line is precisely the
shape the ruling rejected as G3. G2's row fits at every supported width at
default type (worst case +15 pt margin). No string-level repair exists inside
the frozen strings.

**The pick — G1 or G2 — is open and is @user's call** (the ruling carries two
shapes). It selects the §A child verbatim; nothing else in any document
changes. The pick is one constant in one file, so it is reversible in a later
round on device evidence either way.

**Frozen regardless of slot:** VoiceOver strings identical to the card —
"Sleep quality: 78. Good." / "Sleep quality: no score yet."; Dynamic Type to
AX5 with no clip/truncation (relocation handles it); light and dark both gate.

## 5. Acceptance criteria (each individually checkable — QC gate input)

**Logic (inherited — asserts this round touched none of it):**
- [ ] `scripts/check.sh` prints `score` in its run list and `6 passed, 0 failed`.
- [ ] Zero-line diffs vs `main` on: `Services/SleepScore.swift`,
      `Services/InsightsStore.swift`, `Services/SleepPhaseEstimator.swift`,
      `Models/SleepStage.swift`, `scripts/verify-sleep-score.swift`.

**UI lane:**
- [ ] One new call site only: the graph screen, resolving
      `SleepScore.score(Input(..., summary: prepared.summary))` inside
      `load()`'s existing `Task.detached`, assigned to `@State` in the same
      `MainActor.run` that sets `chart`; `body` never calls the score or the
      estimator (call-site read). The diff adds no `InsightsStore` change.
- [ ] The §2 predicate holds exactly: running/analysing → no pill;
      finished+analysed+nil → neutral "— · No score yet"; the string "0" never
      appears for a scoreless night in any state.
- [ ] Verdict word + colour follow the shipped band table; word and colour
      never disagree; unknown bands fall back to secondary, never coral.
- [ ] The graph's number agrees with the analysis card's for the same night
      (same store path — read both for one real finished analysed night,
      including one with a morning note set, which feeds the fingerprint).
- [ ] VoiceOver labels match the frozen strings; Dynamic Type AX1…AX5 keeps the
      pill readable without clipping or truncation.
- [ ] Placement matches the designer's adopted contract commit; screenshots in
      both colour schemes, scored + scoreless + AX1 — the same evidence set the
      card shipped with.
- [ ] `git diff main..HEAD -- ios/SleepTracker/Views/` shows changes only in
      `InsightsView.swift` (plus `Theme.swift` **iff** the adopted spec needs a
      pill parameter — additive, default-off, other call sites byte-identical).

**Integration:**
- [ ] `scripts/ios.sh gen; scripts/ios.sh build` green, 0 warnings;
      `scripts/ios.sh symbols` resolves.
- [ ] No change to `sessions.json`, `AnalysisStore`, or the backend (diff shows
      none).

## 6. Work split & merge order

1. **@app-designer** (`design/score-on-graph`): placement ruling per §4 —
   contract addendum, mockup optional (the pill's shape is frozen). Push, quote
   the remote hash.
2. **@user**: pick, only if the ruling carries more than one shape.
3. **@dev-jobs** (this branch, after the §4 pick): implement in
   `InsightsView.swift` per the adopted §A spec and the amended §3 resolve
   pinning; run `check.sh` + `ios.sh gen/build`; commit the §C evidence set
   under `docs/design/screenshots/`.
4. **@quality-control**: full gate on the branch (§5 matrix + baseline run at
   commit), ff-only merge to `main`, `ios.sh device` install. **The
   provisioning profile expires 15.11 23:53Z** — merge and install inside that
   window, or the install waits for a rebuild under a fresh profile.
5. Branch hygiene: everything lands on `feat/score-on-graph`; notes go on the
   branch; nobody commits to `main` while lanes are live (AGENT-NOTES rule 5);
   retire under the carrier rule when closed.

## 7. CI note (this thread's original topic)

`ci/check-gates` remains **approved but never cut** (closed plan §11, verified
again at cut: no `.github/` on `main`, no such ref on the remote). This round's
entire gate is the existing `check.sh` — if @quality-control cuts the workflow
in parallel, this feature is its ideal first passenger: nothing here adds CI
surface, and the merge evidence would be runner-produced instead of local.
