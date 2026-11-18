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
   **Answered after this branch closed** (`SleepScore.version` 3, `docs/sleep-score.md`):
   fifteen minutes of measured sleep, and the duration term became a multiplicative
   allowance so no amount of quality can lift a four-hour night into `Good`.
2. Carried dormant items (owned by the design contract's carry-over log):
   History-row verdict treatment · per-night score breakdown sheet ·
   multi-night trends · AX bottom-inset polish · light-mode pill ink ≈4.2:1.

---

# Sleep-Tight Widget v1 — scope, data contract and refresh policy

**Widget round 2** · written 2026-11-18 · landed on `main` @ `1561bb5` (round 1 at `adf5c28`, v1 at `8fbae22`) · app 0.4.2 (build 10) then, **0.5.0 (build 14) now**

> **Where this sits.** `docs/widget.md` is the round-1 contract: a Home Screen tile with a moon,
> one number and a start/stop press, on the keychain channel. This section is **v1**: the Lock Screen
> families, the sleep score, the bedtime countdown, and the timeline, staleness and privacy policy
> that all four surfaces share. Round 1 stays normative except for the numbered amendments in
> §W2.4. Everything described here is on `main` at `1561bb5`: round 1 entered at `adf5c28`, v1 at
> `8fbae22`, and the build guard merged at `1561bb5` — `git merge-base --is-ancestor adf5c28 main
> && echo merged` prints `merged`.

## W1. What the app actually is (verified today, not assumed)

| Fact | Value | Where it was verified |
|---|---|---|
| Platform / deployment target | iOS 17.0, iPhone only (`TARGETED_DEVICE_FAMILY = "1"`) | `ios/project.yml` (`options.deploymentTarget`, `settings.base`) |
| Bundle ids | `com.julimuli1997.SleepTracker`, extension `com.julimuli1997.SleepTracker.widget` | `ios/project.yml` (`bundleIdPrefix`), profile `041c1ee8…` |
| Team / profile expiry | `MGUHXFAC67`; app profile 2026-11-23, widget profile 2026-11-25 | `security cms -D` on both `.mobileprovision` files |
| Sleep data store | `Documents/SleepSessions/sessions.json` — one JSON array, ISO-8601 dates, whole-list atomic write; **99.6 % of it is motion samples** | `SleepSessionManager.loadSavedSessions/saveSessions`; `AGENT-NOTES.md` 2026-11-16 storage measurement |
| Derived per-night data | `Application Support/SleepTracker/Insights/<session>.json` (`NightChartData` + `SleepStageSummary`), fingerprint-keyed | `Services/InsightsStore.swift`, `Services/AppPaths.swift` |
| Score | **derived, never stored**: `SleepScore.score(_:)` v2 over the cached summary; `nil` is a first-class result | `Services/SleepScore.swift`, `InsightsStore.score(for:)` |
| Morning note | `UserDefaults` key `insights.morningNotes.v1`, per session id | `Services/MorningNoteStore.swift` |
| Arming policy | `UserDefaults` key `arming.policy` → `ArmingPolicy` → `NightPlan.start` | `Services/ArmingPolicy.swift` |
| HealthKit | **off**: `SleepTightHealthKitEnabled = false`, `SleepTight.healthkit.entitlements` is `<dict/>`, `HealthSleepStages` never calls it | `ios/project.yml`, `Models`/`Services/HealthSleepStages.swift` |
| Core Data / SwiftData | none, tree-wide | grep |
| Round-1 widget | on `main` since `adf5c28`: kind `SleepTimeWidget`, families `.systemSmall`/`.systemMedium`, channel = keychain | `ios/Shared/WidgetShared.swift`, `ios/SleepTrackerWidget/SleepTimeWidget.swift` |

Three consequences shape everything below:

1. The widget **cannot read `sessions.json`**. It is in the app's container (invisible to the
   extension) and one night carries ~24 k motion samples — 200 nights measured at 562 MB, 19 s to
   decode. The snapshot is the only channel and it stays six fields wide.
2. The widget **cannot compute a score**. The estimator needs the motion samples that are not in
   the snapshot; `Services/SleepPhaseEstimator.swift` must never be compiled into the extension.
   The score is **frozen by the app** and published as an `Int?`.
3. The widget **cannot open a microphone**, so "start" keeps round-1's rule: intent → app.

## W2. Scope of v1

### W2.1 Families

