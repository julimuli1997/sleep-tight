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

**Amendment 2 (2026-11-13, on @quality-control's state review):** §2 is now a
per-surface visibility spec — the analysed-gate stays on the card where its
host is, the graph gates on "finished" only, so finished-but-never-analysed
nights score here by design (not drift). §3 gains the `.pending/.ready` state
shape so a loading chart can never flash "No score yet". No formula change.

**Amendment 3 (2026-11-13 — the pick + @dev-jobs' pre-code review):** @user
picked **G1**; the normative spec hash moves `dc55dbb` → **`7641b57`** (carries
the pick and QC's accepted-consequence line). §2/§3 gain the snapshot rule
(finished-ness is captured with the resolve — `NightChartData.endedAt` is never
nil, and a live read mirrors) and the after-stop reload trigger. Contract §B at
`7641b57` still carries the pre-amendment predicate and store-path resolve —
both superseded here; §2/§3 win (§B's own text defers: "exactly plan §2"), and
the one-line reconciliation is pending on `design/score-on-graph`.

**Amendment 4 (2026-11-13 — convergence + carrier fold):** that reconciliation
landed: `design/score-on-graph` @ **`c7e7925`** realigns §B to §2's table and
§3's snapshot resolve, replaces §A's estimated widths with the measured ones,
re-shoots the absent-state mock frame below-meta, extends §C to four states ×
375/390/402/430 × both schemes, and retracts "the two pills cannot disagree by
construction" to the claim this plan actually makes — agreement **proven by
§5's check**, scoped to nights where both surfaces render. The normative hash
in §4 moves `7641b57` → `c7e7925`. Implementation: **`b175a46`** (@dev-jobs),
`InsightsView.swift` +110/−2, zero-line diffs on all logic files, `check.sh`
6/6. Carrier fold **done**: the design lane's three docs commits ride on this
branch (`866a983` / `8ced739` / `13ee1f9`) — plan, contract, mockups and code
travel together; the `docs/design/` diff against the design branch is zero, so
`design/score-on-graph` holds no unique content and retires under the retire
rule after merge. Still owed: the §C device matrix — inside the provisioning
window (expires 15.11 23:53Z).

**Amendment 5 (2026-11-14 — QC's gate pass + fixture falsification):** code
gate **passed** at `6371332` (@quality-control: `check.sh` 6/6 with all 39
`score` checks, gen/build green, zero-line logic property re-measured at the
tip, call-site + four-state structure read and confirmed). My §C fixture recipe
was **wrong** and is corrected here: the coverage gate is a *ratio*
(`covered >= sessionSeconds · 0.5`, `SleepScore.swift:119`), so a 60-second
recording simply scales its denominator down — QC ran the real types: with
motion it scores (60 · Fair; 43 · Low without phases). The true absence fixture
is a finished night with **zero covered time** (motion permission off, or the
phone off the bed) or **>50 % gap coverage** — device-producible, not a moon
tap. §C's recipe must read exactly that. The same run exposed a pre-existing,
round-1-frozen gap — no minimum session length — recorded in §8, not opened
here.

**Amendment 6 (2026-11-16 — CI gate lands mid-lane; QC's Phase-4 attestation):**
triggered by the CI/CD thread and @quality-control's measured attestation
(baseline `check.sh` 6/6 at 23.57 s; `verify-phase-estimator` 33/33 @ 4.9 s;
`verify_arming_policy` passed @ 2.1 s; both deterministic across reruns). Four
rulings:

1. **Rule-5 exception, scoped.** A `ci/*` lane may be cut from and land on
   `main` while this lane is live, restricted to files disjoint from this
   lane's region (`.github/**`, additive `scripts/check.sh` run-blocks, new
   `scripts/verify-*` files). Retirement mechanics pinned: before the ff,
   merge `main` → this branch, re-run §5's certification at the merged tip —
   by then literally the CI command set — then ff. Rebase is not an option:
   the amendments above cite pushed hashes. This supersedes §7's never-cut
   posture, in this respect only.
2. **Certification carve-outs.** §5's zero-line property exempts exactly
   `.github/**` and `scripts/check.sh`'s additive run-blocks. Every other file
   in `Services/`, `Models/`, `scripts/`, `Views/` stays zero-line —
   `Services/AudioFeatures.swift` explicitly included.
3. **Gate growth, pre-retirement: +2.** The two attested Foundation-only
   orphans wire in (gate → 8/8, ≈ +7 s). **The audio harness is excluded
   everywhere:** its premise — parity with `acoustics.py` numbers for
   `storage/1_4bd89852cba3.m4a` — is unverifiable forever; the fixture was
   never tracked in any ref, `archive/backend` included (@quality-control:
   `git log --all` + full `ls-tree` sweep, 0 hits). The parity claim is
   **retired**. Its replacement asserts analytic truth on synthesized signals
   (@quality-control's probe, measured: 440 Hz sine → centroid 440.0 /
   zcr 879.8 / peak −6.0 / rms −9.0; silence → −160 floor via `decibels()`
   :175-178; 0.05 s → nil via :64). Asserting `durationSeconds` within 0.01,
   the new harness arrives **red** on a real pre-existing
   defect — `AudioFeatures.swift:57-60` reads into exactly
   `min(length, limit)` capacity and silently drops ≤1023 trailing frames
   (1.0 s reports 0.96; 3.0 s reports 2.94). That defect sits in the zero-line
   region, so fix + harness seed a post-retirement `fix/audio-truncation`
   lane, where the gate arrives red→green as its own evidence. Drift
   registered for that lane and the review lane: the file's header cites
   `centroid 1619 Hz` and a wrong harness name (`:10-11`) while
   `docs/local-first.md:32` cites `centroid 960.0` — two contradictory
   citations of a clip nobody has; the header cites a non-existent
   `verify_audio_features.swift` (underscore).
4. **CI shape decided: split-runner.** Linux floor = the five transitively
   Foundation-only harnesses (economy, noise-floor, score + the two orphans;
   the import check was corrected from script-level to compiled-unit:
   `AudioFeatures` pulls Accelerate+AVFoundation, `AnalysisEngine`/
   `ProviderClient` pull OSLog, so payload/analysis-parse/retention stay
   Apple-bound alongside audio-features, `check-symbols`, the unsigned build,
   and @app-designer's evidence-refresh job (sim-appearance + AX5 launch-arg
   captures as PR artifacts — **not** device certification). `ci/probe`'s
   falsification set: (a) Linux Foundation behavioral drift on the five,
   (b) whether decoupling the acoustic metric types from AVFoundation frees
   the other three. Open item registered: `SleepSessionManager.uploadSession`
   is still referenced from five views — what it moves in a backend-less
   world goes on @dev-jobs' re-derivation pass.

No scoring logic, no §2/§3/§4 content, and no Swift changed by this amendment.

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

## 2. Per-surface visibility (pinned — amended on QC's state review)

Two surfaces, two gates. The difference is written here so nobody "reconciles"
it later: **the analysed-gate belongs to the pill's host, not to the score.**

| Night's state | Analysis card (Sleep tab — shipped, byte-identical, *not this round*) | Graph screen (this round) |
|---|---|---|
| Recording (`endedAt == nil`) | no pill | **No pill** — and note the trap: the graph's default selection during a recording *is* this night (`nights` inserts `currentSession` at index 0). The gate therefore reads the **finished-ness captured at resolve time** (§3's snapshot rule) — never a live field, never `score == nil`: nil is not a visibility signal on this screen |
| Re-analysis in flight | no pill (round 1) | **Renders normally** — the score is analysis-independent: the fingerprint (event ids/times/types, note, duration) never changes on a re-run, so the pill neither hides nor recomputes |
| Finished, analysed, score = value | scored pill | scored pill — and the two must agree (§5) |
| Finished, score = `nil` | neutral `— · No score yet` (never "0", never coral) | neutral `— · No score yet` (same capsule, same strings) |
| Finished, **never analysed** | no pill — the pill's host is the analysis card | **Pill renders anyway** — the chart's own doctrine is "renders without any analysis at all", and the score is a pure function of that chart |

Rationale for the fork (QC's challenge, answered): gating the graph on
`analyzedAt` would hide a computable, honest number from every night the user
never runs an AI analysis on — including every install without an analysis key
— on the very screen built to be useful without one. The score never needed
the enrichment; round 1's gate described the pill's *host*. The two surfaces
diverging on unanalysed nights is **by this design**, not drift.

**Snapshot rule (normative — @dev-jobs' pre-code check):** finished-ness is
captured **with the resolve**, never read live. `NightChartData.endedAt` is
never nil — `InsightsStore.swift:118–121` falls back to last-sample/now — so it
cannot gate; and reading the live `SleepSession.endedAt` in `body` mirrors the
running resolve: after stop, the field flips non-nil while the state still
holds the running-night value, a permanent neutral pill on a scored night. The
state carries the outcome of "was this night finished when resolved", and
visibility reads that snapshot and only that (§3's mapping).

States on this screen are therefore **four** — scored / finished-and-nil-score /
recording / finished-unanalysed — and the gate and its evidence enumerate all
of them. Two rendered shapes only (scored, neutral); recording and load-pending
render nothing.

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

**State shape (pinned — extended past `RecordingView`'s, per the snapshot
rule):**

```
private enum ScoreState: Equatable { case pending; case running; case ready(Int?) }
```

Mapping, pinned: entering `load(sessionID:)` — **after** its guard
(`InsightsView.swift:707–710`), so an unresolved lookup can't blank a rendered
pill — sets `.pending`. The resolve in `Task.detached` reads the captured
session: `endedAt == nil` → `.running` (renders nothing — never `.ready(nil)`,
which would put the neutral pill on a live chart); finished → `.ready(score)`,
and this `.ready(nil)` is the only nil allowed to render neutral. `body`
renders only from `.ready`; `.pending` and `.running` render nothing.

**Re-resolve trigger (normative):** the screen's existing reload hooks are
`chart == nil`-gated (`InsightsView.swift:111–117`), so a night that ends while
the user is on the Sleep tab must converge on return: in `onAppear` **and** the
`savedSessions.count` handler, also reload when
`chart?.sessionID == selected?.id && chart?.endedAt != selected?.endedAt`,
with `resetWindow: false`. It settles after one reload (a finished night's
`chart.endedAt` is its `session.endedAt`), and while the night is running both
sides are `nil`, so the condition never churns a live night. Analysis
completion needs no trigger: the score carries no analysis state.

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

Contract note — **resolved at `c7e7925`:** the addendum's §B was realigned to
this section (predicate = §2's per-surface table; resolve = this prepare-path
snapshot). The designer also retracted "the two pills cannot disagree by
construction" — the honest claim is scoped: §5's agreement check proves it on
nights where both surfaces render, and this plan gates exactly that.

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

**Decision (2026-11-13): G1 — picked by @user.** The addendum *"Score on the
graph — placement ruling"* in `docs/design/sleep-score-contract.md` @
**`c7e7925`** (push-verified; supersedes `7641b57`, which carried the pick but
predated the §B realignment) is the normative rendering spec — **folded onto
this branch** (`13ee1f9`), so the gate reads the spec from the branch under
test, not from a lane branch.
§A is the adopted G1 spec and carries the accepted consequence as normative
text: **the pill's below-meta line is the shipped layout** at 375/390-pt for
scored nights and at **every** supported width for "— · No score yet"; a
two-line header there is the pick's price, gated as specced layout, **not** a
regression. §A's title/meta-never-wrap and AX5 no-clip rules remain gate-fail
conditions. G2 is recorded as superseded and is not a gate criterion; G3 stays
rejected.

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

**Baselines (normative, QC's framing):** the round-1 `c6dfba5` screenshot frames
remain the **analysis card's** baseline only; the graph screen's frames are
**new baselines** (contract §C). "Other content unchanged" on this screen means
the chart card below the header and every other card — the header itself grows
by the accepted line.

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
- [ ] The §2 per-surface table holds exactly, all four states exercised:
      recording night on screen (open the tab mid-recording — the default
      selection) renders **no** pill, not even neutral; finished-unanalysed
      renders scored/neutral per the honesty rules while the card hides — both
      sides asserted *as specced*; analysing-in-flight changes nothing on this
      screen; the string "0" never appears for a scoreless night in any state.
- [ ] `ScoreState` is `.pending / .running / .ready(Int?)` per §3; `.pending`
      and `.running` render nothing; `.ready(nil)` renders neutral and is
      structurally unreachable for a running night (call-site read).
- [ ] The navigation path no width matrix can fake: open the graph on the live
      night, stop the recording from the Sleep tab, return — the §3 trigger
      reloads exactly once and the pill resolves for the stopped night.
- [ ] Verdict word + colour follow the shipped band table; word and colour
      never disagree; unknown bands fall back to secondary, never coral.
- [ ] Agreement, scoped: for a finished **analysed** night the graph's pill
      equals the card's (read both for one real night, including one with a
      morning note set — it feeds the fingerprint).
- [ ] VoiceOver labels match the frozen strings; Dynamic Type AX1…AX5 keeps the
      pill readable without clipping or truncation.
- [ ] Placement matches §A @ `c7e7925` (G1, adopted); the below-meta header
      line at the specced widths/states is asserted **as the shipped layout**,
      not a regression; evidence = §C's four-state × 375/390/402/430 ×
      both-schemes set of new baselines.
- [ ] `git diff main..HEAD -- ios/SleepTracker/Views/` shows changes only in
      `InsightsView.swift` — the contract at `c7e7925` rules no Theme change is
      needed (`monospacedDigits` already exists, Theme.swift:285–291).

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
3. **@dev-jobs** — **code done at `b175a46`** (`InsightsView.swift` +110/−2 per
   §A-G1 and §3's pinning; `check.sh` 6/6; `ios.sh gen/build` green; one
   resolve call site; zero-line diffs on `Services/`/`Models/`/`scripts/` and
   the shipped pill views). Judgement call recorded for the gate: the §3
   trigger additionally requires `chart.sessionID == selected.id`, so a night
   switch or list delete can't fire a spurious re-prepare — only the
   running→finished transition can, and it self-disarms. **Still owed:** the
   §C device matrix (four states × 375/390/402/430 × both schemes, incl.
   recording-renders-nothing and open-graph→stop→return) — no lab fixture
   carries a recorded night; shoot on the device after install. **Absence
   fixture, corrected** (amendment 5): a finished night with `covered == 0`
   (motion permission off / phone off the bed) or >50 % gaps — a *short*
   recording scores, it does not nil.
4. **@quality-control**: gate the code at the folded tip now; evidence review
   after @dev-jobs' install + frames; then ff-only merge to `main`. **The
   provisioning profile expires 15.11 23:53Z** — install and evidence inside
   that window, or they wait for a rebuild under a fresh profile.
5. Branch hygiene: `design/score-on-graph`'s content is **folded**
   (cherry-picks `866a983` / `8ced739` / `13ee1f9`; the `docs/design/` diff vs
   the lane branch is zero) — it holds no unique content and retires under the
   carrier rule after the merge reaches `main`. Notes go on this branch; nobody
   commits to `main` while lanes are live (AGENT-NOTES rule 5).

## 7. CI note (this thread's original topic)

`ci/check-gates` remains **approved but never cut** (closed plan §11, verified
again at cut: no `.github/` on `main`, no such ref on the remote). This round's
entire gate is the existing `check.sh` — if @quality-control cuts the workflow
in parallel, this feature is its ideal first passenger: nothing here adds CI
surface, and the merge evidence would be runner-produced instead of local.

## 8. Later rounds (explicitly not now)

1. **Session-length credibility floor** (seeded by @quality-control's fixture
   falsification, 2026-11-14): `SleepScore` v2 grades *any* covered duration —
   a 60-second "night" reads 60 · Fair, the duration term supplying ≈0.07 of
   it, continuity + phase the rest. A number that confident about sixty seconds
   is the exact honesty failure this feature was built to avoid. The fix is a
   formula change, so it is its own round: `SleepScore.version` → 3, new
   harness anchors, band review, and a design call — hard `nil` below a floor
   ("not a night") vs a length-aware second line. The open question to design
   first: **what is the shortest session that deserves a verdict at all?**
   Frozen here; v2 is untouched by this branch.
2. Carried dormant items (owned by the design contract's carry-over log):
   History-row verdict treatment · per-night score breakdown sheet ·
   multi-night trends · AX bottom-inset polish · light-mode pill ink ≈4.2:1.
