# The widget's two jobs: start a night, and show the night that is running

> **Aktualisierung:** Der Start- und Fallback-Vertrag steht jetzt in
> [widget-recording-plan.md](widget-recording-plan.md). Der begrenzte Home-Widget-Start
> ab iOS 18 öffnet keine App-Szene. Für volle Nächte und bei fehlenden Voraussetzungen
> führt **Open app** nur zum Sleep-Tab; **Open & start** unten beschreibt den früheren Stand.

**Round 3 design** · written 2026-11-19 · rev 2 (review round 1) · base `origin/main` @
`0abe0fb` · extends [DESIGN-widget.md](DESIGN-widget.md) (the four families), amends
[widget.md](widget.md) §2/§4 for the tile's copy and tap model.

This is the state-and-interaction contract for the widget's idle and **session active**
states. A developer should be able to build every state, every string and every tap from
this file without asking a design question. Where this file and `widget.md` disagree about
the idle or recording tile, this file is newer and wins. The armed/overdue states (§3.6),
the privacy rules (§4.1) and the ten-state matrix in `docs/PLAN.md` **§W2.2** stand
unchanged — with exactly one exception, declared next.

**Amendment R3-1 — state 10 draws `I5`, not `≡ 2`.** `DESIGN-widget.md` §0.1 (round 2,
written before `WidgetCopy.State` had a bridge case) rules that the dead channel —
state 10 of §W2.2 — *is by definition* state 2 and draws it as `≡ 2`, i.e. `No night yet`.
That ruling assumed an unreadable channel and an empty night are the same fact. They are
not: `I5` fires when `WidgetStore.activeChannel == .unavailable` at render time, and at
that moment the tile cannot tell "no night was ever recorded" from "the store could not be
read". `No night yet` asserts the first; §2.3 refuses exactly that lie. So state 10 renders
**`I5` — `Can't sync`** (§3.5), and the `≡ 2` row in `DESIGN-widget.md` §0.1 is superseded
for every family. The matrix cell in `PLAN.md` §W2.2 is not touched — only this document's
mapping of it (§2.2). Nothing else in round 2 changes, and no layout or token moves.

**What the user asked for, in their words:** the widget is *"non descriptive"*; it *"just
starts the recording and opens the app"*; it should *"function as a start button with
integrated information"*; *"session active"* with the necessary information should be
displayed; *"if possible"* the app should open only on a double tap. This document answers
each of those, including the one place the platform refuses the request (§1.2, §1.3).

---

## 0. The decisions, and the one compromise

| Decided here | Why |
|---|---|
| The idle tile is a **labelled start button**, not a moon with a number | The moon says which app; it does not say what a tap does. Every idle variant now carries a verb: `Start recording` or `Open & start`. |
| Two idle labels, chosen by a capability field the app publishes | A start that cannot avoid the foreground must not be labelled as if it can. `Start recording` is reserved for a device-proven background start; everything else says `Open & start` (§1.2). |
| The active tile carries **state, elapsed time, session title, stop** — and the open link | The timer is the fact; `Session active` is the state; `Sleep session` is what is running; `Stop` is the action; `Open` is the way into the app. |
| **No double tap.** A 44 × 44 `Open` link instead | WidgetKit delivers taps to `Button`/`Toggle` only; it has no tap count, no gesture and no second-tap callback (§1.3). |
| **No optimistic "Recording" tile** | A tile that says Recording before the microphone is open is the one lie this feature cannot afford. The system's pressed state is the only immediate feedback. |
| The moon stays on medium, and is **dropped from small while live** | At 158 pt, a moon plus a timer plus a state row plus a stop control is ~147 pt of content in a 126 pt live area. The timer is the front while the night runs; the night canvas and the coral keep the identity (§3.2). |
| **No paused state** | The app has no paused state. A fourth phase would decode as "recording but stopped" — a night the user cannot stop from the Home Screen (`widget.md` §7 check 4). |
| Live Activity is **not shipped for the nightly flow** | The iOS 18 background start requires one, but its 8-hour ceiling is shorter than a normal night, so the Home Screen widget stays canonical (§1.5). |

The compromise is named plainly because the user asked for the opposite: **on every
configuration that exists today, starting a recording makes the app come forward.** The
microphone is only available to the app's own process, and iOS will not let a widget
process open it. The design's job is to make that unavoidable foreground moment honest and
brief — app opens *directly into the running session*, never to a home screen with a
second tap — and to make every surface *after* the start work without the app. If the
technical spike proves a background start on iOS 18+ **for a bounded session**, the label
flips to `Start recording` and the same tile starts without any UI. A full night is not such
a session: the background path requires an authorized Live Activity, and its 8-hour ceiling
is shorter than a normal night (§1.5), so the nightly flow keeps `Open & start`. Nothing else
in this document changes.

---

## 1. The platform, measured

The facts below are not preferences. They are what WidgetKit and ActivityKit allow on
iOS 17 (the project's deployment target), checked against Apple's documentation on
2026-11-19. The technical spike's plan (`docs/widget-recording-plan.md`, landing with the
implementation) owns the *mechanism*; this section owns the *consequences for the design*.

### 1.1 What a widget can do

- Interactive views are supported on `systemSmall`, `systemMedium`, `systemLarge`,
  `systemExtraLarge*`, `accessoryCircular` and `accessoryRectangular`. A `Button(intent:)`
  or `Toggle(isOn:intent:)` runs an `AppIntent`; a `Link` or `widgetURL(_:)` opens the app.
- **On a locked device, buttons and toggles are inactive** until the person authenticates
  and unlocks. The Lock Screen stop is therefore an unlock-and-stop, not a one-touch stop.
- An `AppIntent` runs in the widget extension by default. It runs in the app's process if
  `openAppWhenRun == true`, or if it conforms to `AudioPlaybackIntent`,
  `ForegroundContinuableIntent`, `LiveActivityIntent` or `PushToTalkTransmissionIntent`.
- The system redraws a timeline after `perform()` returns. That redraw is the transition.

### 1.2 The one thing it cannot do: start the microphone from the background

Apple's `AVAudioSession.ErrorCode.cannotStartRecording` documentation names the case
plainly: starting a recording from the background fails unless the app is an
Inter-App-Audio app. Recording can *continue* in the background; it cannot *begin* there.
A widget extension has no microphone entitlement and no audio background mode, so a
widget button cannot open a capture on its own.

That leaves exactly two honest behaviours:

| Capability | Label on the idle tile | What the tap does | When it is allowed |
|---|---|---|---|
| `background` | `Start recording` | The intent runs in the app's process without presenting UI and starts the capture. | Only after the device proves it: mic opens, audio session activates, no app scene appears, the snapshot reaches the widget, **and** an authorized Live Activity covers the session. A session longer than the activity's 8-hour cap is not eligible (§1.5). Until then this is a promise the design must not make. |
| `inApp` | `Open & start` | The app comes forward **directly into the running session** and starts on arrival. No home screen, no second tap, no confirmation dialog. | Default. Also forced by iOS 17, by an undetermined permission, and by any failed background attempt. |

The user's "should not open the app" is satisfied completely in the `background` column and
honestly declined in the `inApp` column. It is **not** satisfied by labelling an app-opening
tap `Start recording` — that is precisely the behaviour the user complained about.

### 1.3 There is no double tap

WidgetKit exposes `Button`, `Toggle` and `Link`. There is no gesture recogniser, no tap
count, no delay and no second-tap callback. A tap on a `Button` runs its intent; a tap
anywhere else fires the widget's URL. Two taps in quick succession are two independent
events and the first one has already started the night.

A "double tap" built from a timer would have to **delay the start** until it knows a second
tap is not coming — on the one control whose whole job is to start instantly at bedtime.
It would also still be blind: the first `perform()` has already run. So the design does not
pretend. It replaces the gesture with a visible, labelled **`Open` link** (§5.3):

- `systemSmall`: a 13 pt `arrow.up.forward.app` glyph in the top-right, 44 × 44 target.
- `systemMedium`: the same glyph plus the word `Open`, bottom-right, 44 × 44 target.

The link is drawn **only while a session is live** (`A1`, `A2`, `A3`); the idle and armed
tiles have no second target at all, because their primary press already does the one thing
they exist for (§5.1).

The word "double tap" appears nowhere in the UI. The link is the accessible equivalent, and
if a future OS adds a real double-tap API the link stays as the fallback for VoiceOver and
for people who cannot double-tap.

### 1.4 Refresh budget

WidgetKit's budget is typically **40–70 reloads per widget per day**, with timeline entries
at least ~5 minutes apart. Reloads do not count while the app is in the foreground or has
an active media session. The live timer needs none of them: `Text(start, style: .timer)` is
redrawn by the system, second by second, with the extension asleep. §4.4 spends the budget
accordingly.

### 1.5 Live Activity: required for the background path, not for a full night

The iOS 18 background path the spike proposes is **not a bare intent**: it combines
`AudioRecordingIntent` with `LiveActivityIntent` and requests a Live Activity from the app
process. Apple caps a Live Activity at **8 hours active** (and 12 hours on the Lock Screen).
A night is 7–9 hours; a 7 h 13 m night fits, an 8 h 20 m night does not, and the system
would end the activity mid-night while the capture continues. The spike's own release rule
is therefore: **for full nights, offer only the in-app start.**

That is the rule this design follows. `capability.startMode` is `.inApp` for the nightly
flow even on iOS 18+, and the background path is reserved for a bounded session that fits
the activity's lifetime — not a product feature today (§4.2). The design does not treat the
Live Activity as a workaround for the microphone; it is the execution context the
background start needs, and it cannot outlive its 8-hour cap. The Home Screen widget remains
the canonical session surface; a Live Activity, when it ships, is a second view of the same
session (Lock Screen + Dynamic Island) with a handoff to the widget at the 8-hour mark, never
the only place to stop.

