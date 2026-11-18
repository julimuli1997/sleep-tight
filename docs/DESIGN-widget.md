# The widget, designed — four families, ten states

**Round 2 design** · written 2026-11-18 · against `docs/PLAN.md` §W2.2 (state matrix), §W2.3
(element → data source), §W4.4 (glyphs), §W4.5 (privacy), §W4.6 (labels) · landed on `main`
@ `1561bb5`; the tree is at 0.5.0 (build 14)

This document is the visual half of the widget contract. `docs/widget.md` remains the round-1
contract for the Home Screen tile; `docs/PLAN.md` §W1–§W8 is the v1 contract for everything. Where
this file and those two disagree, they win and §9 below records the disagreement.

**Families in scope:** `systemSmall`, `systemMedium` (round 1, amended), `accessoryCircular`,
`accessoryRectangular` (new). **`accessoryInline` is not designed** — §W2.1 refuses it and §W4.6
agrees; there is no layout for it here, on purpose.

Everything below is rendered in the sheets in `docs/design/widget/`. The tiles are drawn from one
geometry model at 1 CSS px = 1 pt, with the app's own SF Pro Rounded and the real SF Symbols, so a
number in a table and a number in a picture cannot drift apart.

---

## 0. What this document decides

| Decided by the plan (obeyed, not re-argued) | Decided here (this is the design work) |
|---|---|
| Ten states and their copy — §W2.2 | Which element carries which state on each surface |
| Fixed glyph set for the accessory families — §W4.4 | Glyph size, gap, optical sizing of the value under it |
| Which fields may be drawn — §W2.3 | Type scale, insets, leading, and the live area each string must fit |
| Privacy marks — §W4.5 | What the redacted tile still shows, and why the moon is never a bar |
| The Home Screen keeps round 1's tile | The armed state's legibility fix (N-1) and three smaller resolutions (§9) |
| 16 pt standard content margin — HIG | The size ladder and what flexes across it |

### 0.1 The card's four states, mapped onto the plan's ten

The brief asked for *placeholder, redacted, populated, stale/error*. The plan's matrix is finer, and
every one of those four is in it:

| Brief | States in §W2.2 |
|---|---|
| placeholder | **1** placeholder (the canonical sample night) |
| populated | **2, 3, 6, 6b, 7, 8** — no data, fresh, armed, armed-without-a-night, armed-overdue, recording |
| stale / error | **4** aged 2–6 d, **5** no recent night, **7** armed-overdue, **10** dead channel |
| redacted | **9** redacted |

State **10** (dead channel) is by definition state **2**: §W2.2 says so, and drawing it a second
time would imply a difference that does not exist. The sheets show it as `≡ 2`.

---

## 1. Two visual languages, and why they must stay two

| | Home Screen (`systemSmall`, `systemMedium`) | Lock Screen (`accessoryCircular`, `accessoryRectangular`) |
|---|---|---|
| Background | `NightBackground` — `Theme.AppBackground`'s dark branch, blooms and all | none; the system's `AccessoryWidgetBackground()` + the user's wallpaper |
| Ink | `Theme.cream` on night; state colour on the crescent | `.primary` / `.secondary` only — no brand colour (§W4.4) |
| State carrier | crescent **fill** (cream / gold / coral) *and* number shape | **glyph shape** *and* text; colour is unavailable |
| Rendering mode | `.fullColor` on a default Home Screen | `.vibrant` — the OS flattens our gradients |
| Corner radius | 24 pt, drawn by the system around our content | n/a (a circle, and a bare text block) |

The second column is not a style choice. A Lock Screen widget is drawn in the system's vibrant
material, which converts every custom gradient to one monochrome ink; `WidgetTheme.cream` and
`Theme.gold` are not *wrong* there, they are simply not visible. That is why §W4.4 pins four glyphs
and why the circular tile in this design carries **no** ring and **no** state colour. A design that
leaned on gold for "armed" would produce two identical tiles on the Lock Screen — the exact failure
round 1 fixed for `systemSmall` when the armed night rendered as idle (§2 of `docs/widget.md`).

---

## 2. Tokens

### 2.1 Colour — existing tokens, no new ones

Every value below already exists in `ios/SleepTracker/Views/Theme.swift`. The accessory column has
no colour tokens at all, which is the point.