| Family | In v1 | Content | Why |
|---|---|---|---|
| `systemSmall` | round 1, amended | moon + exactly one number | ships today |
| `systemMedium` | round 1, amended | moon + one number + caption | ships today |
| `accessoryCircular` | **new** | state glyph + one number (score, else duration, else armed clock) | the one-glance answer at 6 a.m. |
| `accessoryRectangular` | **new** | 2–3 lines: date word + duration + score/verdict — or the countdown when armed | the only Lock Screen family with room for two labelled facts |
| `accessoryInline` | **no** | — | one unlabelled line: no moon, no state, no date word. It would print `7h 13m · 92` and be unreadable a week later. Deferred (§W8) |
| `systemLarge`, `systemExtraLarge`, iPad families | **no** | — | the app is iPhone-only and the tile is one fact wide; a large widget wants the chart, i.e. motion data in the container |

`SleepAccessoryWidget` is a **second `Widget` with its own kind, in the same `WidgetBundle`** — not
two more families on the existing one. `containerBackground(for: .widget)` is applied per
configuration, and the accessory families must draw the system material
(`AccessoryWidgetBackground()`) while the Home Screen families draw `NightBackground()`. One kind
cannot do both.

### W2.2 The state matrix — four surfaces, ten states

Every cell is a rendering rule with a named data source. Nothing is invented at render time.

| # | State | Condition (evaluated at `entry.date`) | `systemSmall` | `systemMedium` | `accessoryCircular` | `accessoryRectangular` |
|---|---|---|---|---|---|---|
| 1 | placeholder | `placeholder(in:)`, and `context.isPreview` with no data | moon + `7h 13m` | + `Last night · tap to start` | moon + `7h 13m` | `Last night` / `7h 13m` / `Score 92 · Excellent` |
| 2 | no data | `phase == .idle ∧ lastNightEndedAt == nil` | `No night yet` | `Tap the moon to start` | `moon` outline + `—` | `No night yet` / `Tap to start` |
| 3 | last night, fresh | `lastNightEndedAt` today or yesterday | duration | duration + `This morning` / `Last night` + `· tap to start` | **score** (`92`), else duration | `This morning`/`Last night` / duration / `Score 92 · Excellent` or `No score yet` |
| 4 | last night, aged | 2–6 calendar days old | `—` | duration + `3 days ago · tap to start` | `—` (no undated number) | `3 days ago` / duration / score line if present |
| 5 | no recent night | ≥ 7 calendar days old | `—` | `No recent nights` | `—` | `No recent nights` / `Tap to start` |
| 6 | armed | `phase == .armed ∧ now < armedStartsAt` | `Starts 00:30` (duration if there is one) | + `Armed · tap to start now` | `moon.stars.fill` + `00:30` | `Armed for 00:30` / `in 1 hr, 7 min` / `Tap to start now` |
| 7 | armed, overdue | `phase == .armed ∧ now > armedStartsAt + armedGrace` | duration | + `Armed night didn't start` | `moon.fill` + `—` | `Armed night didn't start` / `Tap to open` |
| 8 | recording | `phase == .recording` | live timer | timer + `Listening · tap to stop` | `waveform` + timer | `Listening` / timer / `since 01:12 · tap to stop` |
| 9 | redacted | system privacy rendering | value bar only | value + caption bars | value bar; moon unredacted | value + detail bars; state line readable |
| 10 | dead channel | `WidgetStore.load() == nil` | = 2 | = 2 | = 2 | = 2 |

States 1–8 and 10 are rendered by `scripts/render-widget.swift` into stills; state 9 is asserted by
inspection on device (the system owns the bars).

### W2.3 Element → data source (the acceptance table)