---

## 2. The state model

`WidgetCopy` already derives everything the tile draws from one snapshot plus the entry's
date. The new states are additions to that derivation, not a second state machine.

### 2.1 State IDs, predicates and precedence

Evaluated top to bottom; the first match wins.

| ID | State | Predicate (in `WidgetCopy`) | Families |
|---|---|---|---|
| **I5** | `idle.bridge` | `WidgetStore.activeChannel == .unavailable` at render time | all |
| **A3** | `active.stale` | `phase == .recording` and ((`startedAt != nil` and `now − startedAt > 14 h`) or (`lastHeartbeatAt != nil` and `now − lastHeartbeatAt > 30 min`)) | all |
| **A2** | `active.unknown` | `phase == .recording` and `startedAt == nil` | all |
| **A1** | `active` | `phase == .recording` and a usable `startedAt` | all |
| **I3** | `idle.blocked` | not recording and `capability.microphone == .denied` | small, medium |
| **I4** | `idle.failed` | not recording, not blocked, `lastStartFailureAt` within 10 min | small, medium |
| **W1** | `armed` | `phase == .armed` and `now < armedStartsAt` | all |
| **W2** | `waiting` | `phase == .armed` and `armedStartsAt ≤ now ≤ armedStartsAt + 2 h` | all |
| **W3** | `overdue` | `phase == .armed` and `now > armedStartsAt + 2 h` | all |
| **I1** | `idle.ready` | `phase == .idle` and a last night ended ≤ 6 calendar days ago | all |
| **I2** | `idle.empty` | `phase == .idle` and (no last night, or the last night ended ≥ 7 calendar days ago) | all |
| **S0** | `sample` | the gallery placeholder (`WidgetSnapshot.sample`), never a real tile | all |
| **S9** | `redacted` | the system's `redactionReasons`; orthogonal to the above | all |

Recording wins over permission and failure: a night that is already running must remain
stoppable even if the permission was revoked behind the app's back. `idle.blocked` only
applies when nothing is recording. `I5` wins over everything because the tile has no
truthful state to draw.

### 2.2 Mapping onto the ten states in `docs/PLAN.md` §W2.2

| v1 state | This document |
|---|---|
| 1 placeholder | `S0`, unchanged |
| 2 no data | `I2` |
| 3 fresh | `I1` (`age == .today` or `.yesterday`) |
| 4 aged 2–6 d | `I1` (`age == .aged(n)`) |
| 5 no recent ≥ 7 d | `I2` with the `No recent nights` copy |
| 6 armed | `W1` |
| 6b armed without a night | `W1`, unchanged |
| 7 armed-overdue | `W3` |
| 8 recording | **`A1`** — this document's main change |
| 9 redacted | `S9`, unchanged |
| 10 dead channel | **`I5`** — Amendment R3-1; round 2's `≡ 2` is withdrawn |

Only row 10 departs from round 2. Row 2 (`no data`) still maps to `I2`, because its
predicate is the phase, not the read. A developer porting round 2's tile therefore changes
exactly one branch: `WidgetStore.activeChannel == .unavailable` must render `I5`
(`Can't sync`), never `I2` (`No night yet`).

### 2.3 Refused states

- **`paused`.** Refused. The app's state machine is `idle / armed / recording`; a paused
  phase would be a fourth truth the widget cannot clear. `widget.md` §7 check 4 already
  refuses the string.
- **`recording but not mine`.** Refused. One phase, one owner: `WidgetSync` writes it, the
  app drains it. The tile never infers a session from a timer it cannot stop.
- **`empty because the bridge is dead`.** Refused. "No night yet" on a tile that cannot
  read the store is a lie. `I5` exists for that.
- **A waveform as the state indicator.** Refused. Widgets cannot animate; a frozen
  waveform reads as a broken level meter. The dot is binary and true. (`DESIGN-widget.md`
  uses a static waveform on `accessoryCircular` because there the glyph *is* the state
  word; on the Home Screen the word is present, so the dot is enough.)

---

## 3. The layouts

Geometry, type and colour come from `DESIGN-widget.md` §2 unless a token is added in §8.
The reference canvas is 393 × 852 pt; `systemSmall` is 158 × 158 with a 126 × 126 live area
at a 16 pt inset; `systemMedium` is 338 × 158 with a 306 × 126 live area.

**One frame for every number in §3 and §5.** All `x` / `y` values are **tile coordinates**:
origin at the tile's top-left corner, x right, y down, measured outside the 16 pt inset. The
live area is `(16, 16, 126, 126)` on small and `(16, 16, 306, 126)` on medium, so `x 16`
means "flush with the inset" and `x 142` on small means "16 pt in from the right edge".
Nothing below is content-relative, including the two open-link boxes, which hang in the
tile's outer corner on purpose. In SwiftUI this is `.padding(16)` on the content plus the two
absolutely-positioned overlay targets — the numbers convert by adding 16 to the padded
frame, never by measuring from the padded origin. Every `left`/`right` is `leading`/`trailing`
in code: the tile mirrors for RTL, and the mirror is not a separate layout.

![The small states](design/widget/states/states-small@2x.png)

### 3.1 `systemSmall` — idle

```
┌──────────────────────────┐  16
│                          │
│           ◗ 52×50        │  moon, cream→gold
│                          │
│         7h 13m    30 pt  │  last night's length
│                          │
│      ( 🎙 Start recording ) │  24 pt pill, visual affordance
└──────────────────────────┘
        158 × 158
```

| Element | Value | Source |
|---|---|---|
| moon | 52 × 50 at (53, 20), `WidgetTheme.moonGradient`, halo violet 0.45 | `phase == .idle` |
| value | 30 pt semibold, cream, `monospacedDigit`, 126 × 35 box at (16, 74), centred | `lastNightSeconds` via `durationLabel` |
| action pill | 112 × 24 at (23, 113), r 12, fill `cream @0.10`, stroke `cream @0.22`, mic 11 pt + label 12 pt semibold | capability (§4.2) |
| layout | centred, 4 pt / 4 pt gaps; no caption |  |

The action pill is the affordance, not the hit area: **the whole tile is the button**, with no
reserved corner (§5.1 — the open link exists only on the live tiles). On `idle.empty`, the
value is `No night yet` at 20 pt and the pill is unchanged. On `idle.blocked` /
`idle.failed`, see §3.5.

The moon shrinks from round 1's 66 to 52 because the tile now has a third element. It is
still the largest thing on the tile; the number is still the second.

The **in-app variant adds a caption** (`Opens Sleep Tight`), so it gives up 2 pt of moon
(46 × 44 at (56, 17)) and 2 pt of value (28 pt, 126 × 33 box at (16, 64)) to keep the same
16 pt inset, then puts the 108 × 24 pill at (25, 100) and the 11 pt caption at
(16, 126, 126, 13) — the caption's baseline is the last live row, 3 pt above the inset's
bottom edge. The background variant above is the one measured in §8.2; the in-app variant's
strings are shorter, so it cannot clip where the measured one fits.

### 3.2 `systemSmall` — session active

```
┌──────────────────────────┐  16
│  ● Session active        ↗    │  6 pt coral dot · 11 pt · open link 44×44
│       3:41:22     30 pt  │  Text(startedAt, style: .timer)
│      since 01:12  11 pt  │  cream 0.72
│    ( ■ Stop )     104×36 │  coral fill, night ink
└──────────────────────────┘
        158 × 158
```

| Element | Value | Source |
|---|---|---|
| state row | 6 pt dot `Theme.coral` at (16, 23); `Session active` 11 pt semibold cream 0.92, tracking 0.3, box (26, 16, 84, 14) — flush left with the inset | `isRecording` |
| timer | 30 pt semibold cream, `monospacedDigit`, 126 × 35 box at (16, 35), centred | `startedAt` |
| meta | 11 pt medium cream 0.72, centred in the 126 pt live width at y 73: `since 01:12` | `startedAt` + `Text(_, style: .time)` |
| stop | 104 × 36 pill, r 18, at (27, 96), fill `Theme.coral`, ink `Theme.night0`, `stop.fill` 12 + `Stop` 13 semibold | intent |
| open | glyph only, 44 × 44 target at (114, 1) — the tile's outer corner, 1 pt above the inset, right edge flush | link |
| layout | 126 pt live width; the four boxes sit at y 16 / 35 / 73 / 96 as above (state → timer → meta → stop), nothing else moves |  |

**No moon in this state.** It is a deliberate subtraction, not an oversight: 52 pt of
moon + 35 pt timer + 14 pt state + 36 pt stop + ~10 pt of gaps = ~147 pt against a 126 pt
live area. Something has to go, and the moon is the only element that carries no live fact.
The coral stop pill and the night canvas keep the tile recognisable; the moon returns the
moment the night ends.

`A2` (a recording without a usable `startedAt`) uses the same skeleton with `Recording` at
20 pt (small) / 22 pt (medium) in the value slot and `Open to check` in the meta slot; the
stop stays. It is a defensive branch, not a state the app should ever publish.

### 3.3 `systemMedium` — idle

![The medium states, 2 × 2](design/widget/states/states-medium@2x.png)

```
┌──────────────────────────────────────────────┐  16
│  Last night                         92      │  11 pt header · 26 pt stat
│  ◜◝ 72×72    7h 13m            Excellent    │  38 pt value · 11 pt verdict
│  ◟◞  ring    23:12 – 06:25            │  11 pt meta
│              ( 🎙 Start )            Opens app │  30 pt pill · 11 pt caption
└──────────────────────────────────────────────┘
                    338 × 158
```