| Token | Value | Home Screen use | Accessory use |
|---|---|---|---|
| `Theme.cream` | `#FFFAEC` — 1.000, 0.980, 0.925 | value text; idle crescent's middle stop | — |
| `Theme.gold` | `#F2D398` — 0.949, 0.827, 0.596 | armed crescent (N-1); armed caption | — |
| `Theme.coral` (dark branch) | `#F27A6D` — 0.949, 0.478, 0.427 | recording crescent's last stop; "Listening" | — |
| `Theme.violet` | `#8B6FFA` — 0.545, 0.435, 0.980 | idle crescent halo; wallpaper bloom | — |
| `Theme.moon(.dark)` | `#FFFEF9 → #FFFAEC → #F2D398` | idle crescent gradient | — |
| `Theme.listening` | `#FFECD9 → #FFC0A9 → #F27A6D` | recording crescent gradient | — |
| `NightBackground` | `#0B0D26 → #17143E → #301E63` + `violet .34` @ 12%/2% r260 + `indigo(.dark) .28` @ 92%/92% r240 | tile background | — |
| `Theme.cream` at 0.72 | — | caption, idle | — |
| `.primary` / `.secondary` | system | — | every mark on the Lock Screen |

Derived opacities used by this design, all of them on existing tokens:

| Value | Alpha | Where |
|---|---|---|
| caption, idle | `cream @ 0.72` | medium caption |
| "no data" value | `cream @ 0.75` | small `No night yet` |
| skeleton bar (placeholder is **not** a skeleton — see §7) | `cream @ 0.16` | — (reserved, unused in v1) |
| redaction bar | `white @ 0.90` | state 9 |
| accessory glyph and value | `white @ 0.95` | circular, rectangular |
| accessory secondary line | `white @ 0.62` | rect line 1 / line 3 |

**Light mode.** The Home Screen tile is appearance-invariant: it draws the night gradient in both
appearances, as round 1 decided, because the tile *is* the app's night. That removes the light/dark
question rather than answering it badly — and it is why the crescent needs no adaptive variant here,
unlike `MoonButton`'s light-mode stops. The Lock Screen tile never had a background to switch.

### 2.2 Typography

Seven tokens. They are expressed as `Font.custom(_:size:relativeTo:)` so the base size is exact **and**
the text still tracks Dynamic Type — a raw `.system(size:)` does not scale, and a bare text style
would move the layout off the numbers in §3.

| Token | Base | Font | Scales with | Used by |
|---|---|---|---|---|
| `wValueSmall` | 30 pt semibold | `SF Pro Rounded`, `.custom(size: 30, relativeTo: .title)` | `.title` | small value |
| `wValueMedium` | 38 pt semibold | `.custom(size: 38, relativeTo: .largeTitle)` | `.largeTitle` | medium value |
| `wCaption` | 12 pt semibold, tracking 0.2 | `.custom(size: 12, relativeTo: .caption)` | `.caption` | medium caption |
| `wValueCircular` | 20 / 14 / 13 pt semibold | `.custom(relativeTo: .title3)` | `.title3` | circular value (number / clock / string, see N-7) |
| `wLine1Rect` | 12 pt medium | `.custom(relativeTo: .caption)` | `.caption` | rect date word |
| `wValueRect` | 19 pt semibold | `.custom(relativeTo: .title3)` | `.title3` | rect value |
| `wLine3Rect` | 11 pt medium | `.custom(relativeTo: .caption2)` | `.caption2` | rect score sentence / hint |

Rules that go with the table:

1. **Digits are `monospacedDigit()`** on every surface: a live timer and a changing score must not
   re-centre the tile once a second.
2. **Minimum 11 pt.** The HIG floor for widget text; `wLine3Rect` sits exactly on it, and nothing in
   the design goes below it.
3. **Dynamic Type is clamped, per family**, and the clamp is a design decision rather than a bug:
   `.dynamicTypeSize(...(.accessibility3))` on the accessory families and `...(.accessibility1)` on
   `systemSmall`. A widget canvas is fixed and WidgetKit truncates without a scroll affordance, so an
   unclamped AX5 grows text into a clip. §5.4 gives the degradation order so the clamp is not the
   only thing standing between the tile and AX5.
4. **Geometry scales with the text.** Insets and gaps are `@ScaledMetric`-backed at the values in
   §3, so the tile grows coherently instead of text-only.

### 2.3 Geometry and the size ladder

Reference device **393 × 852 pt** (iPhone 15/16 class). The HIG publishes this table per screen
size; the layout must hold at every rung, so everything below is *flexible* around a centred or
leading-aligned stack rather than pinned to absolute coordinates.