| Element | Surfaces | Data source |
|---|---|---|
| state glyph (`moon`, `moon.fill`, `moon.stars.fill`, `waveform`) | all four | `WidgetSnapshot.phase` → mapping in §W4.4 |
| duration `7h 13m` | all four | `WidgetSnapshot.lastNightSeconds` → `WidgetSnapshot.durationLabel(seconds:)` (round 1 keeps it identical to `SleepSession.durationLabel`) |
| live timer `3:41:22` | all four | `WidgetSnapshot.startedAt` + `Text(_, style: .timer)` — system-drawn, needs no reload |
| armed clock `00:30` | small, circular | `WidgetSnapshot.armedStartsAt` + `Text(_, style: .time)` |
| countdown `in 1 hr, 7 min` | rectangular | `WidgetSnapshot.armedStartsAt` + `Text(_, style: .relative)` — system-drawn |
| score `92` | circular (primary), rectangular | **new** `WidgetSnapshot.lastNightScore` |
| verdict `Excellent` | rectangular | `SleepScore.band(for: score).verdictWord` — `SleepScore.swift` is compiled into the extension (§W6.1), so the words and edges are the app's, not a copy |
| date word `Last night` / `3 days ago` | medium caption, rectangular | `WidgetSnapshot.lastNightEndedAt` + `Calendar` (§W4.3) |
| `No score yet` | rectangular | `lastNightScore == nil ∧ lastNightEndedAt != nil` |
| `No recent nights` | medium, rectangular | age ≥ 7 days (§W4.3) |
| redaction | circular, rectangular | `.privacySensitive()` markers (§W4.5) |
| accessibility label | all four | composed from the same fields, exact strings in §W4.6 |

### W2.4 Amendments to round-1 decisions (numbered; round-1 text is not rewritten)

**Amendment W-1 — a wordless surface must not carry an undated number.** Round 1 §2 makes
`systemSmall` render `lastNightSeconds` unconditionally. From v1, `systemSmall` and
`accessoryCircular` show `—` once the night is older than one calendar day (states 4 and 5):
`7h 13m` under a moon with no caption reads as *last night*, and at 8 days old that is a lie. The
dated surfaces (`systemMedium`, `accessoryRectangular`) keep the number and carry the age word.
Same honesty rule as `— · No score yet`, applied to the number instead of the score.

**Amendment W-2 — the automatic reload interval moves from 15 to 30 minutes.** v1 doubles the
number of kinds, so every app-driven reload becomes two; WidgetKit's per-widget daily budget
(~40–70) is the binding constraint, and every real transition is app-driven (§W4.1). Nothing
user-visible depends on the interval: the timer and the countdown are system-drawn text.

**Amendment W-3 — two cells of §W2.2 that were never decided.** QC found both at `1561bb5`; both
already behave sensibly; neither was ever written down. Decided here, appended after W-1 and W-2,
with the shipped rendering unchanged. (Not to be confused with gate check **W-3** in §W6.2, which
asserts the two widget kinds differ and `armedGrace == 7200` — the W-n namespace has held both
amendments and checks since W-1.)

**W-3.1 — The 2-hour grace window is state 6 (armed), not state 7 (overdue), on all four
surfaces.** Row 6 ends at `now < armedStartsAt`; row 7 begins at `now > armedStartsAt +
armedGrace`. The window between them — `armedStartsAt ≤ now ≤ armedStartsAt + armedGrace` —
belongs to neither row, which is why the matrix never decided it. It is **armed throughout**: the
crescent stays flat `Theme.gold` (N-1), the accessory glyph stays `moon.stars.fill`, the press
still starts the night, and nothing is "overdue" until grace actually expires. Exactly one element
changes, and only on the surface that owns a *countdown*: `accessoryRectangular`'s second line
becomes `Waiting to start` in place of `in 1 hr, 7 min`, because `Text(_, style: .relative)` on a
past instant reads `12 min ago` — the one string the passing instant falsifies. Every other cell
stays row 6's:

| Surface | Armed, `now < armedStartsAt` (row 6) | Grace, `armedStartsAt ≤ now ≤ start + 2 h` | Why the cell holds |
|---|---|---|---|
| `systemSmall` | `Starts 00:30`, or the duration when there is a previous night (N-8; `—` when that night is aged, W-3.2) | the value slot only: the fresh previous night's duration, else `—` | no countdown to go negative and no caption to carry a word; the gold crescent is the armed message |
| `systemMedium` | value + `Armed · tap to start now` | the same value + `Waiting to start · tap to start now` | the caption is the line this surface can afford, and it is the one that changes |
| `accessoryCircular` | `moon.stars.fill` + `00:30` | `moon.stars.fill` + `00:30` | the value is the absolute clock, not a countdown: `00:30` still names the armed instant |
| `accessoryRectangular` | `Armed for 00:30` / `in 1 hr, 7 min` / `Tap to start now` | `Armed for 00:30` / `Waiting to start` / `Tap to start now` | only the relative line is falsified; the header and the hint stay true |

