# Sleep Score — Design Contract (UI lane)

Owner: @app-designer · 2026-11-13 · branch `design/sleep-score`
Companion artifact: `docs/design/sleep-score-mockup.html` (open in a browser)

This is the UI half of the sleep-score feature. It exists so @planing-and-scafolding
can encode these items verbatim as acceptance criteria in `docs/PLAN.md`, and so
@dev-jobs can shape the score type around the state contract below. Nothing here
is implemented yet — the shape needs the user's pick first.

## Source of truth

- The score is computed by the framework-free `SleepScore` type (dev-jobs lane),
  built on `SleepPhaseEstimator` / `SleepStageSummary` + session duration.
- **The UI never computes or repairs a score.** It renders `SleepScore` output
  as-is: `Int 0…100` or the explicit absence of a value.

## Rendered states (exactly two)

1. **Score present** — number + verdict word + verdict colour.
2. **Score absent** — `—` + "No score yet" (V3 shape: neutral pill, no ring —
   see the V3 gate spec below; the mockup's no-score panel is drawn in V1's
   shape for illustration).
   A missing score is never rendered as `0` and never rendered in coral:
   "no data" ≠ "slept badly".

Recording / analyzing states are untouched; the score only appears on a
finished night with an analysis.

## Verdict bands (proposal — planner owns the numbers)

| Band | Verdict colour |
|---|---|
| 85+ Excellent / 70–84 Good | `Theme.mint` |
| 55–69 Fair | `Theme.goldInk` |
| < 55 Low | `Theme.coral` |

Colour is the second encoding; the verdict word always carries the meaning —
same pattern as the hypnogram phases. No new palette entries.

## Placement

- **Round 1 (this decision):** the existing analysis card on the Sleep tab
  (`analysisCard(for:)`). Shape picked: **V3 — verdict pill in the existing
  header** (user, 13 Nov 2026). Gate spec below.
- **Round 2 (after round 1 lands):** History *rows* (list mode) adopt the same
  verdict treatment. Designed separately, element by element.
- **Graph mode (History), 2026-11-13:** ruled under **"Score on the graph —
  placement ruling"** below; its own round on the score-on-graph branch.
- **Carry-over logged from the round-1 review (not fixed in round 1):** at
  accessibility sizes the analysis card's bottom sits behind the floating
  tab bar — the "Analyze again" button is occluded at the initial scroll
  position (surfaced by the AX frames; pre-existing inset geometry, one row
  taller under the pill's relocation; content stays scroll-reachable). The
  score element itself never clips. Out of scope for the score feature by
  the frozen "other content unchanged" criterion; it takes its own line
  item next to the History adoption, with the user's scoping.

## V3 gate spec (normative for the View lane)

The pill is the app's existing `StatusPill` (Views/Theme.swift) — the mockup's
`.pill` CSS mirrors it line for line (caption2 semibold, 9/4 padding, capsule
filled with the same colour at 0.14, foreground the colour itself). No new
component.

- **Slot:** trailing edge of the analysis card header row **when the row can
  hold it**; when it would squeeze or wrap the title/meta (the wide absence
  chip at 402 pt, larger type), it relocates to its own line directly below
  the meta, start-aligned in the text column — same capsule, same token, same
  strings (SwiftUI `ViewThatFits(in: .horizontal)`: one trailing layout plus
  one below-meta layout, no state-based branching). Title/meta never wrap;
  the scoreless wrap seen in the round-1 screenshots is rejected on review.
- **Present:** `StatusPill(text: "78 · Good", color: <band token>)` — one
  string, middle dot with spaces; band tokens per the table above. These
  tokens already ship in this exact pill treatment in History rows in both
  colour schemes; the screenshot check in both modes still gates.
- **Absent:** `StatusPill(text: "— · No score yet", color: .secondary)` —
  same slot, same capsule, neutral. No ring anywhere in V3, never "0", never
  coral (`.secondary` already sees card use, e.g. SoundsView).
- **Running / analysing:** no pill at all — the score only ever renders on a
  finished night with an analysis.
- **One resolve:** the score is read once per card appearance into `@State`
  (`task`/`onAppear`); `body` never triggers the estimator — the per-redraw
  call QC flagged is a stutter on the headline card, not a theoretical risk.
- **Tabular numerals:** additive optional `StatusPill` parameter, default
  `false`; History call sites stay byte-identical (verify by diff).
- **Dynamic Type:** scales with caption2; the pill's own text never wraps
  and never truncates — when the row can't hold it at any size it relocates
  below the meta (the AX branch shipped in `2720a26` is thereby the general
  rule, not an accessibility special case). Never `.lineLimit(1)`, never
  clips (AX5).
- **VoiceOver:** the pill is one element — present: "Sleep quality: 78.
  Good." — absent: "Sleep quality: no score yet."

Round-1 ring wording elsewhere (contract rendered states above, PLAN §5)
predates the pick and describes V1's shape only.

## Tokens & restraint

- Existing tokens only: `Theme.mint/goldInk/coral`, `Theme.surface`,
  `theme.radius = 24`, `.rounded` design springs as already used. No new
  colours, no motion beyond the existing card springs, no decoration anywhere
  else on the screen (standing user directive — scope is exactly this element).
- Non-interactive in round 1: no tap target to size, no navigation.

## Accessibility

- Numbers `monospacedDigit()` (tabular), cream number on card ≥ 4.5:1
  contrast in both light and dark modes.
- Dynamic Type: the element scales with the body font; V1's in-ring number
  falls out of the ring to a text row at larger accessibility sizes.
- VoiceOver: present → "Sleep quality: 78. Good."; absent → "Sleep quality:
  no score yet."

## Acceptance criteria for PLAN.md (checkbox-ready)

- [ ] Score renders **only** from `SleepScore`'s output; Views contain no
      scoring math (grep-verifiable: no arithmetic on phase data in Views).
- [ ] Nil score renders `—` + "No score yet"; the string "0" never appears
      for a scoreless night in any state.
- [ ] Verdict word + colour follow the band table; word and colour never
      disagree; unknown bands fall back to secondary styling, not coral.
- [ ] VoiceOver labels match the strings above; Dynamic Type up to AX5 keeps
      the element readable without clipping.
- [ ] The analysis card's other content (title, meta, Analyze button, error
      row) is unchanged; no other screen element is modified.

