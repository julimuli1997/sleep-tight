# The widget frame: one card, two states

**Implementation record for `fix/widget-frame-t_43482a0e`** (2026-11-22), on top of
`origin/main @ 2e66ad3`. The design it implements is `t_5dccc0df` (`WIDGET-SPEC-restored-frame.md`);
this file is the *as-built* half — the numbers that shipped, the reload rules behind them, and the
evidence. Where this document and the sheet disagree, the sheet wins and this file has a bug.

The complaint was one sentence: *"the widget changes too much when a night is activated"*. It was
true, and it had two independent causes — a second layout for the recording state, and a publisher
that asked WidgetKit to redraw when nothing had changed.

---

## 1. Before

`SleepTimeWidgetView` switched on `copy.state` at the top level and called one of two independent
compositions (`idle` / `active`). A start therefore changed six things at once, and a widget cannot
animate, so the tile visibly tore down and rebuilt:

| | idle | recording | delta |
|---|---|---|---|
| moon, `systemSmall` | 46 × 44 | **absent** | the front of the card disappears |
| moon, `systemMedium` | 74 × 72 | 60 × 58 | shrinks and moves |
| value | 28 pt (small) / 38 pt (medium) | 30 pt / 32 pt | re-proportions |
| rows | 1 status line | status row **+** `since …` line | one row added |
| pill | 115 × 24 / 132 × 28, cream @ 0.10 | 104 × 36 / **70 × 44**, solid coral | role *and* size *and* fill change |
| open link | — | 44 × 44 overlay | a new control appears |
| tap target | whole card = start | **whole card = stop** | a mis-tap ends the night |

> Superseded by `fix/night-start-t_9a6a05b8` + `docs/widget-integration.md`: once starting no
> longer needs a scene, the pill itself is the start control and the card around it opens the
> app. The boxes, the sizes and the stop target below are unchanged.

`docs/design/widget/frame/before-small-{idle,recording}.png` and
`…/before-medium-{idle,recording}.png` are the rendered pair from `2e66ad3`
(`scripts/render-widget.swift`, no device needed).

The publisher had the mirror-image problem. `publish()` wrote the snapshot whenever it changed and
then called `WidgetCenter.reloadTimelines(ofKind:)` for **both** families unconditionally, so:

- the 10-minute heartbeat (`lastHeartbeatAt`) — ~50 writes and ~50 full redraws per night — drew
  identical pixels every time;
- one `stopSession()` published up to three times (`state = .idle`, the row landing in
  `savedSessions`, the on-device analysis enriching it), and the first of them carried the
  **previous** night's duration because the new row was not saved yet — two different pictures out
  of one tap, with a wrong number in between;
- `didBecomeActive()` called `republish()`, i.e. a forced redraw of both families on every
  foreground, and the morning-note notification did the same.

## 2. After: one frame per family

`ios/Shared/WidgetFrame.swift` holds the geometry and takes **no state**: `layout(family:size:)` is
a pure function of the family and the actual tile size. Every face draws the same boxes for its
family; a start swaps content inside them.

Tile coordinates, 158 × 158 and 338 × 158 (the 155 / 329 pt classes are computed from the width and
stay centred — asserted):

| Slot | `systemSmall` | `systemMedium` |
|---|---|---|
| header | (16, 52, 126, 12) · 11 pt | (16, 16, 230, 14) · 11 pt |
| emblem / moon | 36 × 34 at (61, 16) | 72 × 72 at (16, 34); ring 66 × 66, 5 pt stroke |
| value | (16, 66, 126, 26) · 26 pt | (108, 32, 138, 50) · 38 pt |
| meta | — (small keeps its caption box) | (108, 84, 138, 13) · 11 pt |
| stat | — | (250, 16, 72, 62): value 26 / compact 20, label 11 |
| action | 44 pt target (16, 98, 126, 44) | 44 pt target (108, 98, 124, 44) |
| pill | start 115 × 24 at y 101 · stop 104 × 24 at y 101 | start 124 × 30 at y 105 · stop 104 × 30 at y 105 |
| caption | (16, 127, 126, 12) centred | (250, 84, 72, 13) trailing |
| open | 44 × 44 at (114, 1) | 44 × 44 at (278, 98), bottom-right live corner |

Medium's trailing coordinates come from the actual width: `stat.x = width − 16 − 72` and
`open.x = width − 60`. At 329 the 124 pt action row ends at 232 and the open target starts at 269 —
the sheet's 37 pt minimum. The gutters are the only separators: emblem→text 20, value→stat 4,
header→emblem 4, hero→meta 2, meta→action 1, action→open ≥ 37.