Grace ends at exactly the instant row 7 begins, so there is no third threshold and no schedule
beyond the two entry dates `WidgetCopy.entryDates` already queues (`armedStartsAt + 1` and
`armedStartsAt + armedGrace + 1`). Two consequences are recorded rather than left to be
rediscovered: (a) the grace accessibility label is `Sleep Tight. Waiting to start. Start recording
now.` on both accessory families, so the clock that `accessoryCircular` draws as its value and
`accessoryRectangular` draws in its header is not spoken — the one case in the matrix where a label
drops a value its surface shows. Fixing it is a label change (§W4.6) and belongs with the round-3
accessibility pass, not with this amendment. (b) `systemSmall` with no usable previous night is
the thinnest cell of the four — a bare `—` under a gold crescent for the length of the window,
because neither a stale clock nor a word fits there. Giving it a third string is a new amendment,
not a re-reading of this one.

**W-3.2 — Armed with a previous night ≥ 2 calendar days old: `systemSmall` shows `—`. Amendment
W-1 beats design note N-8.** Row 6's small cell is `Starts 00:30` *(duration if there is one)*, and
N-8 (`docs/DESIGN-widget.md` §9) resolves the parenthesis as "the duration when there is a previous
night, `Starts 00:30` only when there is none". With a previous night 2–6 calendar days old the two
rules collide: N-8 says render the duration, W-1 says a wordless surface must not carry an undated
number. **W-1 wins.** It is an amendment to the round-1 contract; N-8 is a note resolving a cell the
plan left open; a note cannot reopen a decided rule. N-8's fallback is also conditioned on there
being *no* previous night — not on one whose number has been refused — so it does not fire and the
tile does not quietly substitute the clock. The cell is `—`: the armed fact is the gold crescent,
and the reason the number is missing is that nothing on this surface can date it.

| Surface | Armed + previous night ≥ 2 calendar days old | Rule |
|---|---|---|
| `systemSmall` | `—` | W-1 (wordless) beats N-8 |
| `systemMedium` | duration + `Armed · tap to start now` | row 6 as written; W-1 is scoped to wordless surfaces and this one has a caption |
| `accessoryCircular` | `00:30` | the clock is row 6's value; the duration is never drawn here while armed |
| `accessoryRectangular` | `Armed for 00:30` / `in …` / `Tap to start now` | row 6 draws no duration at all |

One consequence is recorded rather than papered over: `systemMedium` is the only surface where a
2–6-day-old duration renders without an age word *while armed*, because row 6's caption is
`Armed · tap to start now` and not a date word. That is row 6 as written and W-3.2 does not change
it — W-1's rule is about a surface with no caption, and medium has one — but an amendment that
wants `3 days ago` in the armed caption changes row 6, not W-1.

## W3. Data contract

### W3.1 The snapshot

`WidgetSnapshot` in `ios/Shared/WidgetShared.swift`, compiled into **both** targets. v1 adds exactly
one key; the type stays the whole contract.

| Key | JSON type | Nil? | Written from | Meaning |
|---|---|---|---|---|
| `phase` | string, one of `idle` / `armed` / `recording` | no | `SleepSessionManager.state` | which of the three exclusive app states the night is in |
| `startedAt` | ISO-8601 string | yes | `currentSession.startedAt` while `.recording` | origin of the live timer |
| `armedStartsAt` | ISO-8601 string | yes | `NightPlan.start` while `.armed` | what the clock and the countdown count to |
| `lastNightSeconds` | int ≥ 0 | yes | `savedSessions.first.endedAt − .startedAt` | last finished night's length |
| `lastNightEndedAt` | ISO-8601 string | yes | that same session's `endedAt` | date word + staleness |
| **`lastNightScore`** | int 0…100 | yes | `InsightsStore.score(for:)` at publish time | frozen headline score of the same night |

Rules:

1. **One writer.** Only `WidgetSync.publish()` writes the snapshot; `SleepSessionManager` must
   never mention the widget (round-1 gate check 8 keeps that enforced).
2. **Identity lock.** `lastNightSeconds`, `lastNightEndedAt` and `lastNightScore` come from one pass
   over the *same* session (`savedSessions.first(where: { $0.endedAt != nil })`). A tile mixing one
   night's duration with another night's score is the bug this contract exists to make impossible.
3. **The score is frozen, not derived, in the extension.** The estimator's input is not in the blob;
   `SleepPhaseEstimator.swift` stays out of the extension; and a frozen value is harness-assertable.
   `nil` means "no usable estimate" and renders `No score yet` / `—`, **never** `0`.