## Score on the graph — placement ruling (13 Nov 2026)

Addendum for the score-on-graph round (`docs/PLAN.md` §4 on branch
`feat/score-on-graph`, cut at `64376ba`). Companion artifact:
`docs/design/score-on-graph-mockup.html` (+ its `.png` — six phone frames:
G1 / G2 / G3 candidates, G1's inherited narrow fallback, G1's scoreless state,
G1 dark). The capsule, tokens, strings, predicate and VoiceOver copy are
**frozen from round 1**; this ruling decides only the slot. §E records the
adoption.

### Host rows (`InsightsView.swift` @ `64376ba`)

- Chart card header row: **241–248** — `HStack(.firstTextBaseline)`:
  `Label("Estimated hypnogram", systemImage:)` (subheadline semibold) +
  unconditioned `Text("NN% confidence")` (caption2, secondary).
- Summary card header row: **463–471** — `SectionLabel("This night")` +
  `Spacer` + caption2 "of Xh Ym covered", printed only while
  `summary.coveredSeconds > 0`.

### The ruling: G1 — the chart card's header row, outermost trailing edge

The verdict pill joins the chart card's header row, after the confidence
caption. Why it outranks the others:

1. **Proximity.** The pill grades this plot, on the screen's first and
   dominant card — the same figure-and-caption adjacency round 1 shipped
   (verdict in the header of the card that presents the night). The user asked
   for the score "on the graph"; G1 answers that literally.
2. **The row is already the estimate's honesty line.** "Estimated hypnogram"
   (it is an estimate) · "NN% confidence" (how confident) · verdict (what it
   adds up to) — three claims about one estimate, in one reading order:
   strong title → quiet metadata → coloured conclusion. G2 separates the
   verdict from the provenance captions it belongs with.
3. **Not over the breakdown.** "This night" is the components card; a grade
   sitting directly above the four tiles it is computed from reads as their
   sub-total. The graph card carries no other coloured number, so the pill is
   unopposed there.
4. **Cost is one call site.** Estimated widths at standard type on the
   402-pt phone: title ≈164 pt + confidence caption ≈74 pt + pill ≈73 pt —
   fits the ≈338-pt card column; narrower widths and larger AX sizes take the
   inherited relocation (§A), so no new layout logic of any kind.