| Element | Value | Source |
|---|---|---|
| header | 11 pt semibold rounded, tracking 0.3, cream 0.92, box (16, 16, 230, 14) | `age.dateWord` |
| emblem | 72 × 72 at (16, 34); ring 66 × 66, 5 pt stroke, track cream @0.14 | `lastNightScore` |
| ring arc | solid band hue, round cap, `trim 0…score/100`, rotated −90° | `lastNightScore` |
| moon | 30 × 30 centred in the ring, existing cream→gold gradient | `phase == .idle` |
| value | 38 pt semibold cream, monospaced digit, box (108, 32, 138, 50), leading | `lastNightSeconds` |
| meta | 11 pt medium cream 0.72, box (108, 84, 138, 13): `23:12 – 06:25` | `lastNightEndedAt` − `lastNightSeconds` |
| stat | 72 pt trailing rail top (250, 16, 72, 62): score 26 pt, verdict 11 pt band colour | `lastNightScore` + `SleepScore.band` |
| lower stat | (250, 84, 72, 50): duration 20 pt / `Last night` 11 pt; hidden when the open link takes the band | `lastNightSeconds` |
| action pill | 124 × 30 at (108, 105), r 15, mic 13 + label 13 semibold | capability |
| caption | 11 pt medium cream 0.72, box (16, 106, 72, 36), top-leading, two lines: `Opens app` or the disabled reason | capability |

`idle.empty` on medium: header `No night yet`, value `—` at 38 pt, stat `—` / `No score`, lower stat
`—` / `Last night`, no meta, caption per capability. `idle.blocked` / `idle.failed` /
`idle.bridge`: §3.5. A score-only snapshot (score present, duration missing) keeps the ring, the
26 pt score and the verdict, refuses the hero with `—`, hides the meta (the header already has a
date word), and draws `—` / `Last night` in the lower stat.

### 3.4 `systemMedium` — session active

```
┌──────────────────────────────────────────────┐  16
│  ● Session active         09:12              │  11 pt header+dot · 20 pt stat
│  ◜◝    3:41:22             Started           │  32 pt timer · 11 pt label
│  ◟◞     since 01:12                          │  11 pt meta
│        ( ■ Stop )              ↗ Open        │  30 pt pill · 44 pt link
└──────────────────────────────────────────────┘
                    338 × 158
```

| Element | Value | Source |
|---|---|---|
| header | 6 pt coral dot + 4 pt gap + `Session active`, cream 0.92, box (16, 16, 230, 14) | `isRecording` |
| emblem | 72 × 72 at (16, 34); solid coral ring, 66 × 66, 5 pt stroke; moon listening gradient | `isRecording` |
| value | 32 pt semibold cream (the 14 h timer `13:59:59` fits at the 0.85 floor), box (108, 32, 138, 50), leading | `startedAt` `.timer` |
| meta | 11 pt medium cream 0.72, box (108, 84, 138, 13): `since 01:12` | `startedAt` |
| stat | top rail (250, 16, 72, 62): `09:12` 20 pt / `Started`, or a bounded recording's deadline / `Ends by`, in fixed 24-hour `HH:mm` | `startedAt` / `recordingDeadline` |
| lower stat | hidden while the open link occupies the band; the duration that would sit there is the idle/armed rail's job | `lastNightSeconds` |
| stop | 104 × 30 pill, r 15, at (108, 105), coral fill, night ink | intent |
| open | glyph 13 + `Open` 11 pt in a 44 × 44 box at (278, 98) — bottom-right live corner, trailing edge 322 | link |
| caption | hidden while running; the open link takes the lower-right band | — |

Stale keeps the same card: the header becomes `Still recording?`, the ring becomes dashed coral, the
timer and stop stay, and the open link stays. The meta/caption are hidden at accessibility sizes;
the header, timer, stat and stop remain.


### 3.5 Empty, blocked, failed, bridge, stale

Every error state uses the same skeleton — dim moon, one cause in the header, one short
sentence in the value, one action — so the tile never looks like a different app when
something goes wrong. The shipped frame is the same one the healthy states draw; only the
content changes.

| State | Small (158) | Medium (338) |
|---|---|---|
| **`I2` empty** | moon 36 × 34; `No night yet` 11 pt; value `—` 26 pt; pill (capability) | header `No night yet`; value `—` 38 pt; top stat `—`/`No score`; lower stat `—`/`Last night`; pill (capability) |
| **`I3` blocked** | dim moon; header `Microphone off`; value `Turn it on` 20 pt; pill `Open app` (open glyph) | dim moon; header `Microphone off`; value `Turn it on` 26 pt; meta `Turn it on in Sleep Tight`; pill `Open app`; lower stat last night |
| **`I4` failed** | dim moon; header `Couldn't start`; value `Try again` 20 pt; pill `Try again` (refresh glyph) | dim moon; header `Couldn't start`; value `Try again` 26 pt; meta `Open to try again`; pill `Try again`; lower stat last night |
| **`I5` bridge** | dim moon; header `Can't sync`; value `Reconnect` 20 pt; pill `Open app` | dim moon; header `Can't sync`; value `Reconnect` 26 pt; meta `Open Sleep Tight to reconnect`; pill `Open app`; lower stat last night |
| **`A3` stale** | listening-gradient moon; header `Still recording?`; value the live timer; pill `Stop` | listening-gradient moon, dashed coral ring; header `Still recording?`; value the live timer; meta `since HH:mm`; pill `Stop` |

Rules:

- **The dim moon is still the moon.** Identity does not disappear with the data. It is
  drawn at 0.55 opacity with no coloured halo and the score ring is not drawn, so it reads
  as "asleep", not as a different glyph.
- **One sentence, one action.** No error explains a cause it cannot know. `Couldn't start`
  does not guess "microphone busy"; the app's own card names the cause after the tap. The
  recovery states draw no open link: the action slot is the one way out, and the lower-left
  caption shows the last night's window instead of repeating the action's words.
- **`I4` copy and action agree.** The hero and the pill both say `Try again`, and both lead
  to the same destination: the app, which is the only place a retry can run.
- **`I4` self-clears after 10 minutes.** A timeline entry at `lastStartFailureAt + 10 min`
  re-renders `I1`. The failure is also cleared by the next successful publish or by the
  app becoming active — so a user who opened the app and fixed it does not keep staring at
  an error.
- **`I5` is not the empty state.** If the channel is usable and there is simply no
  snapshot yet (first launch after install), the tile shows `I2`. If the channel is
  unavailable, it shows `I5` and never claims "no night yet". The channel state is part of
  `WidgetPublish.Drawn`, so a bridge drop or recovery reloads even when the snapshot itself
  did not change.
- **`I3` outranks `I4`.** A missing permission is the cause; a stale failure is a symptom.
  Both are outranked by an actually-running recording.

### 3.6 Armed, waiting, overdue

These use the shipped frame, but the header, hero and action say different things:

1. **Armed** draws one clock only. The medium header says `Armed for` (no time), the hero
   is the start clock at the sentence size (26 pt, not 38), and the meta is the relative
   countdown. The action pill says `Start now` (`StartWidgetRecordingIntent`); it starts
   the night in place and never opens a scene. The lower-right stat is last night's
   duration.
2. **Waiting** uses the existing `WidgetCopy.waitingToStart` header — never
   `Armed for <time>` — with the same 26 pt hero clock and relative countdown.
3. **`W3` overdue has no intent.** Its whole tile is a `Link` to the app; the meta says
   `Tap to open` and the lower-left caption shows the last night's window instead of
   repeating it. Tapping a warning must never silently start a recording — that is the
   rule `WidgetAction` already encodes.

The armed tile **does** draw the `Start now` pill. It is part of the same action row as
every other state; removing it would make the only in-place start on the Home Screen
inactive exactly when it is most useful. The pill's presence is constant (its width is the
same 124 pt start pill); only its title changes.

### 3.7 Lock Screen (`accessoryCircular`, `accessoryRectangular`)

![Lock Screen active](design/widget/states/states-lock@2x.png)

- **No brand colour survives `.vibrant`.** The dot is white, the timer is `.primary`, the
  secondary line is `.secondary`. No coral, no gold, no open link.
- **`accessoryRectangular` active:** line 1 `● Session active` (dot 5 pt white 0.92 + 12 pt
  `.secondary`), line 2 timer 19 pt `.primary`, line 3 `Sleep session · tap to stop` 11 pt
  `.secondary`. The whole tile is the stop button.
- **`accessoryCircular` active:** fixed `waveform` glyph 24 pt + timer 13 pt, unchanged
  from `DESIGN-widget.md`; the whole tile is the stop button.
- **The tap works, the unlock may not.** Apple: buttons on a locked device are inactive
  until authentication. QA must not report "stop does nothing" on a locked phone as a bug;
  it is the platform's privacy gate.
- **No open link.** There is no room for a 44 pt target that does not collide with the
  primary one, and the Lock Screen tile is already the fastest way to the app by tapping a
  non-button area. On the accessory families the primary intent wins.

### 3.8 `systemLarge` is not offered