Allowed state changes, and nothing else:

| From → to | ① emblem | ② header | ③ value | ④ action | ⑤ open |
|---|---|---|---|---|---|
| idle → recording | score arc → solid coral ring | date word → coral dot + `Session active` | duration → `.timer`, **same size** | Start pill → Stop pill, **same row and height** | absent → present |
| recording → idle | solid coral ring → score arc | back | back | Stop → Start | disappears |
| → stale (30 min without heartbeat) | solid → dashed coral ring | `Session active` → `Still recording?` | unchanged (still the timer) | unchanged (still Stop) | present |
| → recovery | dim trail only | cause | sentence (20 / 26 pt) | `Open app` (outline) | — (see §6) |

Medium's trailing rail is not a second composition: the stat, caption and open link occupy fixed
boxes in every state. The caption is hidden while a night runs (the open link takes the slot), and
the meta and caption are hidden at accessibility sizes.

Two consequences worth naming, because they are the point:

- **The stop pill is not bigger than the start pill.** The 44 pt action box is the tap target; the
  pill keeps the row and height it had when it said `Open & start`. That was the single largest
  visual jump before.
- **A stale recording is one word and a dashed ring, not a second card.** It used to swap to the
  recovery composition 30 minutes into the night, unprompted.

## 3. Write is not redraw

`ios/Shared/WidgetPublish.swift` splits the two events. `WidgetSync` still writes the snapshot
whenever it changes (the file is the contract the extension reads), but asks WidgetKit to redraw
**per family, only when a field that family draws has changed**:

```swift
for surface in WidgetSurface.allCases {
    guard WidgetPublish.requiresReload(previous: drawn[surface], next: snapshot, on: surface) else { continue }
    drawn[surface] = snapshot
    WidgetCenter.shared.reloadTimelines(ofKind: surface.kind)
}
```

`Drawn` is the fingerprint of one family's pixels: phase, start, armed deadline, session id, last
night's length and end, its score, a bounded recording's deadline, start failure, and the three
capability fields. Deliberately **not** in it: `lastHeartbeatAt` (only moves the moment the tile will
say "Still recording?", which is a timeline entry, not a redraw).

Measured effect, per night:

| Event | Reloads before | Reloads now |
|---|---|---|
| night starts | 1 (but of a different card) | 1, both families, content only |
| heartbeat, every 10 min | 1 × both ≈ 50 | **0** |
| stop | up to 3 | 1 (both families) |
| analysis lands (score) | 1 × both | 1 × both (medium ring/stat + accessory value) |
| foreground | 1 × both, unconditionally | 0 unless something changed |
| stale flip (30 min) | 1 × both (new card) | **0** (scheduled entry) |

Three supporting changes make that hold:

1. **One publish per burst.** The three `@Published` sinks and the morning-note notification go
   through `publishSoon()`, which cancels and restarts a 120 ms hop. One stop is one write and one
   reload instead of three.
2. **The stop reads the night before it is saved.** `SleepSessionManager` publishes
   `finishedSession` synchronously in `stopSession()` and clears it once the row is in
   `savedSessions`. Without it the first idle snapshot carried the previous night's duration.
   The recording path still knows nothing about the widget (asserted).
3. **A cold launch seeds what is already on screen** from the store, so a foreground with nothing
   new neither rewrites the file nor redraws the tile.

## 4. Evidence

- `scripts/verify-widget-frame.swift` — **124 assertions**, no simulator: the frame against the
  sheet's coordinates (small's five slots, medium's header/emblem/value/meta/stat/action/caption/
  open), all boxes inside the tile at 155/158/170 and 329/338/345, no text slot overlapping a pill
  or the trailing rail, the open target 37 pt clear of the action row at 329, measured text widths
  against their boxes, the type scale, and the whole publish matrix (heartbeat → no reload;
  score → both families; deadline → both; idle↔recording → both; one stop → two Home Screen
  reloads). Registered in `scripts/check.sh` as `widget-frame`.
- `scripts/check.sh` — 13/13 checks, 0 failed (the widget-bridge harness's live-timer expectation
  was updated with the stale entry it now schedules — see §5).
