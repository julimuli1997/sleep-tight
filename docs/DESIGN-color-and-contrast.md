# Colour and contrast — pills and UI elements that cannot collide

**Design decision, round 1** · written 2026-11-22 · card `t_244fae69` · base `main @ 2e66ad3`
Companions: `design/color/COLOR-SHEET@2x.png` (the pictures) and `design/color/spec_numbers.py`
(the resolver + every number below, reproducible with `python3 spec_numbers.py`).
Reads with `docs/DESIGN-widget.md`; §3.1 of `WIDGET-SPEC-restored-frame` (t_5dccc0df) is the
widget-pill table this document generalises.

---

## 0. What this decides

The complaint is one sentence — *"text and pill fill colour being the same should never happen"* —
and it is not a colour-picking problem. It is the absence of a rule. This document supplies the
rule and the numbers:

| # | Decision |
|---|---|
| D1 | A pill never receives colours. It receives a **role**; one resolver returns `(fill, ink, border)` together. There is no API that lets a call site choose an ink. |
| D2 | **Pills are painted opaque.** A fill is a token, not an alpha over whatever gradient is behind it. The ratio you measure is the ratio on the phone. |
| D3 | Text target **4.5:1** for everything under 17 pt — every pill and chip label in this app. **7.0:1** under Increase Contrast. A border or icon-only control: **3.0:1** (4.5 under Increase Contrast). |
| D4 | Ink is solved, not chosen: the hue itself first (so the brand survives), then the same hue with its lightness moved the minimum distance that reaches the target, then the surface's own ink, then the glass fallback. |
| D5 | **Fill is a privilege.** When no allowed ink can carry a fill — the system tint, Increase Contrast over a mid-tone custom colour, a custom hue at the failure band — the control becomes an **outline**: `ink.primary` on `surface.raised`, stroke in the role hue. Filled and outlined are the same control in two modes. |
| D6 | Disabled is an unfilled state (`surface.field` + `ink.secondary`), never a faded brand fill. Opacity is never the separator between text and background — that is the bug. |
| D7 | One shared token file in `ios/Shared/`; `Theme` and `WidgetTheme` read it instead of mirroring literals. Custom colour, if the `Pill colour` row ships, replaces only the **brand/CTA hue** — never a verdict hue, because a "low" pill must not turn purple. |
| D8 | The guarantee is enforced, not documented: `PillPaint`'s initialiser is private to the resolver, and a harness walks every scheme × contrast × rendering-mode × role × custom colour and fails below target. |

---

## 1. What is actually customizable

Audited against `main @ 2e66ad3` (also confirmed in `t_1df7c04b` §3.1 and `t_5dccc0df` §0):

| Customizable today | Where | Touches colour? | What it can do to a pill |
|---|---|---|---|
| Light / Dark appearance | system | yes | swaps every adaptive token |
| Home Screen **tinted / clear** (iOS 18+) | system, `.widgetRenderingMode == .accented` | yes | flattens every fill and ink to the tint — **1.00:1**, the reported bug |
| Lock Screen vibrant rendering | system | yes | same flattening for accessory families |
| **Increase Contrast** | system, `colorSchemeContrast` | not read anywhere (0 hits) | today: nothing happens; after: targets rise to 7:1 |
| **Reduce Transparency** | system | not read | today: the card's 5.5 % white stays translucent |
| **Differentiate Without Colour** | system | not read | today: hue is the only second encoding on chips and dots |
| Dynamic Type | system | geometry only | the label is `.fixedSize()` in History, so at AX sizes the row is the constraint, not the capsule |
| Smart Invert / Classic Invert | system | yes | luminance-based pairs survive; hue-only meanings do not |
| RTL | system | layout only | pill padding is symmetric already |
| **In-app appearance** (`System` / `Light` / `Dark`) | `app.appearance`, `UserDefaults.standard` | yes — it selects the token branch, it does not change a value | one row in Settings; every adaptive token follows, pills included |

So "every customizable setting" is: four system appearances, four accessibility switches and one
in-app appearance choice. The only custom colour a user can apply today is the Home Screen tint.
If the product wants an in-app pill colour (`t_5dccc0df` §3.2: one row, `Match moon / presets /
Custom…`, stored as `widget.pillColor`), it enters the resolver as **one more hue input** and
changes nothing else in this document. That is the test of whether a rule is a rule.

---

## 2. Why today's pills collide — three causes, measured

The numbers below are WCAG 2.x over the real token literals (`Theme.swift`, `WidgetTheme.swift`).

### 2.1 Ink and fill are the same colour, separated by alpha

`StatusPill` (`Theme.swift:258-285`) paints `fill = color.opacity(0.14)` and `ink = color`.

| Mode | Pill | Before | |
|---|---|---|---|
| light | good / excellent (mint) | `#1D8C74` on `#DFEFEC` = **3.50:1** | ✗ |
| light | fair (goldInk) | `#C28B2D` on `#F6EFE2` = **2.61:1** | ✗ |
| light | low / recording (coral) | `#D6493E` on `#F9E6E4` = **3.57:1** | ✗ |
| light | indigo | `#5A4AE1` on `#E8E6FB` = **4.88:1** | ✓ |
| dark | mint / goldInk / coral | 6.50 / 7.44 / 4.53:1 | ✓ |
| dark | indigo | `#A08CFF` on `#353062` = **4.38:1** | ✗ |

Three of four verdict pills fail AA in light mode (the fourth row, indigo, is the chip hue, not a
verdict). The failure is structural: with one colour on both sides, the only separation is a 14 %
alpha, and 14 % of a light hue over white is still white.

### 2.2 Every call site picks both halves independently

Eight places build a fill and choose the ink separately — only one of them happens to pass:

| Site | Fill | Ink | Before |
|---|---|---|---|
| `InsightsView.swift:498` zoom, active | `Theme.accent` gradient | `.white` | **3.65:1** at the violet stop |
| `InsightsView.swift:791` self-report, selected | `phase(.light) @ 0.22` | inherited | **2.41:1** |
| `InsightsView.swift:842` finding citation | `goldInk @ 0.16` | inherited | **2.56:1** |
| `HistoryView.swift:416` citation chip | `Color.accentColor @ 0.15` | inherited | **3.30:1** on the system blue |
| `SoundsView.swift:150,260` category circle | `tint @ 0.15` | the same tint | **2.59:1** |
| `RecordingView.swift:221` microphone-denied card | `coral @ 0.12` | `Theme.coral` | **3.67:1** (13 pt message) |
| `Theme.swift:248` `SoftButtonStyle` | `indigo @ 0.10` | `Theme.indigo` | 5.19:1 ✓ by luck |
| `PrimaryButtonStyle`, disabled | `accent @ 0.45` | `.white` | **1.75–2.11:1** |

The pattern is the point: where the fill is 10–15 % of the ink's own colour, the result is a
tint of the ink, i.e. the ink and the fill are a few percent apart in luminance. The `SoftButton`
passes only because indigo happens to be dark enough at 10 %.

### 2.3 Alpha fills over a moving backdrop — the dark-mode pill is not safe either

`Theme.surface(.dark)` is `white @ 0.055` over `AppBackground`, whose lower-right radial bloom peaks
near `#614EA3`. A 14 % tint composited there is much lighter than the same tint over the card's
nominal `#242149`:

| Dark pill | live fill at the bloom | ink there | opaque token fill | ink there |
|---|---|---|---|---|
| coral (`low`) | `#75549B` | **2.22:1** | `#412D4E` | 4.53:1 |
| mint (`good`) | `#6261A7` | **3.21:1** | `#2E3B5A` | 6.50:1 |
| goldInk (`fair`) | `#7561A1` | **3.66:1** | `#413A54` | 7.44:1 |

The bloom value is a model of `AppBackground`'s two radial stops at their peaks, not a screenshot
sample — the device capture belongs to the fix lane's QA. But the direction is not in doubt: a pill
that scrolls from the top of a card to the bottom changes its own contrast, because it is not
painted, it is *tinted*. That is why D2 says opaque.

---

## 3. Token model

Three layers. Components may only read layer 2, and pills only through layer 3.

### 3.1 Layer 1 — primitives (fixed literals; no component references these)

| Token | Value | Notes |
|---|---|---|
| `night.900` | `#0B0D26` | the app's darkest ink |
| `night.800` | `#17143E` | widget night, measurement base |
| `night.700` | `#301E63` | widget night bottom |
| `cream` | `#FFFAEC` | |
| `gold` | `#F2D398` | |
| `coral` | `#F27A6D` | "live" |
| `violet` | `#8B6FFA` | brand gradient end |
| `indigo` | `#5A4AE1` | brand gradient start |
| `mint` | `#1D8C74` | |
| `white` / `black` | `#FFFFFF` / `#000000` | extremes, used only by the resolver |

These are the values already in `Theme.swift` and `WidgetTheme.swift`; nothing in this document
changes a brand hue.

### 3.2 Layer 2 — semantic (adaptive; this is the component API)

| Token | Light | Dark | Used by |
|---|---|---|---|
| `Surface.canvas` | `#FAF9FF → #ECE9FE` | `#0B0D26 → #301E63` | `AppBackground` (unchanged) |
| `Surface.card` | `white` | `white @ 0.055` | cards, rows (paint — unchanged) |
| **`Surface.cardBase`** | `#FFFFFF` | **`#242149`** | **measurement + pill compositing only** |
| `Surface.raised` | `#FFFFFF` | `#373458` (`white @ 0.085` over cardBase) | sheets, outlined controls |
| `Surface.field` | `black @ 0.035 → #F6F6F6` | `white @ 0.07 → #333156` | fields, **disabled** controls |
| `Ink.primary` | `#0B0D26` | `#FFFAEC` | body, outlined labels |
| `Ink.secondary` | `#6E6E73` | `#AEAEB2` | secondary labels, disabled |
| `Line.neutral` | `ink.primary @ 0.50` | `ink.primary @ 0.40` | non-brand borders (3.60 / 3.53:1 — gate ≥3:1) |
| `Accent.brand` | `indigo → violet` | same | CTA, moon halo |
| `Accent.live` | `#D6493E` | `#F27A6D` | recording dot, error text |
| `Verdict.good / fair / low` | `#1D8C74 / #C28B2D / #D6493E` | `#6AD8C2 / #F2D398 / #F27A6D` | score band, history status |
| `Phase.deep / rem / light / awake` | unchanged | unchanged | hypnogram (colour is the *second* encoding) |

`Surface.cardBase` is the one new surface, and it is deliberately the card's *nominal* value: the
visible card stays translucent, but anything that must be measured is composited over this opaque
base. That is what makes the ratio deterministic.

### 3.3 Layer 3 — component roles

```
PillRole        .start  .stop  .open  .verdict(Band)  .chip(ChipKind)  .control(ControlKind)
ChipKind        .neutral  .citable  .selected
ControlKind     .zoom  .soft  .icon
PillPaint       { fill, ink, border, ratio }        // returned only by resolve()
```

The role is the whole vocabulary a view has. `pill(title:role:)` takes no colour.

---

## 4. The resolver

Pure, synchronous, no view state. Inputs: `role`, `ColorScheme`, `ColorSchemeContrast`,
`WidgetRenderingMode` (widget), and the optional `pillTint`.

### 4.1 Target ladder