| Family | 375 × 812 | 390 × 844 / 393 × 852 | 430 × 932 | Flexes how |
|---|---|---|---|---|
| systemSmall | 155 × 155 | **158 × 158** | 170 × 170 | stack stays centred; inset grows with the canvas |
| systemMedium | 329 × 155 | **338 × 158** | 364 × 170 | value column eats the extra width; moon stays 84 |
| accessoryCircular | 72 × 72 | **72 × 72** | 76 × 76 | glyph and value stay centred; disc is the system's |
| accessoryRectangular | 157 × 72 | **160 × 72** | 172 × 76 | lines are leading-aligned; the third line is the one that gains room |

Spacing tokens at the reference size:

| Token | Value | Family |
|---|---|---|
| `wInset` | **16 pt** | small, medium (HIG standard margin; round 1 shipped 12 on medium — see N-3) |
| `wInsetAccessory` | 11 pt (rect), 7 pt (circular) | the system's accessory margins, left intact |
| `wMoonSmall` | 66 × 64 pt | small — round 1's crescent, unchanged |
| `wMoonMedium` | 84 × 82 pt | medium — round 1's crescent, unchanged |
| `wGlyphCircular` | 22 × 22 pt | circular glyph |
| `wGapMoonValue` | 8 pt (small), 2 pt (circular) | vertical |
| `wGapMoonBlock` | 20 pt (medium) | crescent → text column |
| `wGapValueCaption` | 2 pt (medium), 2 pt (rect leading) | vertical |
| `wRadius` | 24 pt | small, medium — drawn by the system; a token so previews match |

