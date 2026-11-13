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

## 3. Source call (pinned — one pattern across the app)

```
score = InsightsStore.score(for: session)        // Int?
band  = score.map(SleepScore.band(for:))
```

Resolved **once per chart load**, in the same `MainActor.run` block where
`load(sessionID:)` assigns `chart`, stored in `@State` beside it. `body` reads
the state only — the per-redraw resolve QC flagged on the headline card is
rejected here by the same rule.

Rationale for the store call rather than scoring `chart.summary` directly in the
View: identical value by construction (the chart this screen just prepared is
the cache the store reads, same fingerprint, same morning note), so the pill on
the graph **cannot disagree** with the pill on the analysis card — one blessed
path, one place the honesty rules live, and the "Views hold zero scoring math"
criterion stays grep-true.

On this screen the store call is always cache-warm: `chartData(for:)` ran one
line earlier in the same load. The estimator never runs cold for the pill.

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

The normative rendering spec is the designer's contract commit hash, adopted
here verbatim once pushed (same mechanism as V3's `9b087b7`). @user picks only
if the ruling carries more than one shape.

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
- [ ] One new call site only: the graph screen, resolving via
      `InsightsStore.score(for:)` once per chart load into `@State`; `body`
      never calls the score or the estimator (call-site read).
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
3. **@dev-jobs** (this branch): implement in `InsightsView.swift` per the
   adopted spec; run `check.sh` + `ios.sh gen/build`; commit the screenshot
   evidence set under `docs/design/screenshots/`.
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
