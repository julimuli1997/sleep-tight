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
2. **Score absent** — `—` + "No score yet", track-only ring (see mockup).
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
  (`analysisCard(for:)`). Shape: V1 (ring replaces the header icon), V2 (ring
  gets its own row), or V3 (verdict pill in the existing header) — user picks.
- **Round 2 (after round 1 lands):** History rows adopt the same verdict
  treatment. Designed separately, element by element.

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