4. **Where the app gets it.** `InsightsStore.score(for:)` — cache-first, at most one phase-estimation
   run per night per install, the same call the recording card makes. Memoised in `WidgetSync` on
   `(sessionID, MorningNoteStore.note(for: sessionID)?.rawValue)`, so a publish storm cannot re-run
   the estimator and a changed note cannot keep the old score.
5. **A morning note changes the score, so it must reach the tile.** `MorningNoteStore.set/delete`
   posts `Notification.Name.insightsMorningNoteChanged`; `WidgetSync` observes it and calls
   `republish()` (which clears the memo). Without this the tile keeps a score the app no longer
   shows — `restless` is the one input that moves the number after the fact.
6. **Compatibility is additive only.** New keys are optional; synthesised `Codable` decodes them with
   `decodeIfPresent`, so a v1 blob renders in a v2 widget as `No score yet`, and a v2 blob renders
   in a v1 widget (unknown key ignored). Never rename, retype or repurpose an existing key.
7. **Wire format.** `JSONEncoder`/`JSONDecoder` with `.iso8601` dates (round-1 check 2 asserts the
   spelling). `lastNightScore` is a plain `Int`; `WidgetStore.save` clamps to `0...100` as defence in
   depth — the only producer already returns that range — and the harness asserts the clamp.

### W3.2 The command (unchanged)

`WidgetCommand.start|stop`, one item, `takePendingCommand()` removes before acting (round 1 §4). v1
adds no command: the accessory families press the **same** two intents, because start and stop are
the only two things a widget may do here.

## W4. Timeline, refresh, staleness, privacy

### W4.1 What triggers a reload (exhaustive)

App → `WidgetCenter.shared.reloadTimelines(ofKind:)` for **both** kinds, from `WidgetSync` only:

| # | Trigger | Why it must reload |
|---|---|---|
| 1 | `attach()` on launch | a press that arrived while the app was dead; a snapshot the app never wrote |
| 2 | any change to `state` / `currentSession` / `savedSessions` | start, stop, arm, disarm, delete, analysis finishing |
| 3 | `scenePhase → .active` → `republish()` | the score only exists once a chart cache does; a note or a deletion can change it without a state change |
| 4 | `insightsMorningNoteChanged` | the note changes the score (§W3.1 rule 5) |
| 5 | after a pending command is drained | the press already changed state (2); this covers the no-op press |

Change gate kept from round 1: `publish()` returns before writing when the new snapshot equals the
last one it wrote, so a metering tick cannot become a file write plus a reload. `republish()` is the
only way to force a write, and it re-derives from the manager instead of restoring a captured copy.

### W4.2 The widget's own timeline

| Snapshot state | Entries | Policy |
|---|---|---|
| idle (any) | `[now]` | `.after(now + 30 min)` |
| recording | `[now]` | `.after(now + 30 min)` — the timer is text; the entry exists only so a dead app's tile is re-read |
| armed | `[now]`, `armedStartsAt + 1 s` (if future), `armedStartsAt + armedGrace + 1 s` (if future) | `.after(now + 30 min)` |

`WidgetBridge.armedGrace: TimeInterval = 2 * 3600` lives in shared code so the provider's entries and
the overdue rule cannot disagree. No `.never`, no `.atEnd`: a tile must be able to recover from an
app that died mid-night without the user touching anything.

**No background work**: no `BGAppRefreshTask`, no push, no polling, no `URLSession` in the
extension. The tile is right because the app writes when things happen, and the two live readouts
(timer, countdown) are system-drawn.

### W4.3 Staleness, computed at render from `entry.date`

| Signal | Threshold | Effect |
|---|---|---|
| age of `lastNightEndedAt` | ended today | dated surfaces say `This morning` |
| | ended yesterday | `Last night` |
| | 2…6 calendar days | `N days ago`; wordless surfaces show `—` (Amendment W-1) |
| | ≥ 7 calendar days | `No recent nights`; duration **and** score drawn on no surface |
| `armedStartsAt` passed | > `armedGrace` (2 h) | state 7: `Armed night didn't start`, countdown removed — an armed marker outliving its night is a fact the tile must not hide |
| `WidgetStore.load() == nil` | — | state 2 (`No night yet`), never a blank tile; the app logs the channel so a dead bridge is visible in `-widget.probe` |

Calendar days, not 24-hour windows: a night that ended at 07:00 is `This morning` all day and
`Last night` after midnight. The 7-day cutoff was chosen over "always show the newest night" because
two numbers a month apart under the same moon is precisely the confident-but-wrong reading
`SleepScore` refuses to produce.