- `scripts/ios.sh build` — simulator build, 0 warnings, both targets.
- Stills: `scripts/render-widget.swift` renders the shipped `SleepTimeWidgetView` offscreen.
  `docs/design/widget/frame/{before,after}-{small,medium}-{idle,recording}.png` are the pair.
  (`docs/design/screenshots/widget-*.png` still show the round-3 composition they were rendered
  for; this folder supersedes them for `systemSmall` / `systemMedium`.) Regenerate with:

      swiftc -D WIDGET_RENDER -parse-as-library -O -o /tmp/render-widget \
        scripts/render-widget.swift ios/SleepTrackerWidget/*.swift ios/Shared/*.swift \
        ios/SleepTracker/Models/SleepStage.swift ios/SleepTracker/Services/SleepScore.swift
      /tmp/render-widget docs/design/screenshots

- Text widths were measured, not estimated, with
  `measure-text-width.swift` (CoreText, `.rounded`, real size and weight): `7h 13m` 125.9 pt at 38,
  `13:28` 99.7, `Recording` 102.4 at 22, `Armed night didn't start` 134.3 at 11, `92` 38.1 at 26
  tabular, `7h 13m` 66.3 at 20 tabular, `Turn it on` 110.4 at 26. The numbers are quoted in the
  harness, so a font or copy change that no longer fits fails there.

**What a screenshot cannot prove:** that WidgetKit on a real Home Screen honours the reload
counts. That is device QA (a SpringBoard tap plus a widget with `widgetRenderingMode` logging); the
counts above are asserted at the call site, not observed on the glass.

## 5. The stale flip is a timeline entry

`WidgetCopy.entryDates` now schedules `lastHeartbeatAt + 30 min + 1 s` for a live recording. The
status word flips to `Still recording?` at that entry, so the flip needs no reload; the 15-minute
`.after` refresh re-reads the store and pushes the entry out again while the app is alive. The
`.recording` case is the only one whose timeline changed, which is why
`scripts/verify-widget-bridge.swift` asserts two dates for a live tile where it used to assert one.

## 6. One place where the sheet is not followed literally

- **⑤ is absent in recovery.** Sheet §1.1 lists the open link as present in every recovery state.
  In recovery the *action slot itself* is `Open app` (a `Link` to `sleeptight://sleep`), so drawing
  ⑤ as well would put two controls on one tile with the same destination and different VoiceOver
  labels. One action, one label. Everything else in the recovery row follows the sheet.
- **A start failure keeps the retry intent.** `opensWithoutStarting` is false for `startFailed`, so
  the action stays `Button(intent: StartRecordingIntent)` (`Couldn't start` / `Try again`) instead
  of the sheet's `Open app`. This is the shipped behaviour of `WidgetAction` and the harness
  documents it; changing it would change what a tap does, which is not this card.
- **Pill paint is untouched.** The stop pill is still `WidgetTheme.coral` + `nightInk` and the start
  pill `cream @ 0.10` + `cream @ 0.22` border. Roles, the colour setting and the measured ink
  resolver are the theming lane's (`t_244fae69` → `t_3dda5ac5`); this card only guarantees the pill
  a *role* and a fixed box so that resolver can land without moving anything.
  **Hotspot:** `SleepTimeWidgetView.pill(_:spec:)` and `WidgetFrame.PillRole` are the two places that
  lane will want to edit in this file.

## 7. Not in this card

- **Dynamic Type scaling of the readout.** The tile is clamped to `.accessibility1` and the box
  sizes are fixed, so the value is a fixed 26 / 38 pt that may compress to 0.65 rather than a
  `Font.custom(_:relativeTo:)` that grows. The sheet asks for the growth variant; this card kept
  the shipped behaviour there because a scaling timer in a fixed 45 pt box is its own layout
  question. Nothing in this card makes it worse — the old card also used fixed sizes — and the
  harness pins the sizes so a change is deliberate.
- ~~**Headless start** — the widget tap still opens the app (`StartRecordingIntent.openAppWhenRun`).
  That is `t_9a6a05b8` / the landed lane `701c92d`, and it is why the idle pill reads
  `Open & start` rather than `Start recording`: the label states the promise the intent keeps.~~
  Landed: `StartWidgetRecordingIntent` runs with `openAppWhenRun = false`; the pill reads `Start`
  and starts the night in place. See `docs/widget-integration.md`.
- **`.accented` / tinted Home Screen rendering** and the accessory families are unchanged here
  (`SleepAccessoryWidgetView` still draws its own `recoveryCopy`, which is right for a lock-screen
  line with more room).