Live areas (the system's content box) — these are the numbers the fit table in §5.2 is measured
against:

| Family | Live area | Text column |
|---|---|---|
| systemSmall | 126 × 126 | 126 |
| systemMedium | 306 × 126 | **202** (306 − 84 − 20) |
| accessoryCircular | 58 × 58 | 58 |
| accessoryRectangular | 138 × 50 | 138 |

---

## 3. The four layouts

![Layout anatomy — all four families](design/widget/sheet-1-anatomy@2x.png)

### 3.1 `systemSmall` — moon, and one number under it

The brief, literally: the app's composition reduced to two elements. Round 1 shipped it; v1 changes
one thing about it (the armed crescent, N-1) and one thing through it (Amendment W-1: `—` instead of
an undated duration).

```
┌──────────────────────────┐   inset 16
│                          │
│          ◗ 66×64         │   crescent, centred
│                          │
│        7h 13m            │   30 pt, cream, tabular
│                          │
└──────────────────────────┘
        158 × 158
```

| Element | Value | Source |
|---|---|---|
| crescent | 66 × 64 pt, fill by state | `phase` + age (§W2.2) |
| value | 30 pt semibold, `cream`, `monospacedDigit` | `lastNightSeconds` / `startedAt` / `armedStartsAt` |
| layout | 8 pt gap, everything centred both axes | — |

There is **no caption**. That is what makes Amendment W-1 necessary and it is also what makes the
crescent's fill load-bearing: a small tile says *what* with the number and *which state* with the
moon, and if either is missing the tile is unreadable from arm's length. It refuses the score
entirely — a two-digit judgement with no label and no verdict beside it is not a fact a tile this
small can date.

![systemSmall, nine states plus the armed variant](design/widget/sheet-2-systemSmall@2x.png)

### 3.2 `systemMedium` — the same two elements, plus the word that dates them

```
┌──────────────────────────────────────────────┐   inset 16
│                                              │
│      ◗ 84×82          7h 13m                 │   38 pt
│                       This morning · tap …   │   12 pt, cream .72
│                                              │
└──────────────────────────────────────────────┘
                   338 × 158
```

| Element | Value | Source |
|---|---|---|
| crescent | 84 × 82 pt | `phase` |
| value | 38 pt semibold, `cream` | as small |
| caption | 12 pt semibold, tracking 0.2 | date word + action (§W4.3) |
| layout | `HStack(spacing: 20)`, text block `VStack(alignment: .leading, spacing: 2)` | |

Round 1 chose "next to" over "under" for this size because a vertical stack in 338 × 158 leaves a
dead band between number and caption. That ruling stands; v1 only spends the caption on the date
word, which is what lets the medium tile keep a number the small one has to refuse.

![systemMedium, nine states plus the armed variant](design/widget/sheet-3-systemMedium@2x.png)

### 3.3 `accessoryCircular` — a glyph, and one number under it

```
      ╭────────────╮    72 × 72, live 58 × 58
     │      ☾       │    glyph 22 pt, .primary
     │      92      │    value 20 pt, .primary
      ╰────────────╯
```

| State | Glyph (§W4.4) | Value | Source |
|---|---|---|---|
| 1 placeholder | `moon.fill` | `92` | the canonical sample night (§W4.5) |
| 2 no data | `moon` (outline) | `—` | — |
| 3 fresh | `moon.fill` | **score**, else duration | `lastNightScore`, else `lastNightSeconds` |
| 4 aged 2–6 d | `moon.fill` | `—` | Amendment W-1 |
| 5 no recent night | `moon.fill` | `—` | Amendment W-1 |
| 6 armed | `moon.stars.fill` | `00:30` | `armedStartsAt` |
| 7 armed-overdue | `moon.fill` | `—` | the armed window is over; a clock would still promise a start |
| 8 recording | `waveform` | live timer | `startedAt` + `Text(_, style: .timer)` |
| 9 redacted | `moon.fill` (unredacted) | redaction bar | §W4.5 |

The score, not the duration, is the primary value in state 3 — this is the one-glance answer at
6 a.m., and a duration under a moon is already the small tile's sentence. When the score is `nil`
the value falls back to the duration, and the two are distinguishable by *shape*: two digits versus
an `h`/`m` string. Nothing needs colour to tell them apart, which is the whole point on this surface.

![accessoryCircular, nine states](design/widget/sheet-4-accessoryCircular@2x.png)

### 3.4 `accessoryRectangular` — three lines, no glyph

```
┌────────────────────────────────────┐   160 × 72, live 138 × 50
│ This morning            12 pt .sec │
│ 7h 13m                  19 pt .pri │
│ Score 92 · Excellent    11 pt .sec │
└────────────────────────────────────┘
```

| Line | Token | Content |
|---|---|---|
| 1 | `wLine1Rect` 12 pt, `.secondary` | the date word — `This morning` / `Last night` / `3 days ago` / `No recent nights` |
| 2 | `wValueRect` 19 pt, `.primary` | duration, live timer, countdown, or the state message |
| 3 | `wLine3Rect` 11 pt, `.secondary` | `Score 92 · Excellent`, `No score yet`, or the action |

This is the only surface with room for two labelled facts, so it is the only one that keeps a number
after seven days: line 1 dates it. When the state message *is* the content (states 2, 5, 7) the stack
collapses to two lines and the message takes line 2 at 16–17 pt — see N-5.

| State | Line 1 | Line 2 | Line 3 |
|---|---|---|---|
| 1 placeholder | `Last night` | `7h 13m` | `Score 92 · Excellent` |
| 2 no data | — | `No night yet` | `Tap to start` |
| 3 fresh | `This morning` / `Last night` | `7h 13m` | `Score 92 · Excellent` / `No score yet` |
| 4 aged | `3 days ago` | `7h 13m` | score sentence if present |
| 5 no recent | — | `No recent nights` | `Tap to start` |
| 6 armed | `Armed for 00:30` | `in 1 hr, 7 min` | `Tap to start now` |
| 7 overdue | — | `Armed night didn't start` | `Tap to open` |
| 8 recording | `Listening` | `3:41:22` | `since 01:12 · tap to stop` |
| 9 redacted | `This morning` (readable) | redaction bar | redaction bar |

![accessoryRectangular, nine states](design/widget/sheet-5-accessoryRectangular@2x.png)

---

## 4. The state matrix, as drawn

Copy is §W2.2's, not mine; the columns are what the sheets show. `·` is the app's separator.
State 10 is state 2 and is not repeated.

| # | State | small | medium | circular | rectangular |
|---|---|---|---|---|---|
| 1 | placeholder | `7h 13m` | `7h 13m` / `Last night · tap to start` | `92` | `Last night` / `7h 13m` / `Score 92 · Excellent` |
| 2 | no data | `No night yet` | `No night yet` / `Tap the moon to start` | `—` | `No night yet` / `Tap to start` |
| 3 | fresh | `7h 13m` | `7h 13m` / `This morning · tap to start` | `92` | `This morning` / `7h 13m` / `Score 92 · Excellent` |
| 4 | aged 2–6 d | `—` | `7h 13m` / `3 days ago · tap to start` | `—` | `3 days ago` / `7h 13m` / `Score 78 · Good` |
| 5 | no recent (≥7 d) | `—` | `—` / `No recent nights` | `—` | `No recent nights` / `Tap to start` |
| 6 | armed | `7h 13m`, or `Starts 00:30` with no night | same + `Armed · tap to start now` | `00:30` | `Armed for 00:30` / `in 1 hr, 7 min` / `Tap to start now` |
| 7 | armed-overdue | `7h 13m` | `7h 13m` / `Armed night didn't start` | `—` | `Armed night didn't start` / `Tap to open` |
| 8 | recording | `3:41:22` | `3:41:22` / `Listening · tap to stop` | `3:41:22` | `Listening` / `3:41:22` / `since 01:12 · tap to stop` |
| 9 | redacted | bar | bar + bar | bar, moon intact | line 1 readable, two bars |
| 10 | dead channel | = 2 | = 2 | = 2 | = 2 |

### 4.1 What each surface refuses

| Surface | Refuses | Because |
|---|---|---|
| small | any number older than one calendar day | Amendment W-1 — no caption to date it |
| small | the score | no room for the verdict that makes a judgement readable |
| circular | the score when it is `nil` (falls back to duration), and any undated number | same honesty rule, applied to the fallback |
| circular | every brand colour | `.vibrant` would flatten it |
| rectangular | the glyph | §W4.4 — text only; the date word identifies the surface |
| medium | `No recent nights` as a *value* | the value slot is where a number lives; the sentence is the caption (N-4) |
| all | `0` as a stand-in for "no score" | §W3.1 rule 3 — `nil` renders `No score yet` / `—` |

![In context: Home Screen and the Lock Screen](design/widget/sheet-6-context@2x.png)

---

## 5. Copy and fit

### 5.1 Where every string comes from

No new vocabulary. Each string is a field from §W2.3 or the app's own words; the design adds only
the *slot* each one lands in.

| String | Source | Surfaces |
|---|---|---|
| `7h 13m`, `10h 45m`, `<1 min` | `WidgetSnapshot.durationLabel(seconds:)` — identical to `SleepSession.durationLabel` (round-1 gate) | all four |
| `3:41:22` | `Text(startedAt, style: .timer)`, system-drawn | all four |
| `00:30`, `Starts 00:30` | `Text(armedStartsAt, style: .time)` | small, circular |
| `in 1 hr, 7 min` | `Text(armedStartsAt, style: .relative)`, system-drawn | rectangular |
| `92` | `lastNightScore` | circular, rectangular |
| `Excellent` / `Good` / `Fair` / `Low` | `SleepScore.band(for:).verdictWord` — the app's words, compiled in (§W6.1) | rectangular |
| `This morning` / `Last night` / `3 days ago` / `No recent nights` | `lastNightEndedAt` + `Calendar` (calendar days, §W4.3) | medium, rectangular |
| `No score yet` | `lastNightScore == nil ∧ lastNightEndedAt != nil` | rectangular |
| `No night yet`, `Tap the moon to start`, `Tap to start`, `Armed`, `Listening`, `No recent nights`, `Tap to start now`, `Tap to open` | §W2.2's cells, verbatim | as tabled in §4 |
| `—` | the refusal glyph for an undated number (Amendment W-1) | small, medium, circular |

**Formatting rules.**

1. `durationLabel` is the only duration format in the product. No second "compact" variant is
   introduced for the small families — nothing in this design needed one (see 5.2, worst case 97 %).
2. The timer keeps its seconds on every surface. The narrowest instance — circular at 13 pt — measures
   `3:41:22` at 45 of its 58 pt, so nothing is dropped; and because `Text(_, style: .timer)` is drawn
   by the system, a running night needs no per-second reload on any surface.
3. An em dash `—`, one character, never `--` and never `0m`. It is a refusal, and it has to look
   like one.
4. `·` separates the fact from the action in a caption, with spaces either side. The right-hand half
   of every caption is a verb phrase, so a reader who stops after the first clause still gets a fact.

### 5.2 Measured fit — every string, at its size, against its live width

Measured with the app's own SF Pro Rounded (regular weight 500/600) on the reference device. This is
the check the brief asked for ("avoiding truncation at the smallest sizes"); nothing overflows, and
the tightest cells are listed first.

| Slot | String | pt | Width | Live | Used |
|---|---|---|---|---|---|
| small value @155 | `10h 45m` | 30 | 119 | 123 | **97 %** |
| small value | `10h 45m` | 30 | 119 | 126 | 94 % |
| rect line 2 | `Armed night didn't start` | 12 | 125 | 138 | 90 % |
| small value | `Starts 00:30` | 20 | 113 | 126 | 90 % |
| rect line 2 | `No recent nights` | 16 | 116 | 138 | 84 % |
| small value | `3:41:22` | 30 | 103 | 126 | 82 % |
| rect line 3 | `since 01:12 · tap to stop` | 11 | 111 | 138 | 80 % |
| small value | `No night yet` | 19 | 101 | 126 | 80 % |
| circular value | `7h 13m` | 13 | 42 | 58 | 73 % |
| circular value | `3:41:22` | 13 | 45 | 58 | 77 % |
| circular value | `00:30` | 14 | 39 | 58 | 68 % |
| circular value | `92` | 20 | 24 | 58 | 42 % |
| medium value | `10h 45m` | 38 | 151 | 202 | 75 % |
| medium value | `3:41:22` | 38 | 131 | 202 | 65 % |
| medium caption | `This morning · tap to start` | 12 | 135 | 202 | 67 % |
| medium caption | `Armed · tap to start now` | 12 | 126 | 202 | 63 % |
| medium caption | `Armed night didn't start` | 12 | 125 | 202 | 62 % |
| rect line 1 | `Armed for 00:30` | 12 | 86 | 138 | 63 % |
| rect line 2 | `in 1 hr, 7 min` | 19 | 102 | 138 | 74 % |
| rect line 3 | `Score 92 · Excellent` | 11 | 93 | 138 | 67 % |

Two consequences worth naming:

- **The small tile's worst case is a two-digit-hour night at 97 %** of the live width on the smallest
  device (`10h 45m` = 119 of 123 pt). Because every digit is tabular, `11h 05m` and `12h 59m` measure
  the same or less, so the worst case is bounded by the *format*, not by how long someone slept.
  `minimumScaleFactor(0.9)` with `lineLimit(1)` is specified anyway: it is insurance for a locale
  whose separator is wider, not a fix for a night that clips.
- **The rectangular tile's longest string is a sentence, not a label** (`Armed night didn't start`).
  It is set at 12 pt rather than the 15 pt the collapsed stack would otherwise use, because at 15 pt
  it measures 156 pt — 113 % of the line, and it clips (N-6).

### 5.3 The size ladder's tightest rung

On the 375 × 812 class (small 155, medium 329, rect 157) the same strings measure **97 %**, 70 % and
92 % of their live widths — the layout holds, and that is why the type is fixed and the *canvas* is
what changes across devices.

### 5.4 Degradation order when Dynamic Type outgrows the canvas

Fixed, and in this order, so the clamp in §2.2 is only a backstop:

1. drop medium's caption to `lineLimit(1)` + `minimumScaleFactor(0.85)`;
2. drop the circular value to 13 pt;
3. drop the rect's line 3 entirely (the date word and the value are the facts; the score sentence is
   the third thing);
4. only then truncate, and never on the value.

---

## 6. Privacy — what redaction is allowed to take

§W4.5 marks the **score**, the **verdict**, and (accessory only) the **duration** as
`.privacySensitive()`. The moon, the state word and the armed clock are not marked. The design
consequences:

| Surface | Marked | Stays legible | Looks like |
|---|---|---|---|
| circular | the value | glyph, and therefore the state | `moon.fill` + one bar |
| rectangular | line 2 and line 3 | line 1 — the date word | `This morning` + two bars |
| small | the value | the crescent | crescent + one bar |
| medium | the value and the caption | the crescent | crescent + two bars |

- **The moon is never redacted.** It is the only thing that says which app this tile belongs to, and
  a Lock Screen full of identical grey bars is a worse privacy outcome than a crescent.
- **Every value sits in a fixed-height frame** (§W4.5), so the bars land on the number's rectangle
  and the tile does not re-proportion when the device unlocks. The heights in §3 are those frames.
- **The bar is `white @ 0.90`**, one continuous rounded rect per value, radius ≈ 0.3 × its height —
  the same shape the system draws, drawn here only so the sheet can show it.
- **One wording note** (N-9): the value slot carries the mark on all four surfaces even though §W4.5
  scopes the duration to the accessory families. The system applies it only where the tile is
  actually locked, so the Home Screen is unchanged and row 9 stays drawable.

---

## 7. Placeholder — a sample night, not a skeleton

§W4.5 makes state 1 the *canonical illustrative night*: `7h 13m`, score `92` → `Excellent`. So the
placeholder is not a skeleton and not a redaction; it is the tile at full fidelity, with invented
values, shown only where the system is demonstrating the shape (gallery, preview).

That is the right call for this widget and worth stating plainly, because the obvious alternative is
wrong here: a skeleton of a 30 pt number is a bar the exact width of `7h 13m`, so the tile
*re-proportions* the moment data lands, and a gallery of nine states would show nine different
skeletons. The sample night is honest (`getSnapshot` refuses it for a real tile, §W4.5) and it shows
the tile's true composition.

---

## 8. Accessibility

Labels are §W4.6's, verbatim; the design's job is to make them produceable.

| Requirement | Design decision |
|---|---|
| One element per tile | the whole tile is one `Button`; the value is a single `Text`, never split into glyphs |
| The crescent and the accessory glyph are decoration | `.accessibilityHidden(true)` — the state is in the label, not the symbol name |
| Durations are spoken as words | `7 hours 13 minutes`, never `7h 13m` — the label is composed from the same fields, separately formatted |
| Colour is never the only encoder | Home Screen: fill **and** number shape. Lock Screen: glyph **and** text |
| Text never below 11 pt | §2.2 rule 2 |
| Touch target | there is no target to miss: the whole tile is the button (155–338 pt wide, far past 44) |
| Redaction | an open question, not a decision — see §11 |

---

## 9. Where this design deliberately departs, and how to overrule it

Each note is a proposal with its reason. None of them contradicts a state, a data source or a glyph
in the plan; they resolve cells the plan leaves open or fix a legibility defect the plan inherits.

| # | Decision | Why | Overrule by |
|---|---|---|---|
| **N-1** | Armed crescent is **flat `Theme.gold`**, not round 1's `goldGradient` | `goldGradient` (`#FFF6E0 → #F2D398`) differs from the idle gradient (`#FFFEF9 → #FFFAEC → #F2D398`) only in its first stop. At 66 pt that is a texture, not a state — an armed tile reads as idle from across a room. Round 1's prose ("gold when a night is armed") is what the spec should have drawn. | keeping `goldGradient` and accepting that only the medium caption distinguishes armed |
| **N-2** | Circular's primary value in state 3 is the **score** (`92`), with the duration only as fallback | §W2.2 says exactly this. Flagging the risk: a bare `92` under a moon can read as a percentage of anything. It is acceptable *because* the score never appears on circular without the app's own glyph and because the rectangular family carries the verdict word; if round 3 puts a score anywhere without a word beside it, this is the rule to revisit. | adding a `%` or a `/100` — both were rejected for width and for noise |
| **N-3** | `wInset` is **16 pt** everywhere on the Home Screen; round 1 shipped 12 on medium | HIG's standard margin, and the 4 pt it steals are the 4 pt the caption had spare (measured 67 % of the column) | keeping 12 — the tile then looks 4 pt looser than the system's own widgets next to it |
| **N-4** | State 5 on medium is `—` as the value, `No recent nights` as the caption | §W2.2 row 5 gives medium one string; the value slot is where numbers live and §W4.3 suppresses the duration at ≥ 7 days, so the sentence belongs in the caption. At 38 pt the sentence measures 276 pt — 1.4 × the column — and would clip. | promoting it to the value at 19 pt (138 pt, 68 % — it fits) with an empty caption; visually a different tile, and the `—` is the more honest value |
| **N-5** | Rectangular collapses to **two lines** for states 2, 5 and 7, with the message on line 2 at 16–17 pt | those states have no date word (nothing recent to date) and no value. Three lines with a blank first would be an empty shelf above every message. | keeping three lines with an empty line 1 |
| **N-6** | Rect state 7's message is set at **12 pt**, not 15 | measured: `Armed night didn't start` is 125 pt at 12 pt (90 % of 138) and 156 pt at 15 pt — 113 %, which clips. §5.2 exists to prevent exactly that | shortening the string, which §W2.2 pins |
| **N-7** | Circular uses **optical sizes inside one fixed-height frame**: 20 pt for a number (`92`, `—`), 14 pt for a clock, 13 pt for a timer or duration | a two-glyph number and a seven-glyph timer cannot share a size in 58 × 58. §W4.5 requires a fixed-*height* frame for redaction, not one size; the frame is 20 pt tall in every state | one 15 pt size for everything — the score then loses its position as the headline read |
| **N-8** | State 6 on small/medium shows the **duration** when there is a previous night, and `Starts 00:30` only when there is none | §W2.2's cell (`Starts 00:30` (duration if there is one)) admits both readings. This one keeps the armed fact in the crescent's gold and never sacrifices a number to a clock the tile can get from the app. Both variants are drawn on the sheets, so the choice is visible rather than assumed | swapping the precedence — the `6b` frame shows what that looks like |
| **N-9** | `.privacySensitive()` goes on the value slot of **all four** families, though §W4.5 scopes the duration mark to the accessory families | §W2.2 row 9 draws bars on small and medium, so the marks have to exist there for that row to be drawable. The system only applies them in a locked context, which for iOS 17 is the accessory families (plus `systemSmall` on an iPad Lock Screen) — so the Home Screen is unchanged and no extra redaction appears | marking only the accessory views, and accepting that row 9's small/medium cells describe something the code cannot produce |
| **N-10** | Grace reads as **armed** on every surface (Amendment W-3.1): crescent flat gold, glyph `moon.stars.fill`, press still "start now". One line changes — `accessoryRectangular`'s countdown becomes `Waiting to start`; circular keeps the clock `00:30`; medium's caption becomes `Waiting to start · tap to start now`; small keeps its value slot (fresh duration, else `—`). | The window is a night that is still startable, so `Armed night didn't start` (row 7) is a verdict the tile has not earned yet. A relative countdown is the only string the passing instant falsifies — `in 1 hr, 7 min` becomes `12 min ago`, the wrong tense for an armed night — and rectangular is the only surface that renders one. A clock is not a countdown: `00:30` still names the armed instant. | a fifth state with its own copy — it is row 6 with one line substituted, and `WidgetCopy.State.waiting` already carries it. Giving the small tile the clock is the thinnest cell either way and needs a code change |
| **N-11** | Armed + previous night ≥ 2 calendar days old: `systemSmall` shows `—` (Amendment W-3.2). **W-1 beats N-8.** N-8's `Starts 00:30` fallback fires only when there is *no* previous night, not when one has been refused; medium keeps the duration with its armed caption, rectangular the countdown, circular the clock. | W-1 amends the round-1 contract; N-8 is a note resolving an open cell, so it cannot reopen a decided rule. On a captionless tile a 3-day-old `7h 13m` reads as last night, which is the lie W-1 exists to prevent; the gold crescent already says *armed*. | a new amendment to W-1 — not a re-reading of N-8. N-8's own wording is unchanged and still governs the case it names (no previous night at all) |

N-10 and N-11 are ratifications, not proposals: they write down the two cells Amendment W-3 decided
in `docs/PLAN.md` §W2.4, so the design half and the plan half cannot drift apart. Their *overrule by*
column says what a reversal would cost; a reversal needs an amendment in the plan, not an edit to
this table.

---

## 10. Assets

Everything is in `docs/design/widget/`.

| File | What |
|---|---|
| `sheet-1-anatomy@2x.png` | one annotated layout per family: dimensions, live area, token sizes |
| `sheet-2-systemSmall@2x.png` | nine states + the armed variant, labelled |
| `sheet-3-systemMedium@2x.png` | nine states + the armed variant, labelled |
| `sheet-4-accessoryCircular@2x.png` | nine states, labelled |
| `sheet-5-accessoryRectangular@2x.png` | nine states, labelled |
| `sheet-6-context@2x.png` | Home Screen and Lock Screen composites |
| `renders/<family>-fresh@{1,2,3}x.png` | the populated tile at each density, exact pixel sizes (158 / 316 / 474 for small) |

**No asset catalogue entries are needed, and none were added.** The tile is drawn, not pasted: SF
Symbols plus SwiftUI gradients and text. There is no bitmap in the design, so there is no
`imageset` for it — an empty one would be a lie about how the widget renders. The `@1x/@2x/@3x`
files above exist for review and for the doc, at the densities an `imageset` would use, precisely so
the question "did we forget the assets?" has an answer in the repository.

Regenerate:

```bash
# 1 · the sheet
cd docs/design/widget && python3 gen-sheet.py && open sheet.html
# 2 · the symbol masks, if they ever need rebuilding (writes g-*.png next to this file)
swiftc -O -o glyphs glyphs.swift && ./glyphs
# 3 · the PNGs: open sheet.html, then capture each <section id="…"> at 2x and each
#     #<family>-fresh tile at 1x / 2x / 3x. The element ids are stable: anat, small,
#     medium, circular, rectangular, context.
```

The sheet's HTML is the design source of truth for geometry: the tokens in §2.3 exist once, in
`gen-sheet.py`, and both the tiles and the annotation callouts read them. Change a number there and
the picture and the table move together.

---

## 11. Open questions for round 2

1. **Redaction vs the accessibility label.** §W4.5 says a label must not speak a score drawn as a
   bar; §W4.6 composes the label from the same fields. The design has no mechanism to know it is
   being redacted, and VoiceOver on a locked Lock Screen is a real path. Either the label is
   accepted as "the locked device is about to be unlocked anyway" (documented), or the tile needs a
   `redactionReasons`-aware label — a one-line check in the view, if it works. **Needs a device.**
2. **The score on the small tile.** v1 refuses it (no room for the verdict). If the Home Screen tile
   is where people actually look, that refusal costs the product its headline number. Worth
   revisiting with a real usage question, not with pixels.
3. **`AccessoryWidgetBackground` on rectangular.** The plan requires the system material on the
   accessory families; on the Lock Screen a rectangular accessory usually shows the wallpaper
   through it. Whether to draw the material there at all is a one-line experiment on device, and the
   sheets show it transparent.
4. **Accented (tinted) Home Screen, iOS 18.** Out of scope here — the sheets draw `.fullColor`. If
   the tile is ever tinted, N-1's flat gold is the first thing to check, because a tint flattens it
   back into cream.