### W4.4 Glyphs (monochrome-safe)

The Lock Screen renders accessory widgets in the system's vibrant material, which flattens custom
gradients — so accessory families carry state by **shape + text**, never by colour, and use only
`.primary` / `.secondary` styles. No `WidgetTheme.cream` / `gold` / `coral` in those views.

| State | `accessoryCircular` glyph | `accessoryRectangular` |
|---|---|---|
| idle, no data | `moon` | text only |
| idle, with a night | `moon.fill` | text only |
| armed | `moon.stars.fill` | text only |
| recording | `waveform` | text only |

All four exist on iOS 17 and must pass `scripts/ios.sh symbols` (the pre-build SF Symbol gate, which
currently resolves 41 names).

### W4.5 Placeholder and privacy (redaction)

| Concern | Rule |
|---|---|
| `placeholder(in:)` | the canonical illustrative night: `7h 13m`, score `92` → `Excellent`. A gallery tile must show the *shape*; these are the only invented values in the feature |
| `getSnapshot(in:)` | `context.isPreview ? (load() ?? sample) : (load() ?? WidgetSnapshot())` — the gallery may show a sample, a real tile may not promise data nobody recorded |
| `.privacySensitive()` on | the **score**, the **verdict word**, and — in accessory families only — the **duration**. Not the moon, not the state word, not the armed clock |
| why exactly that | the Lock Screen is visible without unlocking; the Home Screen is not. A score is a health judgement about its owner; a duration is the feature's headline. Marking the moon too would hide which app the tile belongs to |
| redacted layout | every value sits in a fixed-height frame and the moon is `.unredacted()`, so the system's bars replace the *number* while the tile keeps its identity and its hit target |
| accessibility under redaction | redaction is a rendering mode, not a security boundary: the label is built from the same fields, so a label must not speak a score that is drawn as a bar (§W4.6) |

### W4.6 Accessibility labels (exact strings)

| Surface / state | Label |
|---|---|
| small, medium — idle with a night | `Sleep Tight. Last night, 7 hours 13 minutes. Score 92 of 100, Excellent. Start recording.` (date word per §W4.3; score clause omitted when `nil`) |
| small, medium — recording | `Sleep Tight. Recording since 1:12. Stop recording.` |
| circular — with score | `Sleep Tight. Sleep score 92 of 100, Excellent.` |
| circular — no score | `Sleep Tight. Last night, 7 hours 13 minutes.` |
| rectangular — armed | `Sleep Tight. Armed for 00:30, in 1 hour 7 minutes. Start recording now.` |
| rectangular — aged night | `Sleep Tight. 3 days ago, 7 hours 13 minutes. No score.` |