The widget's `supportedFamilies` stays `[systemSmall, systemMedium, accessoryCircular,
accessoryRectangular]`. A large tile would be a second app screen — a fourth place to
read the same four facts, with a stop button the size of a hand. If it is ever requested,
it needs its own design (moon + timer + event count + stop + last night strip), not a
stretched medium; this document deliberately does not guess it.

---

## 4. The active state's data contract

### 4.1 Every field on screen

| # | What the user sees | Snapshot field | Render | If missing |
|---|---|---|---|---|
| 1 | `Session active` + coral dot | `phase == .recording` | static; dot is decoration, word is the state | — (this field defines the state) |
| 2 | `3:41:22` | `startedAt: Date` | `Text(startedAt, style: .timer)`, 30/32 pt, `monospacedDigit` | `A2`: value becomes `Recording` at 20/22 pt, no timer |
| 3 | `since 01:12` | `startedAt` | `Text("since \(startedAt, style: .time)")`, 11 pt | omitted in `A2` |
| 4 | `Sleep session` (medium only) | none — a literal title | `Sleep session · since 01:12`, 11 pt | never; it is the session's name |
| 5 | `Stop` | `phase == .recording` | coral pill + `stop.fill` | — (no stop is not an option while recording) |
| 6 | `↗ Open` / glyph | none — a link | §5.3 | — |
| 7 | stale warning | `lastHeartbeatAt: Date?` — part of snapshot v2, not a maybe | `A3` if heartbeat > 30 min, or start > 14 h | `nil` (every v1 payload, and any publish where the heartbeat timer did not run) ⇒ the 14 h cap is the only trigger; the *state* is conditional on the field, the *field* is not conditional |

**Not on the tile:** the score, last night's duration, event count, transcript, and the
armed clock. The active tile has one job — *is it running, how long, stop it* — and every
extra fact steals from the timer.

**Small shows the start time, not the title.** `Sleep session · since 01:12` measures 118 of
126 pt — it would fit, but only edge to edge under a 30 pt timer, and the small tile's
126 pt is already spent on state, timer and stop. The title is a medium fact; the start
time is the small one. The requirement's "title or source" is met on the active state as a
whole, and the small tile still says *which* session with `since 01:12`.

**Privacy: the active tile is not redacted.** The v1 `WidgetAction` marks the whole tile
`.privacySensitive()`, which was right for a score and is wrong for a live session. When
`A1` ships, the mark moves to `lastNightScore` / `lastNightSeconds` only: the timer, the
state word, the session title and the stop control stay legible. A hidden stop button on a
locked Lock Screen is a privacy bug — it hides the one control the person needs.

**On "session title or source".** The product has no per-night title, but it does have a
name for the thing being recorded: a `SleepSession`. The active tile says `Sleep session`
on medium, which is the truthful title the app can fill without a new data concept; the
start time dates it. The source (the phone's microphone) needs no word on a device that has
one. If a per-night title is ever added to `SleepSession`, it replaces the literal in the
same slot; the layout does not move.

### 4.2 Snapshot v2 — the only additions

The bridge stays tiny (`widget.md` §1). Six fields, all optional, all with a safe default:

```swift
struct WidgetCapability: Codable, Equatable {
    enum StartMode: String, Codable { case background, inApp }
    enum Microphone: String, Codable { case granted, denied, undetermined }
    var startMode: StartMode
    var microphone: Microphone
    /// ActivityAuthorizationInfo().areActivitiesEnabled at publish time.
    var liveActivities: Bool = false
}

struct WidgetSnapshot: Codable, Equatable {
    // … v1 fields unchanged …
    var capability: WidgetCapability?      // nil ⇒ .inApp / .undetermined / no LA
    var sessionID: UUID?                   // the session a stop command must match
    var lastStartFailureAt: Date?          // nil ⇒ no failure
    var lastHeartbeatAt: Date?             // nil ⇒ A3 via the 14 h cap only
}
```

| Field | Written by | When | Default when absent | Why it exists |
|---|---|---|---|---|
| `capability.startMode` | `WidgetSync.publish()` | every publish, every app activation, after a permission result | `.inApp` | picks `Start recording` vs `Open & start`; **the safe default is the honest label** |
| `capability.microphone` | same | same | `.undetermined` | turns the idle tile into `Microphone off` instead of a start that will fail |
| `capability.liveActivities` | same | same | `false` | the background path needs an authorized Live Activity; without it the label must be `Open & start` |
| `sessionID` | `WidgetSync` | when a session starts | `nil` | a late stop must not end the *next* night; the app ignores a stop whose id does not match |
| `lastStartFailureAt` | the start intent (app process) or `WidgetSync` | when a background start cannot complete | `nil` | the 10-minute `Couldn't start` state |
| `lastHeartbeatAt` | `WidgetSync` | at most every 10 min while recording | `nil` | lets `A3` tell a running night from a killed app |

Wire format, exactly:

```json
{
  "phase": "recording",
  "startedAt": "2026-11-19T01:12:07Z",
  "armedStartsAt": null,
  "lastNightSeconds": 25980,
  "lastNightEndedAt": "2026-11-18T07:03:11Z",
  "lastNightScore": 92,
  "capability": { "startMode": "inApp", "microphone": "granted", "liveActivities": false },
  "sessionID": "6F0C2A4E-3B7D-4C1A-9E52-1D8A7B3C5E90",
  "lastStartFailureAt": null,
  "lastHeartbeatAt": "2026-11-19T04:52:00Z"
}
```

Rules:

1. **An absent capability is not an error.** A v1 snapshot decodes with `nil` and must
   render `Open & start`. That is the migration story: install the new app, the first
   publish upgrades the payload, the widget moves to `Start recording` only if the
   capability says so. `WidgetCapability` decodes field by field with `decodeIfPresent`, so
   a payload that has `startMode` but not yet `liveActivities` yields `false`, and one with
   no `microphone` yields `.undetermined` — never a failed decode and never a false
   "granted".
2. **`startMode == .background` is a claim the app must have proved.** It is not "iOS 18
   is installed". The spike's device result is the only thing that may set it. The effective
   idle label is `Start recording` only when **all four** hold:
   `startMode == .background`, `microphone == .granted`, `liveActivities == true`, and the
   expected session fits the activity's 8-hour lifetime. Every other combination, including
   a background mode with an undetermined permission or a full night, is `Open & start`.
   For the nightly flow the last condition is false by definition, so the label is
   `Open & start` on every shipping configuration today.
3. **A background failure is not silently converted into an app launch.** The user pressed
   `Start recording`; if that path fails, the tile says `Couldn't start` and offers
   `Open & start` as a *separate* action. It never switches to an app-opening tap behind the
   same finger.
4. **`microphone` is refreshed, not remembered.** The user can change it in Settings while
   the app is closed; `WidgetSync` re-reads `AVAudioApplication.shared.recordPermission` on
   every activation and publishes. `liveActivities` re-reads
   `ActivityAuthorizationInfo().areActivitiesEnabled` at the same moment.
5. **The failure is cleared, not overwritten.** A successful start, a successful stop, or
   the app becoming active sets `lastStartFailureAt = nil` and republishes.
6. **`sessionID` makes a late stop harmless.** The stop command carries the id it saw; the
   app stops only if that id is the current session. Without it, a stop pressed after the
   night ended and a new one began would end the new night — the one irreversible mistake
   this tile can make.
7. **Heartbeat writes are change-gated separately.** The heartbeat must not make
   `publish()` write on every metering tick; a 10-minute timer is enough. `lastHeartbeatAt`
   ships in v2 — it is not a maybe, so `A3`'s 30-minute clause is implementable as written.
   What stays conditional is the *runtime*: if the timer is ever dropped, the field simply
   stays `nil` and `A3` degrades to the 14 h cap rather than disappearing. Either signal is
   acceptable; a stale state with neither is not.

### 4.3 The fields the tile must *not* use

- **`lastNightScore` / `lastNightSeconds` during a recording.** The tile is live; a past
  number would compete with the elapsed time. They return when the night ends.
- **`armedStartsAt` during a recording.** An armed night that started is recording; its
  clock is history.
- **Event counts.** Tempting ("3 sounds"), but it needs a field that changes often, and it
  turns a sleep tile into a live dashboard. Refused for v1.

### 4.4 Refresh policy

| State | Timeline entries | Refresh policy | What is allowed to change without a reload |
|---|---|---|---|
| `I1` / `I2` / `I3` / `I4` | `now`, `nextMidnight + 1 s`, `lastStartFailureAt + 10 min` when set | `.after(now + 6 h)`, or `.after(lastStartFailureAt + 10 min)` while `I4` is showing | the timer? none; the date word flips at the midnight entry |
| `W1` / `W2` / `W3` | `now`, `armedStartsAt + 1 s`, `armedStartsAt + grace + 1 s` | `.atEnd` | the countdown (system) |
| `A1` / `A2` / `A3` | `now` | `.after(now + 15 min)` | **the elapsed timer, every second, drawn by the system** |
| `S0` / `S9` | `now` | `.never` | — |

- **The app reloads on every change, not on a timer.** `WidgetSync` is already
  change-gated; it calls `WidgetCenter.shared.reloadTimelines(ofKind:)` for both kinds when
  the snapshot actually changes. A metering tick must never become a write plus a reload.
- **The budget.** Idle: 4–6 reloads/day. Recording: 4 × 15 min per hour × 8 h = 32, which is
  within the 40–70 budget *and* does not count while the app holds an active audio session.
  The 15-minute entry is a safety net, not the timer.
- **No 1-second entries.** `Text(startedAt, style: .timer)` is the entire second hand.
  Scheduling per-second entries would burn the budget and still be clamped by WidgetKit.
- **On stop**, the app writes `phase = .idle`, `lastNightSeconds` for the night that just
  ended, `lastNightEndedAt = now`, and reloads. The tile becomes `I1` in the same second,
  with the new duration under the moon — the confirmation that the night was saved.
- **On start**, the app writes `phase = .recording` and `startedAt` in the same transaction
  that opens the capture, then reloads. The tile must never show a start that failed.

