# Analyze card: the completion state, and where the page centres

> **Superseded.** The Sleep-tab card this note describes no longer exists. Analysis is
> offered by `AnalysisStatusRow` under the graph, and the row's states are the ones in
> that file. This document is kept as the history of why the card's completion phase and
> the page centring were built the way they were; do not read it as current behaviour.

Lane `analyze-card-exit-t_470dc29b`, 2026-11-23. Touches
`ios/SleepTracker/Views/RecordingView.swift` only.

Two complaints, one cause:

1. **The card vanishes mid-sentence.** Its visibility was the durable per-night flag
   (`presence == .analyzed`). That flag flips the instant the analysis file is written,
   which is *before* the view has said anything — so there was no state left in which to
   say "done", and no state to animate out of.
2. **The main UI sits too low.** With no card, the page centred in the window
   (`ZStack` bottom = the screen's bottom edge, under the floating pill bar). The hero's
   optical centre therefore landed `(barClearance + 8) / 2 = 43 pt` below the centre of
   the area a person can actually see. With the card present the column was
   *bottom-aligned*, so the hero sat lower still.

## 1. The completion state

A presentation phase, owned by the view, separate from the durable flag:

| phase     | card                       | action slot                                  |
|-----------|----------------------------|----------------------------------------------|
| `.idle`   | offered for the last night | `Analyze this night` / `Analyze again` button |
| `.running`| held on screen             | spinner + "Transcribing, measuring, asking the model…" |
| `.done`   | held on screen             | checkmark + **"Analyzed — all done"**         |

The card's night is decided in one place:

```swift
if let held = heldNight { return held }                 // a run owns the card
guard let night = lastSavedNight,                       // otherwise the durable
      !sessionManager.isAnalyzed(night.id) else { … }   // one-shot predicate decides
```

`heldNight` is set **before** `analyzeSession` is awaited, so the presence flip the run
performs cannot take the card away. Clearing it is the dismissal.

### Timing (values, not adjectives)

| quantity                    | value                                             |
|-----------------------------|---------------------------------------------------|
| `completionHold`            | **1 200 ms** — "Analyzed — all done" is on screen this long before anything moves |
| phase crossfade             | **200 ms** ease-out (160 ms under Reduce Motion)  |
| exit + re-centring          | **spring(response: 0.45, dampingFraction: 0.9)**  |
| exit under Reduce Motion    | **180 ms linear, opacity only** — same hold, no travel |
| action-slot height          | **52 pt in all three states** (`PrimaryButtonStyle` = 16 pt + 16 pt padding + a 20-pt headline line) |

The fixed 52-pt slot is not cosmetic: the card is the column's last in-flow child, so a
row that collapsed from 52 pt (button) to 20 pt (spinner) moved the moon by 16 pt every
time a run started. Same reason the error line was always below the slot: it may grow,
but only when there is something to say.

### Exit

`.asymmetric(insertion: .opacity, removal: .move(edge: .bottom).combined(with: .opacity))`
inside the same `withAnimation` that releases `heldNight`. The card slides down out of
its own slot while the hero settles into the room it vacated — one transaction, one
curve, so the two motions read as one. Reduce Motion swaps the transition for
`.opacity` and the spring for a 180 ms linear fade; the words and the 1.2 s pause are
kept either way (feedback is not motion).

### Other senses

- `UINotificationFeedbackGenerator().notificationOccurred(.success)` at `.done`.
- `UIAccessibility.post(notification: .announcement, argument: "Analyzed — all done")`
  — the card leaves the tree before VoiceOver could read it.
- The header's trailing mint tick is **removed**: it existed only for this state, and the
  completion row is now the single checkmark. Two ticks for one fact is noise.
- The confirmation row is `.accessibilityElement(children: .combine)`, so it reads as
  one sentence, not "checkmark" + "Analyzed — all done".

### Reset

- Failure: `heldNight = nil`, phase `.idle`. The card stays (nothing was stored), the
  error line appears under the slot.
- Success: after the hold, `heldNight = nil`, phase `.idle` in the exit transaction.
  The durable predicate then says analysed → no card for that night again (the one-shot
  rule already forbids re-sending it).
- A new night saved, the last night deleted, or an analysis written from History: the
  predicate answers on the next render; nothing is held, nothing to reset.

## 2. Where the page centres

```
column = [Spacer(minLength: 0)]  hero  [Spacer(minLength: 0)]  card
         .padding(.bottom, barClearance + 8)
```

- The two equal spacers centre the hero in the room **above the card** — the card is
  part of the page composition, not an overlay.
- The trailing inset moved off the card and onto the column, so it survives the card's
  exit. `barClearance + 8` is the same number the card used to carry (78 + 8 at default
  text size), which is what keeps the card 24 pt above the capsule at rest and 32 pt at
  accessibility sizes — those measurements are unchanged.
- The hero now centres between the navigation bar and that inset, i.e. in the area that
  is actually visible, 43 pt higher than the window-centred layout it replaces.

### Numbers (iPhone 17 Pro, 402 × 874; hero 454 pt, card 146 pt measured from
`Theme.card(padding: 20)` + 40 + 14 + 52)