Durations are spoken as words, never as `7h 13m` (round-1's habit, extended).

## W5. Entitlements, capabilities, Info.plist

| # | Item | State | Evidence / action |
|---|---|---|---|
| 1 | App entitlement `keychain-access-groups = [MGUHXFAC67.com.julimuli1997.SleepTracker.shared]` | **required, present** | `ios/SleepTight.entitlements`, written by `scripts/widget-entitlements.sh` — never by hand |
| 2 | Extension entitlement, same group | **required, present** | `ios/SleepTrackerWidget/SleepTrackerWidget.entitlements` |
| 3 | App Group `group.com.julimuli1997.SleepTracker` | **blocked — do not add the key** | Both profiles grant no `application-groups` (`security cms -D` on `904a1557…`, `041c1ee8…`, 2026-11-18). Xcode then rewrites the entitlements file to `<dict/>` and the build still succeeds. Upgrade path = portal capability + two keys, zero code (`WidgetStore` picks the container at runtime) |
| 4 | Extension Info.plist | **required, present**: `NSExtensionPointIdentifier = com.apple.widgetkit-extension`, `CFBundlePackageType = XPC!` | `ios/SleepTrackerWidget/Info.plist` |
| 5 | Usage-description keys | **none needed** | no microphone, no motion, no HealthKit, no location, no speech in the extension |
| 6 | HealthKit | **must stay off** | `SleepTightHealthKitEnabled = false`; `ios/SleepTight.healthkit.entitlements` stays `<dict/>`. The widget reads no Health data, so v1 needs no Health capability |
| 7 | Deployment target | **17.0** on both targets (accessory families need ≥ 16; `.containerBackground` needs ≥ 17) | `ios/project.yml` `options.deploymentTarget` |
| 8 | New SF Symbols | `moon`, `moon.fill`, `moon.stars.fill`, `waveform` must resolve | `scripts/ios.sh symbols` |
| 9 | Version keys | **closed**: `scripts/version.sh check` now covers `ios/SleepTrackerWidget/Info.plist` as well as `project.yml`, so the appex cannot ship a stale version string. It was written as "gap to close this round" when the plist still hard-coded `0.4.2` / `10` | `scripts/version.sh check` — currently passes at 0.5.0 (build 14) |
| 10 | Unsigned simulator build | must keep working | `scripts/ios.sh build` (`CODE_SIGNING_ALLOWED=NO`) |

No `Info.plist` key is added by v1. Nothing in §W2 needs a capability the app does not already carry.

## W6. What the implementer touches

### W6.1 Files

| File | Change |
|---|---|
| `ios/Shared/WidgetShared.swift` | `+ lastNightScore: Int?`, `+ WidgetBridge.accessoryWidgetKind`, `+ WidgetBridge.armedGrace`, `+ WidgetSnapshot.sample` |
| `ios/Shared/WidgetCopy.swift` *(new)* | `NightAge` classification + date words + countdown/label strings as pure functions, so copy is harness-assertable without SwiftUI |
| `ios/SleepTrackerWidget/SleepAccessoryWidget.swift` *(new)* | second `Widget`, kind `SleepAccessoryWidget`, families `[.accessoryCircular, .accessoryRectangular]`, `.containerBackground(for: .widget) { AccessoryWidgetBackground() }`, same provider shape |
| `ios/SleepTrackerWidget/SleepAccessoryWidgetView.swift` *(new)* | the two accessory layouts (§W2.2), `.privacySensitive()` marks, accessibility labels (§W4.6) |
| `ios/SleepTrackerWidget/SleepTimeWidgetView.swift` | Amendment W-1 only (`—` for aged nights) |
| `ios/SleepTrackerWidget/SleepTimeWidget.swift` | timeline entries + 30-min policy (§W4.2), `sample` in `placeholder`/preview |
| `ios/SleepTracker/Services/WidgetSync.swift` | freeze `lastNightScore` (memoised), `republish()` on `.active`, observe `insightsMorningNoteChanged`, reload **both** kinds |
| `ios/SleepTracker/SleepTrackerApp.swift` | `republish()` on `scenePhase == .active`, next to the existing `drainCommands()` |
| `ios/SleepTracker/Services/MorningNoteStore.swift` | post `insightsMorningNoteChanged` from `set`/`delete` |
| `ios/project.yml` | widget target sources += `SleepTracker/Models/SleepStage.swift`, `SleepTracker/Services/SleepScore.swift` — both `Foundation`-only by design, so the extension gets the real band edges instead of a mirrored copy |
| `scripts/verify-widget-bridge.swift` | checks W-1…W-6 (§W6.2) |
| `scripts/check.sh` | `widget-bridge` inputs += the two files above |
| `scripts/render-widget.swift` | render both accessory families × states → `docs/design/screenshots/widget-accessory-*.png` |
| `scripts/version.sh` | check the widget `Info.plist` too |
| `docs/widget.md` | one pointer line to this section; no duplicated content |

### W6.2 Gate additions (`scripts/verify-widget-bridge.swift`, appended after check 5)

| Check | Assertion |
|---|---|
| W-1 | score wiring: `92` encodes as an int and round-trips; a blob without the key decodes to `nil` (v1 compatibility); `WidgetStore.save` clamps `101 → 100` and `-1 → 0` |
| W-2 | age copy at fixed anchors: ended 10 min ago → `This morning`, 20 h → `Last night`, 3 d → `3 days ago`, 7 d → `No recent nights`; wordless surfaces yield `—` at every anchor ≥ 2 d |
| W-3 | `SleepAccessoryWidget != SleepTimeWidget`, both non-empty; `armedGrace == 7200`; the accessory `StaticConfiguration` is built from the shared kind |
| W-4 | `SleepScore.band(for:)` reaches the extension's compiled sources: 0…100 sweep covers the four verdict words, with 85/84, 70/69, 55/54 the edges (`verify-sleep-score.swift` stays the formula's floor) |
| W-5 | the extension compiles **no** `SleepPhaseEstimator`, `InsightsStore`, `AVAudio*`, `CoreMotion` (grep gate, extends round-1 check 8) |
| W-6 | one wording, widened: the duration string for the same seconds is identical in `WidgetSnapshot.durationLabel`, `SleepSession.durationLabel` and the accessory label (round-1 check 1, kept green) |