### 4.5 Live Activity considerations

- **It is required for the background path, not a decoration.** The spike's iOS 18 mechanism
  is `AudioRecordingIntent` + `LiveActivityIntent` + `Activity.request(...)`; without an
  authorized activity the app process cannot be woken to start the capture. `capability.liveActivities`
  exists so the tile never offers a start that the missing activity makes impossible.
- **8 h ceiling** (12 h including the Lock Screen tail) is shorter than a normal night. It
  cannot be the canonical "session active" surface; the Home Screen widget is. That is why
  the nightly flow stays `Open & start` (§1.5).
- **Starting requires the app foreground** on iOS 16.1–17; iOS 18 push-to-start needs a
  server. Local-first refuses that.
- **A Live Activity intent runs in the app's process** (`LiveActivityIntent`), which gives a
  no-launch stop from the Lock Screen — but the locked-device authentication rule still
  applies, and the 8 h cap still ends it mid-night. If it ships later, it is a second view of
  the same session with a scheduled handoff at 8 h, never the only stop.

---

## 5. The tap model

![The two hit areas](design/widget/states/states-tap@2x.png)

### 5.1 Zones

| Family | Primary zone | Open link | Size and position of the open target | Exists on |
|---|---|---|---|---|
| `systemSmall` | the whole tile except the top-right corner | `arrow.up.forward.app` 13 pt, no word | 44 × 44 at (114, 1) | `A1`, `A2`, `A3` only |
| `systemMedium` | the whole tile except the bottom-right corner | `arrow.up.forward.app` 11 + `Open` 11 pt | 44 × 44 at (278, 98) | `A1`, `A2`, `A3` only |
| `accessory*` | the whole tile | none | — | never |

**The corner exists only where §5.2 gives it a job.** It is drawn on the three states that
have a session to open — `A1`, `A2`, `A3`. On `I1`, `I2`, `I4`, `W1` and `W2` the corner
belongs to the primary button: there is no second target, no `Link`, and the hit area is the
full 158 × 158 (or 338 × 158) rectangle. On `I3` and `I5` the primary press *itself* opens
the app, so a second opening control would be redundant; on `W3` the whole tile is the link.
(On `A3` the primary opens the app to reconcile while the link deep-links to the session
route — the one state where the two openings differ in destination; §5.2.) Building an idle
tile with a reserved corner would ship a dead 44 pt square exactly where the thumb lands
when reaching for the start pill.

The primary zone is one `Button(intent:)` wrapped around the tile's content, exactly as
`WidgetAction` does today. Where the open link exists, it is a `Link` drawn **above** the
button in the `ZStack`, so the top-right (small) or bottom-right (medium) corner belongs to
the link and every other pixel belongs to start/stop. No time window, no double-tap
heuristic, no second tap.

**The button must fill the tile.** `contentShape(Rectangle())` on the label is what makes
the padding part of the target. Anything the button does not cover becomes the system's
default app launch — the exact failure the user reported. The link is the only deliberate
opening area; there is no bare `widgetURL` on the tile.

### 5.2 Tap per state — the unambiguous table

| State | Primary press | Open link | Locked device |
|---|---|---|---|
| `I1` / `I2`, `capability.startMode == .background` | `StartInBackgroundIntent` — starts the capture in the app's process, **no scene** (not enabled until §11.1) | none (no session to open) | n/a (Home Screen) |
| `I1` / `I2`, `startMode == .inApp` | `OpenAndStartIntent` — opens the app **directly into the running session** and starts | none | n/a |
| `I3` mic off | `OpenAppIntent` — opens the app on the Sleep tab with the permission card; **no start attempt** | none | n/a |
| `I4` start failed | `OpenAndStartIntent` — the honest retry; never silently retries the background path | none | n/a |
| `I5` bridge | `OpenAppIntent` — opens the app to repair the channel | none | n/a |
| `A1` / `A2` | `StopRecordingIntent` — stops in the app's process, **no scene**; the night is saved | `Link("sleeptight://recording")` — opens the Sleep tab on the live session | buttons inactive until unlock |
| `A3` stale | `OpenAppIntent` — the app must reconcile a session the widget can no longer trust | `Link("sleeptight://recording")` | buttons inactive until unlock |
| `W1` armed | `StartNowIntent` — starts now (opens the app when `inApp`) | none | same |
| `W2` waiting | `StartNowIntent` | none | same |
| `W3` overdue | **no intent** — the whole tile is `Link("sleeptight://sleep")` | the whole tile | opens app |
| `accessoryCircular` active | `StopRecordingIntent` on the whole circle | none | unlock required |
| `accessoryRectangular` active | `StopRecordingIntent` on the whole rectangle | none | unlock required |
| `accessory*` idle | `StartInBackgroundIntent` or `OpenAndStartIntent` by capability | none | unlock required |

The **stop is never destructive-by-accident**: it lives in a 104 × 36 / 70 × 44 coral pill,
and on medium the open link is 38 pt below it. A finger landing on the timer hits Stop (the
primary zone), which is intended — stopping is the tile's only job while it is live — but a
finger landing in the open corner opens the app instead of ending the night.

**The background row is a behaviour, not an API.** An `AppIntent` in a widget runs in the
extension unless the system hands it to the app's process; an extension cannot open the
microphone. `openAppWhenRun = false` is necessary but not sufficient. The spike names the
protocol that actually gets the intent into the app's process without a scene; until it is
device-proven, the app publishes `.inApp` and this row is not used. The design does not
care which API wins — it cares that the label matches the behaviour.

### 5.3 The open link

- **Why it exists.** It is the replacement for the impossible double tap, and it is the
  only way to reach the session without ending it. It is also the VoiceOver escape hatch:
  a start/stop-only tile would be a dead end for someone who wants the full screen.
- **Where it sits.** Small: top-right, because the stop pill owns the bottom. Medium
  bottom-right, because the stop owns the top of the rail. It is at least 38 pt from the
  stop target.
- **What it says.** Medium: `↗ Open` at 11 pt cream 0.72 inside its 44 pt box, no fill, no
  border. Small: glyph only, same 0.72. It is deliberately quieter than the stop; it is an
  exit, not an action. Small drops the word because 44 pt is the whole corner and a word
  there would compete with `Session active`; the medium teaches the glyph, and the glyph is
  the system's own `arrow.up.forward.app`, not an invention.
- **What it links to.** `sleeptight://recording` when a session is live; `sleeptight://sleep`
  for the idle/error states *if* an open link is ever added there — today none is (§5.1
  draws the corner only on `A1`–`A3`), so the idle/error destination exists for a future
  larger tile, not for the shipping ones. The app registers the
  scheme in `CFBundleURLTypes` and routes in `.onOpenURL` to the Sleep tab. The route checks
  the current state: if the session has ended, it shows the normal recording screen and
  **never starts a new night**. No new screen.
- **Fallback if `Link` cannot coexist with the primary `Button` on the target OS:** a
  second `Button(intent: OpenAppIntent())` with `openAppWhenRun = true`. Apple discourages
  intents that only open the app, so this is a fallback, not the design.
- **Accessibility:** one element, label `Open the current session in Sleep Tight.`, 44 × 44.
  The glyph is not a button label on its own.

### 5.4 What "double tap" would require, and why it is refused

1. WidgetKit must report tap counts — it does not.
2. The first tap must be delayed ~300 ms to see whether a second arrives — on the control
   that must start instantly at bedtime.
3. The second tap must reach the widget after `perform()` already started the night — it
   does not.

So the UI does not say double tap, and the code does not simulate one. If a future release
adds a real gesture, the visual grammar survives: the primary stays start/stop, the corner
becomes the open gesture, and the link remains for accessibility.

### 5.5 Press feedback and latency

- **No optimistic tile.** The system dims the pressed button; that is the only immediate
  feedback. The tile changes when the snapshot changes.
- **Background start:** intent `perform()` writes the command and returns; the app starts
  the capture and writes the snapshot. Budget **≤ 1.2 s** to the new tile, **≤ 300 ms** for
  the command write.
- **In-app start:** app launch + capture start **≤ 2.5 s** on an iPhone 15-class device. The
  app opens on the Sleep tab with the timer already running; it must not show an
  intermediate "ready" screen.
- **Stop:** the app is alive with the audio session; **≤ 1 s** to `I1` with the new duration.
- **A failed start is visible within 1.2 s** as `I4`, not as a tile that lies until the next
  reload.

---

## 6. The copy deck

Every visible string, per state and family. `·` is the app's separator with spaces either
side; `—` is the em dash, one character; apostrophes are straight ASCII so they match the
code's literals. `🎙` marks the `mic.fill` glyph in a pill and `↗` the
`arrow.up.forward.app` glyph in the open link; neither glyph is part of the string.

### 6.1 Idle