| Class | Normal | Increase Contrast |
|---|---|---|
| **P1** text below 17 pt (every pill, chip, caption in this app) | **4.5:1** | **7.0:1** |
| **P2** text at ≥17 pt semibold or ≥20 pt regular (CTA label, display numerals — WCAG's "large", 14 pt bold equivalent) | 3.0:1 | 4.5:1 |
| **P3** non-text: borders, glyph-only controls, status dots (WCAG 1.4.11) | 3.0:1 | 4.5:1 |

Solve to `target + 0.10` and assert against `target`, so 8-bit rounding cannot eat the margin.
A returned pair below target is a programmer error, not a styling choice.

### 4.2 Tonal — pills and chips (the default)

```
fill   = composite(hue, α, Surface.cardBase)          // α = 0.14 rest, 0.22 selected
ink    = first candidate reaching target, in order:
         1. hue                                       // keeps today's look where it passes
         2. hue.shade(ΔL minimal, ΔH 0, C gamut-mapped) // same colour, just legible
         3. Ink.primary
border = interactive ? solve(hue, Surface.cardBase, 3.0) : none
```

`hue.shade` is a binary search on OKLCH lightness — hue fixed, chroma reduced only where the
display gamut clips. It moves the *minimum* distance that reaches the target, so a pill keeps its
meaning: gold stays gold, it just gets deep enough to read.

Measured result at default settings:

| | fill | ink before | ink after | after |
|---|---|---|---|---|
| light mint | `#DFEFEC` | `#1D8C74` 3.50 | **`#007861`** | 4.60:1 |
| light goldInk | `#F6EFE2` | `#C28B2D` 2.61 | **`#956100`** | 4.60:1 |
| light coral | `#F9E6E4` | `#D6493E` 3.57 | **`#C1342C`** | 4.60:1 |
| light indigo | `#E8E6FB` | `#5A4AE1` 4.88 | unchanged | 4.88:1 |
| dark mint | `#2E3B5A` | `#6AD8C2` 6.50 | unchanged | 6.50:1 |
| dark goldInk | `#413A54` | `#F2D398` 7.44 | unchanged | 7.44:1 |
| dark coral | `#412D4E` | `#F27A6D` 4.53 | unchanged | 4.53:1 |
| dark indigo | `#353062` | `#A08CFF` 4.38 | **`#A591FF`** | 4.60:1 |

Under Increase Contrast (7.0:1, plus a 1.5 pt hairline solved at 4.0:1 against the card):
`#005843`, `#764300`, `#9E0108`, `#462BC4` light; `#73E1CB`, `#F2D398`, `#FFB2A3`, `#D0BEFF` dark.

### 4.3 Solid — a filled control (widget Stop, selected zoom, primary CTA)

```
solid  = hue
ink    = the better of {night.900, cream} by measurement      // only the two brand inks
if ratio < target:  → glass / outline (§4.5)
```

No hue shading on a solid fill: a mid-tone label on a mid-tone block is not a button. With the two
brand inks the failure band is **L\* ∈ (0.174, 0.197)** at 4.5:1 — narrow, so almost every colour
keeps a solid fill — and **L\* ∈ (0.094, 0.335)** at 7.0:1, i.e. a quarter of the lightness space.
That is not a hypothetical: it is why Increase Contrast must be allowed to change a button's shape.

**Gradients are not text backdrops.** A gradient has a range, and a range cannot be asserted; so any
control that carries a label uses a *solid* stop of the brand, chosen so the measured stop is the
one under the text. The single exception is `PrimaryButtonStyle`: its 17 pt semibold label is P2
(3.0:1) and the lightest gradient stop measures 3.65:1, so it is allowed as a gradient — and under
Increase Contrast, where P2 becomes 4.5, it flattens to the indigo stop (white 6.00:1) or goes
outline if 7.0 is demanded.

| Widget Stop | T = 4.5 | T = 7.0 |
|---|---|---|
| Match moon (default) | `#F27A6D` / `#0B0D26` 7.07 solid | unchanged 7.07 |
| Preset Indigo | `#A08CFF` / `#0B0D26` 6.99 solid | `#38316C` / `#FFFAEC` 11.06 glass |
| Preset Gold | `#F2D398` / `#0B0D26` 13.23 solid | unchanged |
| Preset Mint | `#6AD8C2` / `#0B0D26` 11.11 solid | unchanged |
| Preset Violet | `#8B6FFA` / `#0B0D26` 5.23 solid | `#332A6B` / `#FFFAEC` 11.97 glass |
| Custom `#F0E6C8` | 15.33 solid | unchanged |
| Custom `#4C3A8A` | `#FFFAEC` 8.83 solid | unchanged |
| Custom `#7A7A7A` | `#2F2C4C` / `#FFFAEC` 12.64 **glass** | 12.64 glass |
| Pure white / black / equal-to-night | 19.09 / 20.14 / 16.70 solid | unchanged |

This reproduces `WIDGET-SPEC-restored-frame` §3.1 row for row and supplies the three rows it
did not carry (white, black, night-equal).

### 4.4 Border — solved against the surface, never against the fill

```
border = hue.shade( target 3.0, against Surface.cardBase, direction away from the surface )
```
Solved against the surface the control actually sits on, in the direction away from it. On the light
card `#FFFFFF`: mint `#1D8C74` 4.15, goldInk `#BF8829` 3.10, coral `#D6493E` 4.30, indigo `#5A4AE1`
6.00 — and under Increase Contrast each is re-solved at 4.0:1 (gold moves to `#A87300`). In dark mode
the full hue already clears both (5.54–10.47:1). Ink is solved against the fill, border against the
surface — two solves, never one value doing both jobs.

### 4.5 The outline principle (fallback, and the accented mode)

**If no allowed ink reaches the target on the intended fill, the control stops being filled.**

```
outline = { fill: Surface.raised, ink: Ink.primary, border: hue @ target 3.0, width: 1.5 pt }
```
- Widget glass fallback: `fill = hue @ 0.24 over night`, `ink = cream`, `border = 1 pt hue`
  (cream measures 12.64:1 on a mid-grey glass; even a pure-white hue at 0.24 still yields 7.77:1).
- Home Screen `.accented` and Lock Screen vibrant: **no custom fill at all**; `ink` is
  `.primary`/`.secondary`, Start is a 1.25 pt outlined capsule, Stop 2 pt, moon
  `.widgetAccentedRenderingMode(.accented)` — as already specified in `WIDGET-SPEC` §5.
- Increase Contrast + a mid-tone custom colour: outline, because the solid band is too wide.

One sentence covers all three: *when a fill cannot carry legible ink, the fill is what goes.*

### 4.6 Why the reported collision is now impossible

- Fill and ink come from one call. There is no code path that assigns a colour to both.
- The ink candidate list is `{hue, hue.shade, Ink.primary}` — the fill is never a candidate.
- Even if it were, `contrast(x, x) = 1.00` and the resolver asserts `≥ target ≥ 4.5`. The pair
  cannot be returned.
- In the modes that *did* produce 1:1 — tinted/clear Home Screen — neither side is a custom
  colour, so there is nothing to collapse.
- `PillPaint.init` is private to the resolver file; a call site cannot construct a paint literal.

---

## 5. Pills

### 5.1 Roles

| Role | Where | Fill | Ink | Border |
|---|---|---|---|---|
| `.verdict(band)` | score pill (Insights), history status | tonal hue 0.14 | solved | none (non-interactive) |
| `.chip(.neutral)` | filter chip, rest | tonal hue 0.14 | solved | 3:1, because tappable |
| `.chip(.citable)` | finding / event citation | tonal hue 0.16 | solved | 3:1 |
| `.chip(.selected)` | self-report, zoom active | tonal hue 0.22 | solved | 3:1 |
| `.control(.zoom)` | chart zoom, active | solid `Accent.brandSolid` `#5A4AE1` | `#FFFAEC` | none |
| `.control(.soft)` | soft button | tonal hue 0.10 | solved | 3:1 |
| `.start` / `.open` | widget idle CTA / recovery | `cream @ 0.10` / outline | cream / `.primary` | `cream @ 0.22` |
| `.stop` | widget recording | solid hue | extreme | none, or glass |

### 5.2 Anatomy and geometry (unchanged — this is a colour document)

| | Status pill | Chip | Widget Start / Stop |
|---|---|---|---|
| height | 22 pt nominal | 26 pt | 24 pt small / 28 pt medium |
| horizontal padding | 9 pt | 7–10 pt | as `WIDGET-SPEC` §1 |
| radius | capsule | capsule | capsule |
| label | `.caption2` semibold, 11 pt | `.caption2` 11 pt | 13 pt medium |
| tap target | none (not interactive) | 44 pt via `contentShape` | 44 pt action box |

Pills never change height between idle and recording (`WIDGET-SPEC` §1). Colour is the only
channel this document adds.

### 5.3 States

| State | Rule | Measured (light / dark) |
|---|---|---|
| rest | tonal 0.14, ink solved | indigo `#E8E6FB` / `#5A4AE1` 4.88 · `#353062` / `#A591FF` 4.60 |
| selected | tonal 0.22, ink re-solved (not just the fill deepened), 1 pt border | `#DBD7F8` / `#5645DC` 4.60 · `#3F3971` / `#B39FFF` 4.60 |
| pressed | selected paint + existing `scaleEffect(0.97)`, no colour change | — |
| **disabled** | `Surface.field` + `Ink.secondary`, no border, `.disabled(true)` | `#F6F6F6` / `#6E6E73` 4.70 · `#333156` / `#AEAEB2` 5.56 |
| loading | label + `ProgressView` at `ink`, fill as rest | — |

The disabled rule deletes `PrimaryButtonStyle`'s `.opacity(isEnabled ? 1 : 0.45)`, which measures
**1.75:1** (light, violet stop) and **2.11:1** (indigo stop). A disabled control still has to be
readable; it just must not look available, and "unfilled + neutral" says that better than "faded".

### 5.4 Dynamic Type, RTL, Differentiate Without Colour

- **Dynamic Type.** The pill label may scale to `.accessibility1`; padding grows 4 → 6 pt vertically
  at AX sizes; `minimumScaleFactor(0.85)` and one line, so a pill never becomes a paragraph. Colour
  targets are unchanged at every size (P1 does not become P2 by growing).
- **RTL.** Symmetric horizontal padding, glyph on the leading edge mirrors automatically; no
  directional colour. Nothing in the resolver reads layout direction.
- **Differentiate Without Colour.** Colour is already the second encoding for the score (word),
  history (icon) and chips (icon). The two places where hue is *first*: the recording dot gains a
  1 pt ring, and `.chip(.selected)` gains a `checkmark` — 11 pt, at the ink, not a new colour.

---

## 6. Edge cases

| Input | Resolver outcome | Measured |
|---|---|---|
| identical text/fill requested | impossible: ink candidates exclude the fill, and 1.00 < 4.5 | 1.00:1 by definition |
| `#7A7A7A` custom (best brand ink 4.45) | glass: `#2F2C4C` + cream | 12.64:1 |
| pure white / pure black pill | solid, opposite brand ink | 19.09 / 20.14:1 |
| custom colour equal to the night `#17143E` | solid + cream; **plus** a 1.25 pt stroke when `contrast(fill, surface) < 1.5`, or the capsule has no edge | 16.70:1 |
| fill within 1.5:1 of the card | forced `Line.neutral` 1 pt stroke (shape must exist) | — |
| transparent / alpha in `ColorPicker` | `supportsOpacity: false`; any alpha is coerced to 1 before solving | — |
| invalid `pillColor` string in the snapshot | `nil` → default coral (old snapshots decode) | 7.07:1 |
| Increase Contrast + mid-tone custom | outline (§4.5) | ink 7.0+ |
| Reduce Transparency on | surfaces become their opaque values; resolver already measured against opaque | unchanged |
| Smart Invert | pairs are luminance-solved, so they invert together; no custom invert code | — |
| grayscale / protanopia | pass, because the enforced quantity is luminance, not hue | — |
| 320 pt width, AX5 | label truncates at `minimumScaleFactor(0.85)`; pill never widens a row | — |

---

## 7. Before → after, the whole surface

### 7.1 App pills

Covered by §4.2. Three of eight default pairs move (light mint, goldInk, coral); one moves only if a
pill ever uses indigo in dark. All four fills keep their exact hex.

### 7.2 Other components (light appearance)

| Site | Before | After | |
|---|---|---|---|
| zoom, active | 3.65:1 white on the violet stop | solid `#5A4AE1` / `#FFFAEC` | 5.75:1 |
| self-report, selected | 2.41:1 gold on `@0.22` | `#F2E5D1` / `#8F5B00` + border | 4.60:1 |
| finding citation | 2.56:1 | `#F5ECDD` / `#945F00` + border | 4.60:1 |
| history citation | 3.30:1 system blue | `#E6E4FA` / `#5A4AE1` (brand, not system accent) | 4.81:1 |
| sounds category circle | 2.59:1 | glyph at `#956000` on `#F6EEE0` | 4.60:1 |
| microphone-denied card | 3.67:1 | text at `#C3362E` on `#FAE9E8` | 4.60:1 |
| soft button | 5.19:1 ✓ | unchanged | 5.19:1 |
| primary CTA, disabled | 1.75–2.11:1 | `#F6F6F6` / `#6E6E73` | 4.70:1 |
| scrub card's event chip | 16.68:1 by luck (gold `@0.14`, ink inherited) | `#EEE6D8` / `#905B00` + border | 4.60:1 |

The zoom control is the one place a *look* changes on purpose: white on the violet gradient stop is
3.65:1 for an 11 pt label. It becomes the solid indigo end of the same gradient, which is the same
brand, one step darker.

The scrub card's chip is the one site that needed a **surface** of its own. It is the same object
as a History citation — a moment of the night whose clip plays — but it sits on `Theme.fieldFill`,
one layer below the card, so it resolves through `PillEnvironment.field`. The distinction is not
cosmetic: the field is `#F6F6F6` by day and `#333156` by night, and the *same* gold chip resolved
against the card base records 7.24:1 where the phone paints 5.92:1. Two chips that agree in role
and disagree in layer must therefore disagree in expected value, and `fieldChips` asserts both.

Its old 16.68:1 was an accident: gold at 14 % with the label's ink inherited from the card. Nothing
forced that ink to stay legible, and a second copy of a 14 % alpha lived at the call site. The chip
now carries a measured ink like every other pill, which is *lower* contrast and correct — 4.60:1 is
a solved pair, 16.68:1 was an unmeasured one.

### 7.3 Widget

§4.3 reproduces the approved widget table. The default tile does not change: Stop 7.07:1, Start
10.17–14.44:1 (cream on `#453471` … `#23253A`), selected Start 7.92:1, `Open` outlined.

### 7.4 Floating tab bar

The bar is the one text-on-a-fill surface that is not a pill: it is chrome, it has no state to
encode, and it keeps its `.ultraThinMaterial`. It is therefore **outside** the resolver — and it is
still measured, because "outside the spec" was the reason nobody had checked the only remaining
text-on-a-fill in the app.

A material cannot be solved. It can be sampled, once, on a still, and pinned. The still, the method
and the numbers:

| | |
|---|---|
| capture | `docs/design/color/captures/tab-bar-light.png` / `-dark.png` (strips of the 1206 × 2622 still) |
| device | iPhone 17 simulator, iOS 27.2, `xcrun simctl io … screenshot` |
| screen | Sleep tab, empty state — the bar floats over `AppBackground` only |
| geometry | capsule x 62…1140, y 2338…2496 |
| sampled | glyph-free band y 2344…2356, 48 px patches, x 340…1135 (labels start below y 2400) |
| light fill | `#EFEEF6` (x 360) → `#ECEBF5` (x 1040); worst for a dark ink = `#ECEBF5` |
| night fill | `#251F3F` (x 360) → `#2C264A` (x 1040); worst for a light ink = `#2C264A` |

The solve target is the **worse** of that patch and `Surface.field` — the lightest surface the app
paints behind the bar — because one still only pins one state of a composite that moves with
whatever scrolls under it. By day the patch is worse (3.76:1 < 3.98:1), by night the field is
(4.31:1 < 4.94:1). `BarSurface.fill` implements that rule, and `tabBar` re-derives it.

| Slot | Before | After | |
|---|---|---|---|
| idle, light | `#7A729E` on `#ECEBF5` | `#6C648F` | 3.76 → 4.60:1 |
| idle, night | `#9C92C8` on `#333156` | `#A197CD` | 4.31 → 4.60:1 |
| idle, Increase Contrast (both) | — | `#504871` / `#C8BEF6` | 7.10:1 |
| selected slot | cream on `Theme.accent` | `#5A4AE1` / `#FFFAEC`, the zoom's role | 3.50 → 5.75:1 |

The selected slot is not a new decision: it is `.control(.zoomActive)`, the same solid the chart's
zoom wears, for the same reason — a gradient cannot answer a target, and its violet stop was already
3.50:1 under a 9.5 pt label. The only thing the bar keeps of its own is the tint (`#FFFFFF@0.45` by
day, `#181434@0.55` by night, both pinned next to the fill: change one and the capture has to be
retaken) and the hairline.

---

## 8. What does **not** change (default settings)

"Default appearance is unchanged" is satisfied everywhere it *already passes*, and what fails is
exactly what this document is fixing:

- unchanged: all four tonal fills, all dark-mode verdict inks, the default widget Stop and Start,
  the soft button, the light indigo pill, every radius, size, inset and string;
- changed on purpose: three light-mode verdict inks (2.61–3.57 → 4.60), the zoom label, the
  disabled button, five chips/circles/cards that were never measured;
- changed as a consequence of D2: in dark mode, a pill that overlaps the lower-right bloom is now a
  fixed `#412D4E` instead of a see-through mauve (`#75549B` at the bloom). That is the visible price
  of a provable ratio. The alternative — keep alpha, solve the ink against the lightest backdrop —
  changes *every* dark pill's ink, so it was rejected.

---

## 9. Settings → behaviour

| Setting | Read as | What changes |
|---|---|---|
| Light / Dark | `colorScheme` | token branch; both resolved, both gated |
| Appearance (System / Light / Dark) | `app.appearance` | which branch `colorScheme` takes; both branches already resolved and gated; `.system` returns to the OS |
| Increase Contrast | `colorSchemeContrast == .increased` | P1 4.5→7.0, P2 3.0→4.5, P3 3.0→4.5; hairline 1→1.5 pt; solid that cannot reach 7.0 → outline |
| Reduce Transparency | `accessibilityReduceTransparency` | `Surface.card` → `cardBase`; no other token changes |
| Differentiate Without Colour | `accessibilityDifferentiateWithoutColor` | ring on the live dot, checkmark on selected chips |
| Dynamic Type | `dynamicTypeSize` | padding 4→6 pt above `.xxLarge`; colour untouched |
| Smart Invert | `accessibilityInvertColors` | nothing — luminance pairs travel together |
| Home Screen tinted/clear | `widgetRenderingMode == .accented` | no custom fill; `.primary` ink; 1.25/2.0 pt strokes |
| Lock Screen | family + vibrant | same as accented |
| `Pill colour` (if it ships) | `pillTint` from the snapshot | replaces the *brand* hue only (.start/.stop/.open/.control); verdict hues stay semantic |

---

## 10. Implementation map

| File | Change |
|---|---|
| `ios/Shared/ColorTokens.swift` (new) | primitives + semantic tokens + `PillPaint` + `resolve(role:environment:)`; no app-type imports, so both targets compile it |
| `ios/SleepTracker/Views/Theme.swift` | `Theme` re-exports the tokens; `StatusPill` becomes `pill(title:role:)`; `SoftButtonStyle` and `PrimaryButtonStyle` read role paints; delete `.opacity(0.45)` |
| `ios/SleepTrackerWidget/WidgetTheme.swift` | reads `ColorTokens`; the literals and the `docs/widget.md` §7 grep gate go away |
| `ios/SleepTrackerWidget/WidgetPill.swift` | role + paint in, no colour literals, no width/height |
| `ios/SleepTrackerWidget/SleepTimeWidgetView.swift` | Start/Stop via roles; `@Environment(\.widgetRenderingMode)` branch |
| `ios/SleepTracker/Views/InsightsView.swift`, `HistoryView.swift`, `SoundsView.swift`, `RecordingView.swift` | the eight call sites in §7.2 use roles |
| `scripts/verify-pill-contrast.swift` (new) | the §11 matrix as a build gate |

Sketch (illustrative, not the deliverable):

```swift
struct PillPaint { let fill: Color; let ink: Color; let border: Color?; let ratio: Double
    fileprivate init(_ f: Color, _ i: Color, _ b: Color?, _ r: Double) { … }
}

enum PillResolver {
    static func solve(_ role: PillRole, _ env: PillEnvironment) -> PillPaint {
        let surface = Surface.cardBase(env.scheme)
        switch role {
        case .verdict(let band):
            return tonal(hue: band.hue(env.scheme), surface: surface, alpha: 0.14, target: env.target(.p1))
        case .stop:
            return solid(hue: env.pillTint ?? Primitive.coral, surface: surface, target: env.target(.p1))
        …
        }
    }

    // tonal: fill is opaque, ink is the first candidate that measures
    static func tonal(hue: Color, surface: Color, alpha: Double, target: Double) -> PillPaint {
        let fill = hue.composited(alpha, over: surface)
        for candidate in [hue, hue.shaded(to: target + 0.10, on: fill), Ink.primary] {
            let r = contrast(candidate, fill)
            if r >= target { return PillPaint(fill, candidate, nil, r) }
        }
        return glass(hue, surface, target)       // unreachable for α ≤ 0.24, asserted in DEBUG
    }
}
```

---

## 11. Verification

**Matrix to sweep** (the gate, not a sample): 2 schemes × 2 contrast × 3 rendering modes × 2
differentiate-without-colour × 12 tint inputs (`nil`, 5 presets, `#F0E6C8`, `#4C3A8A`, `#7A7A7A`,
`#FFFFFF`, `#000000`, night-equal, `"nonsense"`) × 10 roles.

Assertions, in this order:
1. every returned pair ≥ the target for that tier and contrast;
2. `fill != ink` and `contrast(fill, ink) > 1.05` (the reported bug);
3. every interactive control's border ≥ 3.0 (4.5 IC) against its surface;
4. `.accented` / vibrant returns no `Primitive` colour as a fill;
5. idle→recording changes no role's height (the widget contract, re-asserted here);
6. default settings reproduce the eight §4.2 pairs bit-for-bit;
7. the scrub card's chips resolve on `Surface.field`, not on the card base (§7.2);
8. the bar's two inks clear the target on the worse of its capture and `Surface.field` (§7.4);
9. a tile-only role (`Start`/`Stop`/`Open`) resolves on whatever surface it is given, and returns
   no widget alpha off the tile (§13.3);
10. every `Capsule()` fill in `Views/` and `SleepTrackerWidget/` is a `PillPaint`, the bar's token,
    or one of the five written exceptions — a sixth fails the gate (§13.4).

`python3 spec_numbers.py` is the reference implementation of all of the above and prints the
matrix used in this document; the Swift port must match it to 2 decimals.

---

## 12. Open items

- The bloom in §2.3 is a model, not a sampled pixel. The fix lane should capture one screenshot of a
  `StatusPill` at the bottom of the Insights card in dark mode before and after D2.
- Whether the `Pill colour` row ships is a product decision (`t_5dccc0df` §3.2). The resolver covers
  the full colour space either way; without the row, the app simply runs on default hues.
- "Increase Contrast" changes shapes, not only numbers. If that is judged too loud, the alternative
  is to cap it at 4.5:1 for mid-tone fills and keep them solid — but then the setting stops doing
  what it says.
- Contrast is not the whole of legibility: the 11 pt semibold label is at the small end. Nothing in
  this document enlarges it, because that would change every row's height; if it should grow, it is
  a separate layout decision.

---

## 13. Implementation status (card `t_3dda5ac5`)

Shipped on `feat/theming-t_3dda5ac5`. The gate is `scripts/check.sh contrast`
(`scripts/verify-pill-contrast.swift`, 96 assertions; every expected number is copied from
`report.txt`, not recomputed).

| §10 item | Where it landed |
|---|---|
| `ios/Shared/ColorTokens.swift` | as planned — primitives, semantic tokens, `PillRole`/`PillPaint`, resolver, OKLCH port |
| `Theme.swift` | `StatusPill(text:role:)`; `SoftButtonStyle`/`PrimaryButtonStyle` resolve roles; `.opacity(0.45)` deleted |
| `SleepTimeWidgetView.swift` | Start/Stop/Open by role; `widgetRenderingMode` branch; `.widgetAccentedRenderingMode(.accented)` on the moon |
| the eight §7.2 sites | all eight, plus four with the same shape (History status circle, analysis header glyph, Sounds play button, live-dot ring) |
| `scripts/verify-pill-contrast.swift` | the §11 matrix |

Four decisions taken during implementation:

1. **The literals stayed in `Theme.swift` / `WidgetTheme.swift`.** `verify-widget-bridge` gates that
   mirror by parsing `Color(red:green:blue:)` triples; moving the numbers into a hex-only file would
   have deleted what that gate reads. Instead `verify-pill-contrast` reads all three files and
   asserts every `Palette` literal exists in `Theme.swift` at the same 8-bit value — the drift is
   gated from the other side, which is what D7 is for.
2. **The Start capsule and the Open link keep their alpha.** Their backdrop is the widget's own
   fixed gradient, not the app's bloom, so the ratio is bounded rather than sampled: the resolver
   measures the composite at the lighter stop (10.17:1 / 7.65:1). Painting them opaque would have
   lightened the capsule over the dark half of the tile — measured 6 % of the tile's pixels — and
   the default tile had to stay put. Everything in the app is opaque, and that is asserted.
3. **Borders solve at 4.0:1 under Increase Contrast, not 4.5:1.** §4.4 sets 4.0 and the reference
   produces 4.10 for gold; §11's "4.5 IC" is the P3 *text* rule. The gate follows §4.4.
4. **Two chip roles, and a hairline that waits for Increase Contrast.** `.chip(.citation)` is 15 %
   (History) and `.chip(.finding)` 16 % (Insights) — the app really had two values, and a call site
   passing `0.16` is a call site choosing a fill again. `.control(.soft)` grows its 3:1 hairline only
   under Increase Contrast: §5.1 lists a border for it, §7.2 says the soft button is unchanged, and
   unchanged is the acceptance criterion.

---

## 14. Implementation status (card `t_0a54ca01`)

The follow-up to §13: the last two places that painted their own colour, plus the hardening that
makes the mistake they represent impossible rather than unlikely. Gate is still
`scripts/check.sh contrast` (`scripts/verify-pill-contrast.swift`, now 130 assertions).

| Site | Was | Is |
|---|---|---|
| `InsightsView` scrub card, nearest-sounds row | `Capsule().fill(Theme.phase(.light).opacity(0.14))`, ink inherited | `.chip(.citation(.gold))` on `PillEnvironment.field` (§7.2) |
| `InsightsView` zoom row, motion toggle | `Capsule().fill(Theme.fieldFill(scheme))`, ink inherited | `.chip(.quiet)` on `.app(...)` |
| `Theme.MoonPillBar` | `.ultraThinMaterial` + hand-mixed tint + `idleTint` labels + `Theme.accent` slot | same material, `BarSurface` tokens and solved inks (§7.4) |
| `PillResolver.paint(.open, .app(.light))` | resolved the widget's cream chrome over a card (1.03:1) | returns the surface's own ink; the three tile roles refuse anything but `.widgetNight` |

Three decisions:

1. **`.chip(.citation(.gold))` for the scrub chip, not a new `.chip(.event(...))`.** The card offered
   both. A citation *is* what that chip is — an event whose clip plays — and creating a second role
   for the same object would have meant two roles whose only difference is the card they sit on.
   What actually differed was the **surface**, which is now `PillEnvironment.field`: `Surface.field`
   is the same composite `Theme.fieldFill` paints (0.035 black / 0.07 white over the card base), so
   the resolver measures the one thing the phone shows. The 14 % was not pinned; it was the accident.
   The chip's hue is `.gold` because `Theme.phase(.light)`'s hue is the gold one — the phase palette
   only feeds the hypnogram's own drawing now.
2. **The bar keeps its material and gets a token, not a comment.** The card allowed "document why
   it is outside the spec" as an alternative. That would have left the only unmeasured text-on-a-fill
   in the app unmeasured and a comment is not a gate. `BarSurface` pins the tint, the capture values
   and the solved inks, and `tabBar` re-derives the rule — the solve target is the *worse* of the
   capture patch and `Surface.field`, so a still can never flatter the ink. The material itself is
   still not a pill and is still not painted by a `PillPaint`; that is why `capsuleAudit` carries it
   as a named exception instead of pretending it is one.
3. **The tile's chrome refuses a non-tile surface instead of resolving one.** `paint(.open, .app(…))`
   used to return 72 % cream over the card — 1.03:1 against the surface it would lie on — because the
   alpha is only meaningful over the widget's fixed gradient. `PillRole.isTileChrome` sends those
   three roles through `unfilled` off the tile, which resolves on the surface they are actually on;
   `tileChromeOffTheTile` asserts the refusal *and* that the tile still gets its exact chrome (Open
   7.65:1, Start's 10 % tint).

---

## 15. Appearance — System / Light / Dark (card `t_8e7bd8cb`)

§1 said an in-app colour setting did not exist. It now exists, and it is deliberately the smallest
possible version: one row, three values, no colour picker.

| | |
|---|---|
| Control | Settings → `Appearance` section, one menu `Picker`, between `Analysis` and `About` |
| Values | `System` (default) · `Light` · `Dark` — a raw `String` under `app.appearance` |
| Unknown / absent | resolves to `System`; nothing is written back on read |
| Application | one value applied twice: `.preferredColorScheme(…)` at the app root **and**
  `UIWindow.overrideUserInterfaceStyle` on every window of every connected scene, `.system` setting
  `.unspecified` explicitly |
| Why twice | `Theme.adaptive` and the two system-drawn sheets read the *trait collection*, not the
  SwiftUI environment; `preferredColorScheme` alone leaves the tint, the chart lantern and a sheet's
  background on the phone's appearance while the pills flip |
| Sheets | none carries its own modifier; they inherit window + environment |
| Widget / Live Activity | never reads the key. `AppAppearance` is app-target-only, so the extension
  cannot name it |
| Colour consequence | **no existing value moved.** Forcing Light paints exactly what system Light
  paints; no asset variant was added (there are no colour sets). One token *was* added, for a defect
  the switch made visible: `Theme.coralText`. The sleep timer's fading label was `.orange`
  (2.20:1 on the white card), the player's play glyph `.indigo` (2.99:1 on the dark card base);
  they are now 4.72 / 5.60:1 and 6.00 / 5.54:1. Measured against the §4 targets, not a new palette |

The gate is `scripts/check.sh appearance` (`scripts/verify-appearance.swift`, **54** assertions: the
default, the `@AppStorage` round trip, eight corrupt shapes plus a non-string and a missing key —
each left untouched, the copy, the `.unspecified / .light / .dark` mapping, the key, two source
gates (the widget target cannot name the key, and no call site re-spells it), then the three that
need more than one pass: **a relaunch** (the value is flushed and read back by a re-executed
process, twice, plus a corrupt value surviving a relaunch unrewritten), **the launch-argument
route** (`-app.appearance dark` resolves through `NSArgumentDomain`, an unknown value falls back to
System), and **the OS matrix** (`.system` follows a light *and* a dark iPhone, `.light`/`.dark` ignore
both until the user switches back). Two more assert the superseded contract stays dead:
`appearance.mode` and `-ui.appearance` appear nowhere under `ios/` — no alias, no fallback.

Its other half is `scripts/check.sh appearance-screens` (`scripts/verify-appearance-screens.swift`,
34 assertions over the fourteen views): every literal `Color(red:…)`/`.white`/`.black` in a paint
role is either guarded by a `scheme ==` test or one of **nine** written exceptions (eight
Christmas-Eve decorations and the `-ui.width` letterbox — no text, no surface, no information), and
an exception that disappears fails too. `.preferredColorScheme` and
`UIWindow.overrideUserInterfaceStyle` are each asserted to be assigned **exactly once**, in
`AppearanceScope.swift`; `Theme.adaptive` is asserted to read `trait.userInterfaceStyle`. Finally
`Theme.indigo` (6.00 / 5.54:1) and `Theme.coralText` (4.71 / 5.60:1) are re-measured from
`Theme.swift`'s own numbers against `Surface.cardBase` in `ColorTokens.swift`.

### Verified on the simulator

iPhone 17 Pro, iOS 27.2, scratch device, `simctl` only (no taps). Because the key is read from
`UserDefaults.standard`, `-app.appearance <raw>` is a launch argument, so the forced state is a
launch and not a menu. The comparison is pixel work with the status bar excluded — the clock runs
between two shots.

| Claim | Evidence |
|---|---|
| Forced Light paints what system Light paints | `-app.appearance light` on a **dark** phone differs from `system` on a **light** phone by 0.12 % of the body, all of it inside the picker's own value text (`System` → `Light`) |
| Forced Dark paints what system Dark paints | the same 0.12 %, the same region (`Dark` → `System`) |
| The rest of the app follows | `history`, session detail and `sounds` are **pixel-identical** between `dark` forced on a light phone and `system` on a dark phone; `sleep` differs by at most 2/255 over the starfield, which animates |
| The switch is live, no relaunch | one process, `-appearance.probe YES` writes Dark → Light → System through `UserDefaults.standard`: the Dark frame is pixel-identical to a forced-Dark launch, the System frame to a system-Light launch |
| **System resumes following the phone** | after that sequence the phone was flipped dark → light in the same process and the app followed both times, identically to a fresh `system` launch. This is the iOS 17 regression `AppearanceScope` exists for |
| AX3–AX5 does not truncate the row | not scrollable headlessly (the section sits below the fold, `simctl` cannot drag); measured instead — `System` at the AX5 body size is 168.7 pt against ~300 pt of row (+111 pt slack at 280 pt), so `.pickerStyle(.navigationLink)` stays unbuilt |

Captures: `design/screenshots/appearance-settings-light-402.png`,
`-dark-402.png`, `appearance-forced-light-dark-phone-402.png`, `-xxxl-402.png`.
The probe (`ios/SleepTracker/Services/AppearanceProbe.swift`) is inert without its flag.

#### Re-verified on a fresh clone, second host run (card `t_c55e2d52`)

A separate run — a bundle clone of the branch, not the tree the feature was built in — reproduced
the claims above and added the two the first run never made: a real relaunch, and a corrupt value at
launch. iPhone 17 Pro / **iOS 26.5**, `st-appearance-t_e1eb40cb`, `simctl` only, status bar excluded,
pixel diff by `scripts/diffpng.swift` (CoreGraphics; no Pillow on the host).

| Claim | Measured |
| --- | --- |
| A clean install is `System` and **writes no key** | after the first launch the container has no `com.julimuli1997.SleepTracker.plist` yet — the `@AppStorage` default is a read, not a write |
| Forced Light == system Light | 0.118 % of the body, **all of it rows 810–1010, x 134–344**: the picker's own value text (`Light` vs `System`) |
| Forced Dark == system Dark | 0.139 %, the same row plus the home indicator |
| History and Sounds follow | **0 differing pixels** in both |
| The switch is live, one process | +10 s Dark vs forced Dark 0.073 %, +18 s Light and +26 s System vs system Light 0.199 % / 0.082 % — outside the value label, every difference is the home indicator (rows 2505–2542) |
| System resumes following the phone | at +26 s the phone was flipped dark → light: 0.056 % vs system Dark, then 0.057 % vs system Light |
| **The choice survives a relaunch** | the probe writes `dark`, the app is killed at +6.5 s; `PlistBuddy -c "Print :app.appearance"` on the container reads `dark`, and the next launch with **no launch argument** paints system Dark (0.056 %, indicator only) on a light phone |
| An unreadable value is `System` | `-app.appearance sepia` == system Light (0.017 %, indicator only) |

Two traps this run hit, worth knowing before re-running it: `simctl ui <device> appearance` can
report `dark` while the phone keeps painting light (the home screen came out byte-identical) — a
device that was booted before the toggle first used needs a `shutdown`/`boot`, after which the same
two home screens differ by 88.7 %; and a plist read *before* the relaunch can still show the previous
value because cfprefsd has not flushed the file yet, even though the next launch reads the new one.