### W6.3 Commands

```bash
scripts/check.sh                     # 16/16 at 31eae03 (15 Swift harnesses + doctor-guard); widget-bridge 134 checks
scripts/ios.sh build && scripts/ios.sh symbols
scripts/version.sh check
swiftc -D WIDGET_RENDER -parse-as-library -O -o /tmp/render-widget \
  scripts/render-widget.swift \
  ios/SleepTrackerWidget/*.swift ios/Shared/*.swift \
  ios/SleepTracker/Models/SleepStage.swift ios/SleepTracker/Services/SleepScore.swift \
  && /tmp/render-widget
```

## W7. Acceptance (each line checkable)

1. `scripts/ios.sh build` green with `CODE_SIGNING_ALLOWED=NO`; `SleepTracker.app/PlugIns/SleepTrackerWidget.appex` embedded, `ValidateEmbeddedBinary` green.
2. A signed device build carries `keychain-access-groups` on **both** binaries and neither entitlements file was emptied.
3. All ten states of §W2.2 render for both accessory families via `render-widget.swift`; the eight round-1 Home Screen stills still render.
4. Every element in §W2.3 reads its named field; no element reads a view-local constant except the placeholder.
5. Start and stop from the Lock Screen perform the same command round-trip as the Home Screen: one press, one action (`-widget.probe`).
6. Killing the app mid-night still expires on its own: past `armedStartsAt + 2 h` the countdown is gone and state 7 renders.
7. With `lastNightScore == nil` nothing prints `0`: circular shows the duration, rectangular shows `No score yet`.
8. A night 8 days old renders `No recent nights` on the accessory families and `—` on `systemSmall`; no surface prints its duration.
9. On a locked device the score, verdict and (accessory) duration are bars; the moon and the state word stay readable.
10. `scripts/check.sh`, `scripts/ios.sh symbols`, `scripts/version.sh check` all green.

## W8. Out of scope for v1 (explicit)

| Not in v1 | Why |
|---|---|
| `accessoryInline` | one unlabelled line: no moon, no state, no date word (§W2.1) |
| `systemLarge` / `systemExtraLarge` / iPad families | needs the chart, i.e. motion data in the container — the opposite of this contract |
| Trend / average / phase breakdown / event counts | the snapshot stays six fields; a trend needs history in the blob and its own privacy story |
| Live Activity / Dynamic Island | `ActivityKit` is round-1 §9's better 6 a.m. stop; a second surface with its own lifecycle, not a widget |
| Control Center `ControlWidget` (iOS 18) | same bridge, later chrome; 17.0 is the target |
| Controls beyond start/stop (snooze, "felt rested") | a note is a judgement; the widget's job is the night's state |
| Push / server-driven refresh | local-first by architecture |
| `BGAppRefreshTask` | the tile is right without it (§W4.2); battery and review cost for nothing |
| HealthKit / Apple Sleep comparison | capability off; the tile must not read a source the app itself cannot read |
| App Group migration | blocked by provisioning (§W5 #3); zero-code upgrade documented |
| Deep links (`.widgetURL`, `sleeptight://`) | the app registers no URL scheme, and every surface is a button, so nothing needs a link. A scheme is a separate change with its own review |
| Localisation beyond the app's current English | the app has none yet; two copies of the strings would drift |
| Pinning the tinted rendering mode on a customised Home Screen | round-1 §9.5 stays open; the accessory families are monochrome-safe by construction (§W4.4) |

## W9. Risks to verify on device (not decidable from a simulator)

| Risk | Why it matters | Cheap probe |
|---|---|---|
| A `Button(intent:)` inside the accessory families performs | Lock Screen interactivity is iOS 17+ and per-family; if it does not fire, the fallback is `.widgetURL`, which needs a URL scheme (out of scope) — so v1 would ship a read-only Lock Screen | press both families on the phone, watch `-widget.probe` |
| The keychain item is readable by the extension before first unlock | `kSecAttrAccessibleAfterFirstUnlock` is why a tile after a reboot shows state 2 instead of crashing | reboot, read the Lock Screen, unlock, read again |
| `AccessoryWidgetBackground()` against the rectangular system material | a doubled material shows as a grey slab behind the text | device still, both families |
| The 2-hour armed grace | only a real armed night that fails to start proves it | `-arming.window` override (minutes, not a night) |