| State | Small (158) | Medium (338) | Notes |
|---|---|---|---|
| `I1`, background | `7h 13m` · `🎙 Start recording` | `Last night` / `7h 13m` / `🎙 Start recording` | the pill is the only action label |
| `I1`, in-app | `7h 13m` · `🎙 Open & start` · `Opens Sleep Tight` | `Last night` / `7h 13m` / `🎙 Open & start` / `Opens Sleep Tight and starts listening` | the honest label; the caption says what "open" means |
| `I1`, aged 2–6 d | `—` · pill · (caption per capability) | `3 days ago` / `7h 13m` / pill / caption | small refuses the undated number (Amendment W-1) |
| `I2`, no recent ≥ 7 d | `—` · pill (capability) | `No recent nights` / `—` / pill | no recent night is not a start label |
| `I2` empty | `No night yet` 20 pt · pill | `No night yet` / `—` / pill | first launch or all nights aged out |
| `I3` mic off | `Microphone off` / `Turn it on in Sleep Tight` / `Open app` | `Microphone off` / `Turn it on in Sleep Tight` / `Open app` | no start attempt |
| `I4` failed | `Couldn't start` / `Open to try again` / `Open & start` | `Couldn't start` / `Open Sleep Tight to try again` / `Open & start` | clears after 10 min |
| `I5` bridge | `Can't sync` / `Open Sleep Tight` / `Open app` | `Can't sync` / `Open Sleep Tight to reconnect` / `Open app` | never "no night yet" |
| `W1` armed | `Starts 00:30` or `7h 13m` | `Armed for 00:30` / `in 1 hr, 7 min` / `Tap to start now` | unchanged |
| `W2` waiting | `—` or last night's duration | `Waiting to start · tap to start now` | unchanged from v1 |
| `W3` overdue | `7h 13m` | `Armed night didn't start` / `Tap to open` | untouched tap = open |

Date words on medium: `This morning` (ended today), `Last night` (ended yesterday),
`N days ago` (2–6), `No recent nights` (≥ 7), `No night yet` (never). They come from
`WidgetCopy.NightAge.dateWord` and are not retyped on the tile.

### 6.2 Session active

| Surface | Strings |
|---|---|
| small | `Session active` · `3:41:22` · `since 01:12` · `Stop` · open glyph (a11y: `Open the current session in Sleep Tight.`) |
| medium | `Session active` · `3:41:22` · `Sleep session · since 01:12` · `Stop` · `Open` |
| rectangular | `Session active` · `3:41:22` · `Sleep session · tap to stop` |
| circular | `3:41` / `3:41:22` (13 pt) under the `waveform` glyph — no words |
| `A2` unknown start | small: `Recording` / `Open to check` / `Stop`; medium: `Recording` / `Open to check` / `Stop`; rectangular: `Recording` / `Open to check` |
| `A3` stale | small: `Still recording?` / `Open to check` / `Open app`; medium: `Still recording?` / `Open Sleep Tight to check` / `Open app`; no stop, because the app may not be alive to take it |

The state word is **`Session active`** — the user's phrase and the English equivalent of the
spike's "Session aktiv". It is a status word, not the app screen's warmer "Listening": the
tile states the machine state without interpretation. `Sleep session` names what is running;
`Stop` is the button; the accessibility label is the sentence.

### 6.3 Forbidden strings

| Never | Because |
|---|---|
| `Double tap to open` | The platform cannot do it (§1.3). |
| `Start recording` on an `inApp` tile | It opens the app; the label must say so. |
| `Start recording.` in an `I1`/`I2` VoiceOver label on `inApp` | The same lie, spoken. The visible pill and the spoken label come from one source (§6.4). |
| `tap to stop` on the Home Screen active tile | It was a caption doing a button's job; a real `Stop` replaces it. The Lock Screen rectangular keeps the phrase because it has no labelled button. |
| `Paused` | No such phase (`widget.md` §7 check 4). |
| `0` for a missing score or a missing duration | `—` is the refusal (`DESIGN-widget.md` Amendment W-1). |
| `No night yet` when the channel is unavailable | That is `I5`, not empty. |
| The app name as the only label | The user's original complaint; every idle tile now has a verb. |

### 6.4 Accessibility labels