**G3 (own line above the header) is rejected**, not kept as a candidate: an
always-on extra row on the app's tallest card, duplicating the relocation
rendering as unconditional chrome, and an orphan chip detached from the text
it grades. Only under explicit user insistence, and then treated as a
redesigned card top that needs its own mock round.

**G2 stays alive as the fallback** — it is a working, roomier row
(estimated ≈257 pt), fully specced in §A, so a pick costs nothing. It is not
the ruling for the reasons above.

### §A The adopted spec — G1, picked by the user (13 Nov 2026) — normative

- **G1 (adopted):** two `ViewThatFits(in: .horizontal)` children —
  (a) the existing header row **+ pill trailing after the confidence caption**;
  (b) the existing header row unchanged **+ pill on its own line directly
  below, start-aligned** — same capsule, same tokens, same strings. One rule,
  no state-based branch.
- **Accepted consequence — the below-meta line is the shipped layout, not a
  defect.** When `ViewThatFits` moves the pill under the meta, the chart
  card's header renders on two lines. Width expectations (estimates, settled
  by the render that gates): the scored pill rides in-row at 402-pt-class
  standard type and takes the below-meta line at 375/390-pt-class widths; the
  wide absence pill ("— · No score yet") takes it on **every** supported
  width. That is the same one-placement rule round 1 shipped on the analysis
  card (`c6dfba5`, `ViewThatFits` in `RecordingView`) — gate the per-width
  rendering against this document; the graph screen's frames are new
  baselines (§C) and no round-1 card frame is a diff target for the graph
  header.
- **G2 — recorded alternative, superseded by the pick; not a gate criterion.**
  Same two children with the summary card's header row as host —
  (a) **+ pill trailing after "of Xh Ym covered"**; (b) pill on its own line
  below that row. Kept in prose only for the record.
- Both `ViewThatFits` children (the adopted rendering): title/meta never
  wrap; never `lineLimit(1)`; never clips through AX5.

### §B Frozen, inherited from round 1

- The shipped `StatusPill`, **`monospacedDigits: true`** — the parameter
  already exists (Theme.swift:285–291); **no Theme change is needed this
  round**; every other call site stays byte-identical.
- Strings: `"78 · Good"` / `"— · No score yet"`, band tokens per this
  contract's verdict table; unknown band → secondary, never coral; "0" never
  appears for a scoreless night.
- Predicate on this screen, exactly plan §2: pill renders iff the night is
  finished, `session.analyzedAt != nil`, and
  `sessionManager.analyzingSessionID != session.id`; running/analysing →
  nothing (not even the neutral pill).
- Resolve rule: the pill's *visibility* reads only cheap predicate booleans in
  `body`; the score *value* is resolved once per change of its inputs —
  at chart load (the same `MainActor.run` block beside
  `chart = prepared`) and when `stored` is reloaded for the selected night —
  never in the render path. Same store path as the analysis card, so the two
  pills cannot disagree.
- VoiceOver: "Sleep quality: 78. Good." / "Sleep quality: no score yet." The
  pill is one element and non-interactive.

### §C Evidence set (QC gate input)

App screenshots under `docs/design/screenshots/`, named
`<slot>-<state>-<scheme>.png`: scored + scoreless + AX1 in **both** schemes,
plus one 375-pt-class width showing G1's inherited relocation, and the
same-night agreement check against the analysis-card pill — including a night
with a morning note set (it feeds the fingerprint). The graph frames are this
screen's **new baselines**; the round-1 card frames (`c6dfba5`) stay the
analysis card's baseline only — the two-line rendering at relocation widths
(§A) must not be gated as a regression.

### §D Carry-over log (named here, untouched by this round's diff)

1. The AX relocation adds a row inside the chart card; the round-1
   floating-tab-bar inset finding (Placement section, above) inherits that
   downward push — its own line item, with the user's scoping.
2. The verdict pill's light-mode text treatment is exactly the round-1 shipped
   component (band ink on the 14% band fill); re-measured informally at
   ≈4.2:1 on white — unchanged by *any* candidate slot, so it does not belong
   to this ruling; flagged for the accessibility ledger, not for this diff.

### §E Status

**G1 adopted.** The user picked G1 (13 Nov 2026, thread). §A carries the
normative G1 spec, including the accepted-consequence line QC asked for; this
addendum is complete and the implementation lane may start per plan §6. The
commit hash to adopt into `docs/PLAN.md` §4 is this document's most recent
commit on `design/score-on-graph`.