| state                         | hero top | hero centre | card top |
|-------------------------------|---------:|------------:|---------:|
| before, no card               |   261.5  |    488.5    |    —     |
| before, card (bottom-aligned) |   188.0  |    415.0    |   642.0  |
| **after, no card**            | **218.5**|  **445.5**  |    —     |
| **after, card (during/done)** | **145.5**|  **372.5**  |   642.0  |

Content area starts at 103 pt (below the nav bar); the column ends at 874 − 86 = 788 pt.
So the resting hero is 43 pt higher than today, and the exit glide is 73 pt over 0.45 s —
the page taking back the room the card used, not a jump.

### Small heights

`ViewThatFits` still picks the scroll fallback when hero + card + inset exceed the room
(SE 3, AX sizes). There the card is in flow in a bottom-anchored `ScrollView` exactly as
before; the exit transition is the same, but the branch swap at the end is a one-frame
change, not a glide. This is pre-existing behaviour for pages that do not fit and is not
made worse here — on a 402-pt phone (the target) the fitting branch is always taken.

## Rejected alternatives

- **Card as a bottom overlay ("zero movement").** On 402 × 874 the resting hero's content
  ends exactly at the card's top (642 pt); at one text size up, or on an SE, the card
  covers the status text. It also hides the card from `ViewThatFits`, so the scroll
  fallback could never trigger.
- **Keep the card's slot reserved after dismissal.** No movement at all, but the hero
  would sit permanently above centre on a screen with nothing below it — the "too low"
  complaint inverted.
- **Bottom-aligned hero while the card is present (today).** That is the state the
  complaint is about: the hero hugs the card and the page reads bottom-heavy.

## What still has to be proven, on a machine with Xcode

This lane ran on the Linux host (no `xcodebuild`, macOS unavailable over the tailnet),
so the diff is syntax-checked (tree-sitter, 0 errors) but not compiled. QA must:

1. `scripts/ios.sh build` — it compiles (the only risk is API spelling, not design).
2. Run one analysis on a night with a key: the card must show the spinner, then
   "Analyzed — all done" for ~1.2 s, then slide away while the moon settles 73 pt down.
3. Re-open the app: no card for that night (the one-shot rule and the predicate agree).
4. Settings → Accessibility → Motion → Reduce Motion: the words still appear and hold,
   the card only fades (180 ms), the hero still re-centres.
5. Empty/error path: remove the key, tap Analyze → the error appears under a 52-pt slot,
   the card stays and the moon does not move.
6. Measure: hero centre in the analysed steady state should be 445.5 ± 1 pt on iPhone 17
   Pro (it was 488.5), and the card's bottom edge 24 pt above the capsule at rest.