| State | Label |
|---|---|
| `I1`, background | `Sleep Tight. Last night, 7 hours 13 minutes. Start recording.` |
| `I1`, in-app | `Sleep Tight. Last night, 7 hours 13 minutes. Open Sleep Tight and start recording.` |
| `I2` empty, background | `Sleep Tight. No night recorded yet. Start recording.` |
| `I2` empty, in-app | `Sleep Tight. No night recorded yet. Open Sleep Tight and start recording.` |
| `I3` mic off | `Sleep Tight. Microphone access is off. Open Sleep Tight to turn it on.` |
| `I4` failed | `Sleep Tight. The recording couldn't start. Open Sleep Tight and start recording.` |
| `I5` bridge | `Sleep Tight. The widget can't read the current state. Open Sleep Tight.` |
| `A1` | `Sleep Tight. Recording since 1:12 AM. Stop recording.` (the elapsed time is spoken by the timer's own value where VoiceOver exposes it; do not compose a second, stale duration) |
| `A2` | `Sleep Tight. Recording. Stop recording.` |
| `A3` | `Sleep Tight. The recording may have ended. Open Sleep Tight to check.` |
| `W1` / `W2` | as in `DESIGN-widget.md` §8, with `Start recording now.` — on **both** paths: this tap really does start the night (`StartNowIntent` starts it, and on `startMode == .inApp` opens the app straight into the running session). It is not a background-only claim, and it is never used on `I1`/`I2` |
| `W3` | `Sleep Tight. Armed night didn't start. Open Sleep Tight.` |
| Open link | `Open the current session in Sleep Tight.` |
| `Stop` pill | visible `Stop`, accessibility label `Stop recording.` |
| Dot | `.accessibilityHidden(true)`; the word is the state |

The deck obeys one rule: **a label must be true of the tap it is attached to.** On the only
configuration that ships today (`startMode == .inApp`), `I1` and `I2` say *open and start*;
only `W1`/`W2` — where the tap starts the night without a second press — may say *start now*.
If the background path is ever proved, the background rows above become reachable and no
other string changes.

### 6.5 Accessibility rules that go with the deck

- The whole primary zone is one button; the timer is one `Text`, never split.
- The dot is decoration; the word is the state. Never colour-only.
- 44 × 44 minimum for the open link. The stop pill is 36 pt tall on small, but its **hit
  area is the whole 126 × 126 primary zone**, far past 44.
- Text never below 11 pt on the Home Screen.
- Dynamic Type is clamped to `.accessibility1` on the Home Screen, as in
  `DESIGN-widget.md` §2.2. Degradation order: (1) drop the medium meta line; (2) drop the
  word `Open` and keep the glyph; (3) keep the state word, the timer and the stop label —
  never truncate the timer or drop the stop; (4) if the stop pill cannot fit its label,
  reduce it to a 44 × 44 coral circle with the `stop.fill` glyph and the accessibility
  label, never to nothing.

---

## 7. State transitions

```
                    ┌──────────── tap (background) ────────────┐
                    │                                           ▼
  I1/I2 ──tap──▶ starting ──snapshot phase=recording──▶ A1 active ──tap Stop──▶ stopping
     ▲                 │                                     │                     │
     │                 └──failure──▶ I4 failed ──10 min──▶ I1 │                     │
     │                                                        │                     │
     └──────────────── snapshot phase=idle + lastNight ──────┴─────────────────────┘
```

### 7.1 Transition table

| From | Trigger | What the intent does | What the app writes | Tile after | Budget |
|---|---|---|---|---|---|
| `I1` / `I2` | tap primary, `background` | starts the capture in the app's process; no scene | `phase=recording, startedAt=now, capability` | `A1` | ≤ 1.2 s |
| `I1` / `I2` | tap primary, `inApp` | opens the app into the live session; starts on arrival | same | `A1` | ≤ 2.5 s |
| `starting` | capture fails | writes the failure, returns | `lastStartFailureAt=now`; phase stays `idle` | `I4` | ≤ 1.2 s |
| `I4` | tap `Open & start` | opens the app and starts | `phase=recording`, `lastStartFailureAt=nil` | `A1` | app launch |
| `I4` | 10 min pass | — | — | `I1` | timeline entry |
| `A1` | tap primary | writes the stop command; the app is alive and drains it | `phase=idle, lastNightSeconds=now-start, lastNightEndedAt=now` | `I1` | ≤ 1 s |
| `A1` | no heartbeat 30 min / 14 h since start | — | — | `A3` | timeline entry |
| `A3` | tap `Open app` | opens the app; the app reconciles the session | `phase=idle` or a resumed `recording` | `I1` / `A1` | app launch |
| `W1` | tap primary | `StartNowIntent` (opens app when `inApp`) | `phase=recording, startedAt=now` | `A1` | ≤ 2.5 s |
| `W1` | `armedStartsAt` reached | — | existing armed path | `W2` | timeline |
| `W2` | grace expires | — | existing | `W3` | timeline |
| `W3` | tap anywhere | `Link` opens the app, **no intent** | — | app | — |
| any | channel unavailable | — | — | `I5` | render |

### 7.2 The start, step by step (background path)

1. Person taps the tile. The system dims the pressed button.
2. `StartInBackgroundIntent.perform()` runs — in the app's process, no scene — and writes
   `WidgetCommand.start` plus the Darwin notification.
3. `WidgetSync` drains the command, calls `SleepSessionManager.startSession()` (or
   `startNow()` for an armed night, so the night keeps its identity).
4. On success, `WidgetSync` writes `phase=recording`, `startedAt` and reloads both kinds.
5. The next timeline renders `A1`; the timer starts counting from `startedAt`.
6. On failure, `WidgetSync` writes `lastStartFailureAt` and reloads; the tile shows `I4`.

### 7.3 The start, step by step (in-app path)

1. Tap. `OpenAndStartIntent` has `openAppWhenRun = true`.
2. The app comes forward. It must land on `RecordingView` with the capture already
   starting — **not** on the Sleep tab's idle moon with a second tap. If the app was
   already running on History/Sounds/Settings, the intent cannot select a SwiftUI tab by
   itself: it writes a `pendingRoute = .sleep` flag beside the command, and `MainTabView`
   consumes it when `scenePhase` becomes `.active`. The start and the route are one
   transition.
3. The intent/command is drained in `.onChange(of: scenePhase)` or `attach()`; the app
   starts, saves, and writes the snapshot. The tile flips to `A1`.
4. If the person backgrounds immediately, the audio session keeps the night running; the
   stop works from the widget without the app ever coming forward again.

The app's own manual start (tap the moon in the app) writes the same snapshot; the widget
does not care which path started the night.

### 7.4 Stop, step by step

1. Tap the stop pill/tile. System dims it.
2. `StopRecordingIntent` (`openAppWhenRun = false`) writes `stop` **with the `sessionID` it
   saw** and posts Darwin; it does **not** open the app.
3. The app, alive on the audio session, drains the command and stops **only if the id
   matches the current session**; the night is saved. A late stop from a previous night is
   discarded, not applied to the new one.
4. `WidgetSync` writes `phase=idle`, the new duration and end date, and reloads.
5. The tile shows `I1` with the night's length under the moon — the receipt.

If the app was killed, the command is still in the store; the stop executes on the next
launch. Meanwhile the tile shows `A3` after the heartbeat window, not a fake stop.

### 7.5 Idempotency and ordering

- **Command wire format.** The command item becomes a small envelope:
  `{"kind":"start"}` or `{"kind":"stop","sessionID":"6F0C…"}`. The decoder still accepts
  the v1 bare strings `"start"` and `"stop"`; a legacy `"stop"` stops the current session
  (there is only one). The new form is what makes a late stop harmless. `widget.md` §7
  check 3 is amended, not deleted: the two legacy strings must still decode.
- **Command before notification** (existing invariant, `widget.md` §4). A press is drained
  exactly once with `takePendingCommand()`.
- **Start is idempotent:** if `phase == .recording`, a second start does nothing. A rapid
  double press must not create two nights.
- **A stale tap cannot open the app.** The primary zone is a `Button` in every state, so a
  tap on a tile that has not reloaded yet runs the previous state's intent (start), which
  is idempotent — never the system's default app launch. The link is the only opening
  element.
- **Stop is idempotent:** `SleepSessionManager.stopSession()` guards on `state`, and a
  second stop is a no-op.
- **The snapshot is the only truth.** A tile optimistically drawn as recording before the
  snapshot says so is forbidden; a reload that arrives before the write is harmless because
  the provider re-reads the store.

---

## 8. Tokens, fit and contrast

### 8.1 New tokens (everything else is `DESIGN-widget.md` §2)

| Token | Value | Family | Use |
|---|---|---|---|
| `wTimerSmall` | 30 pt semibold, rounded, mono digits | small | `3:41:22` |
| `wTimerMedium` | 32 pt semibold, rounded, mono digits | medium | `3:41:22` |
| `wState` | 11 pt semibold, rounded, tracking 0.3 | small, medium | `Session active` |
| `wMeta` | 11 pt medium, rounded, cream 0.72 | small, medium | `since 01:12`, `Sleep session · since 01:12` |
| `wActionSmall` | 12 pt semibold, rounded | small | pill label |
| `wActionMedium` | 13 pt semibold, rounded | medium | pill label |
| `wErrorSmall` | 16 pt (mic off) / 18 pt (failed, bridge) semibold | small | error value |
| `wErrorMedium` | 22 pt (mic off) / 24 pt (failed, bridge) semibold | medium | error value |
| `wOpenLabel` | 11 pt medium, rounded, cream 0.72 | medium | `Open` inside the 44 pt box |
| `wStopSmall` | 104 × 36, r 18 | small | stop pill |
| `wStopMedium` | 70 × 44, r 22 | medium | stop pill |
| `wOpenTarget` | 44 × 44 | small, medium | open link target |
| `wDot` | 6 pt circle, `Theme.coral` | small, medium | live dot |
| `wPillSmall` | 24 pt tall, r 12, fill cream 0.10, stroke cream 0.22 | small | idle action |
| `wPillMedium` | 28 pt tall, r 14, same | medium | idle action |
| `wMoonIdleSmall` | 52 × 50 | small | idle moon (was 66) |
| `wMoonIdleMedium` | 74 × 72 | medium | idle moon (was 84) |
| `wMoonLiveMedium` | 60 × 58, `listeningGradient` | medium | live moon |
| `wMoonDim` | 46 × 44 (small), 60 × 58 (medium), cream 0.55→gold 0.45, halo 0.16 | both | error moon |

The idle moon is smaller than round 1's because the action pill now shares the tile. The
moon is still the largest object in `I1`/`I2`; the pill is a 24/28 pt strip, not a second
hero.

### 8.2 Measured fit

Measured with the app's SF Pro Rounded on the reference device (393 × 852), at the sizes
above. Percentages are of the live width each string sits in.

| Slot | String | pt | Width | Live | Used |
|---|---|---|---|---|---|
| small value | `7h 13m` | 30 | 95 | 126 | 75 % |
| small value (worst) | `10h 45m` | 30 | 110 | 126 | **87 %** |
| small timer (worst) | `12:59:59` | 30 | 110 | 126 | **87 %** |
| small action (inside the 112 pt pill) | `Start recording` + mic | 12 | 95 | 112 | 85 % |
| small action in-app (108 pt pill) | `Open & start` + mic | 12 | 84 | 108 | 78 % |
| small caption | `Opens Sleep Tight` | 11 | 82 | 126 | 65 % |
| small meta | `since 01:12` | 11 | 51 | 126 | 40 % |
| small state | `Session active` | 11 | 65 | 126 | 52 % |
| small mic value | `Microphone off` | 16 | 106 | 126 | 84 % |
| small mic caption | `Turn it on in Sleep Tight` | 11 | 109 | 126 | **87 %** |
| small failed value | `Couldn't start` | 18 | 109 | 126 | 87 % |
| medium value | `7h 13m` | 38 | 120 | 212 | 57 % |
| medium value (worst) | `10h 45m` | 38 | 139 | 212 | 66 % |
| medium action (inside the 130 pt pill) | `Start recording` + mic | 13 | 103 | 130 | 79 % |
| medium in-app caption | `Opens Sleep Tight and starts listening` | 11 | 167 | 212 | 79 % |
| medium timer | `3:41:22` | 32 | 102 | 156 | 65 % |
| medium timer (worst) | `12:59:59` | 32 | 118 | 156 | 76 % |
| medium state | `Session active` | 11 | 65 | 156 | 42 % |
| medium meta | `Sleep session · since 01:12` | 11 | 118 | 156 | 76 % |
| medium mic value | `Microphone off` | 22 | 146 | 212 | 69 % |
| medium failed value | `Couldn't start` | 24 | 145 | 212 | 68 % |
| rect line 3 | `Sleep session · tap to stop` | 11 | 114 | 138 | 83 % |
| small empty value | `No night yet` | 20 | 105 | 126 | 83 % |

The tightest cells are the small error captions at 87 %, the rectangular line 3 at 83 %
and the small empty value at 83 %. All keep `lineLimit(1)` and `minimumScaleFactor(0.9)`;
nothing truncates at the reference size, and the 375 × 812 class (155 pt wide, 123 live)
still fits because the widths are bounded by the format, not by the content: every digit
is tabular.

### 8.3 Contrast

| Pair | Ratio | Verdict |
|---|---|---|
| cream `#FFFAEC` on night mid `#17143E` | 16.7 : 1 | AAA |
| cream 0.72 on the lightest bloom | 5.23 : 1 | AA for 11 pt |
| cream 0.62 on the lightest bloom | 4.32 : 1 | **rejected** — meta moves to 0.72 |
| coral dot `#F27A6D` on the lightest bloom | 3.93 : 1 | pass for a non-text indicator (≥ 3 : 1) |
| coral **word** at 11 pt | 3.93 : 1 | **rejected** — the state word is cream; only the dot is coral |
| night ink `#0B0D26` on coral stop fill | 7.07 : 1 | AAA |
| cream on coral stop fill | 2.59 : 1 | **rejected** — the stop label is night ink |

The one visual consequence is worth stating: `Session active` is cream, not coral. The dot and
the stop fill carry the live colour; the word carries the state. That is also why the stop
button is the only coral surface on the tile — one live colour, used once.

### 8.4 Dynamic Type

Per `DESIGN-widget.md` §2.2: `.dynamicTypeSize(...(.accessibility1))` on the Home Screen and
`...(.accessibility3)` on the accessory families; geometry is `@ScaledMetric`. Degradation
order for the new active state: meta → open word → nothing else. The timer and the stop
label never shrink below their measured sizes; the stop may become a 44 × 44 circle before
it loses its label.

---

## 9. Implementation map

| File | Change |
|---|---|
| `ios/Shared/WidgetShared.swift` | add `WidgetCapability` (`startMode`, `microphone`, `liveActivities`), `sessionID`, `lastStartFailureAt`, `lastHeartbeatAt`; add the command envelope while still decoding the v1 strings; keep the v1 snapshot decoder working |
| `ios/Shared/WidgetIntents.swift` | `StopRecordingIntent` (unchanged), `OpenAndStartIntent` (`true`), `OpenAppIntent` (`true`, fallback for the link), `StartNowIntent` for armed. **Do not add `StartInBackgroundIntent` until the spike's device test passes**; when it does, it needs the app-process mechanism (`AudioRecordingIntent` + `LiveActivityIntent`) and an authorized Live Activity, and it stays unavailable for full nights (§1.5). |
| `ios/Shared/WidgetCopy.swift` | add `capability`, `startFailure`, `isStale`, the active/stale/blocked/failed/bridge copy; keep the ten-state derivation |
| `ios/SleepTrackerWidget/WidgetAction.swift` | primary `Button` for every state except `W3`; `Link` overlay for the open corner; `.privacySensitive()` moves from the whole tile to the last-night value/score so the live state stays legible |
| `ios/SleepTrackerWidget/SleepTimeWidgetView.swift` | idle action pill; active layout (no moon on small, moon on medium); error skeletons; remove the old `tap to stop` caption |
| `ios/SleepTrackerWidget/SleepAccessoryWidgetView.swift` | active dot/timer line; whole-tile stop intent; no open link |
| `ios/SleepTrackerWidget/WidgetTheme.swift` | no new colours; the stop uses `coral` and `night0` |
| `ios/SleepTracker/Services/WidgetSync.swift` | publish capability (including `liveActivities`) on attach/activation/permission change; write and clear `lastStartFailureAt`; write `sessionID` and the heartbeat every 10 min while recording; keep the change-gated writer |
| `ios/SleepTracker/SleepTrackerApp.swift` / `MainTabView` | register `sleeptight`; `.onOpenURL` routes `recording` and `sleep` to the Sleep tab; consume the intent's `pendingRoute` on activation; refresh permission on activation |
| `ios/SleepTracker/Info.plist` / `project.yml` | `CFBundleURLTypes` with the `sleeptight` scheme |
| `scripts/verify-widget-bridge.swift` | §10 checks |
| `docs/design/widget/states/` | the sheet, generator and renders (§10.2) |

`SleepSessionManager` must stay widget-free (`widget.md` §7 check 8). The app-side start and
stop stay in `WidgetSync`; the widget never imports audio.

**Not in this round:** the Live Activity and the iOS 18 background start. The app publishes
`capability.liveActivities = false` and `startMode = .inApp` until the spike's device test
passes, which keeps every idle tile on `Open & start`. The snapshot fields and the
`StartInBackgroundIntent` seam are added now so enabling the path later is a capability
change, not a redesign — but no full night should ever be started through it while the
activity's 8-hour cap is shorter than the night.

---

## 10. Gate and acceptance

### 10.1 Checks to add to `verify-widget-bridge.swift`

1. **Snapshot and command v2 round-trip:** `capability` (including `liveActivities`),
   `sessionID`, `lastStartFailureAt`, `lastHeartbeatAt`, and the command envelope. The two
   v1 command strings `"start"` / `"stop"` still decode (the old gate assertion is amended,
   not removed).
2. **A v1 payload decodes** with `capability == nil` and renders `Open & start`
   (the honest default), not `Start recording`.
3. **Capability labels:** `.background` + `microphone == .granted` +
   `liveActivities == true` → `Start recording`; every other combination → `Open & start`;
   `nil` → `Open & start`.
4. **`microphone == .denied`** on idle → `Microphone off` / `Open app`; on recording it
   does **not** override `A1`.
5. **`lastStartFailureAt`** within 600 s → `Couldn't start`; at 601 s → `I1`.
6. **`A2`**: `phase=recording`, `startedAt=nil` → `Recording`, no timer, stop present.
7. **`A3`**: heartbeat older than 30 min → `Still recording?` with no stop (this clause
   runs only when `lastHeartbeatAt != nil`); at 14 h since `startedAt` the same, even without
   a heartbeat.
8. **`paused` is refused** (existing check 4; keep it).
9. **Intent flags:** background start `openAppWhenRun == false` **and** the app-process
   mechanism (an extension-process intent cannot open the mic); open-and-start `true`;
   stop `false`; overdue has no intent.
10. **No forbidden string** in the extension: `Double tap`, `tap to stop` on the Home
    Screen active tile, `Paused`, `Start recording` on the `inApp` path.
11. **The open link**, on the states that have one (§5.1), has a 44 × 44 frame and a
    non-empty accessibility label.
12. **The active timer** is `Text(_, style: .timer)` and the extension contains no
    per-second `Timer`/`TimelineReload`.
13. **A stop with a mismatched `sessionID` is ignored**; a stop with no id still stops the
    current session (v1 compatibility).
14. **The tile has no bare `widgetURL`**: every pixel is either the primary `Button` with
    `contentShape(Rectangle())` or — on `A1`/`A2`/`A3` only — the open `Link`.

### 10.2 Stills and the sheet

`docs/design/widget/states/` contains `gen-states.py`, `states.html`, the moon mask, and
four 2× captures:

| File | Pixels | What |
|---|---|---|
| `states-small@2x.png` | 2576 × 500 | five small states: idle ready, idle in-app, active, mic off, start failed |
| `states-medium@2x.png` | 2576 × 984 | four medium states in a 2 × 2: idle ready, idle in-app, active, mic off |
| `states-tap@2x.png` | 2576 × 530 | the hit areas on small and medium |
| `states-lock@2x.png` | 712 × 280 | the Lock Screen active rectangular + circular |

Regenerate: `cd docs/design/widget/states && python3 gen-states.py && open states.html`,
then capture the sections `small`, `medium`, `tap`, `lockcard` at 2× (1400 px viewport, DPR
2). The generator is the geometry source; every number in §3 and §8 exists once in it. Its
body is drawn inside the 16 pt inset, so its content-space numbers are the tile coordinates
of §3 minus 16 (see that folder's `README.md`).

### 10.3 The developer's acceptance checklist

- [ ] Idle says what the tap does; no tile is an app-name/logo-only square.
- [ ] On a `background` device, an idle tap starts a capture with **no app scene** and the
      tile shows `A1` within 1.2 s.
- [ ] On every `inApp` configuration, the label is `Open & start`, and the app lands on the
      running session — not on a home screen and not on a second tap.
- [ ] The active tile shows `Session active`, a live timer, `since HH:MM` (small) or
      `Sleep session · since HH:MM` (medium), and a `Stop` control; the timer does not
      reload the timeline.
- [ ] `Stop` saves the night and returns the tile to `I1` with the new duration, without
      bringing the app forward.
- [ ] The open link opens the session; `Double tap` appears nowhere.
- [ ] Mic denied, start failed, and bridge unavailable each say their own sentence and
      offer one action; none pretends to start.
- [ ] All four registered families render; no string truncates at 375/390/430 pt or at
      AX1; the stop control never disappears.
- [ ] Accessibility labels match §6.4; the dot is hidden; the open link is 44 × 44.
- [ ] The gate prints 0 failures, and the stills in `docs/design/widget/states/` match the
      shipping view.

---

## 11. Open items, and what needs a device

1. **Does a background start work on iOS 18+?** The spike's device test decides
   `capability.startMode` *and* requires an authorized Live Activity. For a full night the
   activity's 8-hour cap makes that path ineligible, so the nightly flow stays `.inApp` and
   every idle tile says `Open & start`. This is the one item that flips a label; it changes
   no layout.
2. **Heartbeat cadence.** 10 minutes, and `lastHeartbeatAt` ships in v2 (§4.2 rule 7) — so
   this is a runtime question, not a schema one: if the timer proves too expensive, the
   field stays `nil` and `A3` falls back to the 14 h cap. Never ship `A3` with neither
   signal.
3. **Lock Screen stop and authentication.** Buttons are inactive on a locked device. QA
   should expect an unlock prompt on the Lock Screen, not a one-touch stop.
4. **`Link` beside a `Button` in one tile.** If iOS 17 refuses it, use the
   `OpenAppIntent` fallback; verify on the device, not only in the simulator.
5. **Live Activity.** Required for the iOS 18 background path, not shipped for the nightly
   flow because of its 8 h ceiling (§1.5). If it is added for shorter sessions, it is a
   second view of the same session with a handoff to the widget at 8 h, never the only stop.
6. **`systemLarge`.** Not offered; if requested, it needs its own layout rather than a
   stretched medium.

## Sources

- Apple, *Adding interactivity to widgets and Live Activities* — supported families,
  `openAppWhenRun`, locked-device behaviour, the warning that an interaction should do
  more than open the app. <https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities>
- Apple, *Keeping a widget up to date* — the 40–70 reload budget, ≥ 5-minute entries,
  reloads outside the budget while the app is active. <https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date>
- Apple, *Displaying dynamic dates in widgets* — `Text(_, style: .timer)` updates without a
  reload. <https://developer.apple.com/documentation/widgetkit/displaying-dynamic-dates>
- Apple, *Displaying live data with Live Activities* — 8 h active, 12 h on the Lock Screen.
  <https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities>
- Apple, `AudioRecordingIntent` — the iOS 18 intent that signals microphone recording and
  lets the system wake the app process for a widget start.
  <https://developer.apple.com/documentation/appintents/audiorecordingintent>
- Apple, `LiveActivityIntent` — runs the intent in the app's process; what the background
  start and its Live Activity rely on.
  <https://developer.apple.com/documentation/appintents/liveactivityintent>
- Apple, `AVAudioSession.ErrorCode.cannotStartRecording` — a recording started from the
  background fails; it can only continue. <https://developer.apple.com/documentation/coreaudiotypes/avaudiosession/errorcode/cannotstartrecording>
- Apple, *Linking to specific app scenes from your widget or Live Activity* — `Link` vs
  `widgetURL`. <https://developer.apple.com/documentation/widgetkit/linking-to-specific-app-scenes-from-your-widget-or-live-activity>
- The technical spike for the start mechanism: `docs/widget-recording-plan.md` (landing
  with the implementation; interim answer, 2026-11-19: no double tap; separate explicit
  open link; start/stop as their own intent buttons; an honest `In App starten` for iOS 17
  and for a failed or unpermitted start; `systemSmall` + `systemMedium` first; the iOS 18+
  background path needs `AudioRecordingIntent` + `LiveActivityIntent` + an authorized Live
  Activity, unproven on device and capped at 8 h).
