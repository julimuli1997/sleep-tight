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
- **Round 2 (after round 1 lands):** History rows adopt the same verdict
  treatment. Designed separately, element by element.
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
