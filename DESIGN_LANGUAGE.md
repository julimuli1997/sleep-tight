# Sleep Tight — design language

**Calm.** The interface lowers the room's volume: muted surfaces, small contrast steps, no element competing for attention.
**Nocturnal.** It belongs to the dark. Dark mode sets the palette; light mode is a complete, measured translation.
**Soft.** Edges are rounded, shadows are wide, motion settles instead of snapping, and nothing pulses for decoration.
**Restful.** The screen asks for one action and then gets out of the way; status is readable at arm's length without being loud.

**Traceability rule.** Every rule below maps back to one of those four adjectives. A rule that maps to none is deleted, not negotiated. When two rules conflict, the one closer to the user's sleep wins.

Apple's Human Interface Guidelines are cited by section name. Wording is paraphrased; no quotation marks imply an exact quote.

## 1. Feel

| Adjective | What it means in a decision | What is off-brand |
| --- | --- | --- |
| Calm | One primary action per screen; secondary actions recede. | Multiple filled buttons, red alerts used as decoration, badges that compete with the moon. |
| Nocturnal | Dark is the reference rendering. Light is derived and checked, not the source. | Pure black backgrounds, pure white cards, blue-grey system chrome left unstyled. |
| Soft | Continuous corners, low-alpha surfaces, wide soft shadows. | Sharp rectangles, hard 1 px black borders, neon accents, high-frequency animation. |
| Restful | Motion confirms a state change and stops. | Confetti, parallax, marquees, auto-advancing carousels, looping ambient motion added for flavour. |

Brand moments are the moon, the armed star, the live coral dot, and a sound category's tinted glyph. Everything else is quiet. (HIG: Color, Motion.)

## 2. Color

**Rule:** views receive a semantic role, never a raw hex value. A fill and its ink are resolved together. No call site chooses both halves independently. (HIG: Color.)

### Sources of truth

| Layer | File and line | Owns |
| --- | --- | --- |
| Paint API | `ios/SleepTracker/Views/Theme.swift:8` (`enum Theme`) | Adaptive accents, surfaces, gradients, phase mapping. Views read this. |
| Measurement primitive | `ios/Shared/ColorTokens.swift:15` (`RGB`) | Opaque sRGB, luminance, contrast, compositing. |
| Primitives | `ios/Shared/ColorTokens.swift:98` (`Palette`) | Fixed literals. No component reads these directly. |
| Surfaces | `ios/Shared/ColorTokens.swift:130` (`Surface`) | `card`, `cardBase`, `raised`, `field`, `widgetNight`. |
| Ink | `ios/Shared/ColorTokens.swift:158` (`Ink`) | `primary`, `secondary`, `onBrand(fill)`. |
| Lines | `ios/Shared/ColorTokens.swift:174` (`Line`) | `neutral` borders. |
| Hue by meaning | `ios/Shared/ColorTokens.swift:184` (`RoleHue`) | `brand`, `gold`, `mint`, `coral`, `violet`. |
| Score / live band | `ios/Shared/ColorTokens.swift:202` (`PillBand`) | `excellent`, `good`, `fair`, `low`, `neutral`, `live`. |
| Component vocabulary | `ios/Shared/ColorTokens.swift:261` (`PillRole`) | The only colour input a pill may receive. |
| Widget mirror | `ios/SleepTrackerWidget/WidgetTheme.swift:10` | The five values a widget needs. Literals must equal `Theme`; `docs/widget.md` §7 gates the mirror. |

### Semantic roles

| Role | Use | Never |
| --- | --- | --- |
| `background` | Full-bleed `AppBackground`. | Painted on a card or row. |
| `surface.card` | Cards and rows. | Used as text ink. |
| `surface.raised` | Sheets and outlined controls. | Used as a page background. |
| `surface.field` | Fields, disabled controls, unfilled chips. | Used as a brand fill. |
| `ink.primary` | Body and headings. | Used as a fill except through the resolver. |
| `ink.secondary` | Captions, metadata, inactive labels. | Used for a status that must be read first. |
| `ink.onBrand(fill)` | Label on a filled brand block. | Chosen by a view. |
| `line.neutral` | Control and card edges. | Decorative divider only. |
| `role.brand` / `gold` / `mint` / `coral` / `violet` | Meaning-bearing accents. | Reused as decoration. |
| `phase.deep` / `.rem` / `.light` / `.awake` | Sleep phases only. | Reused for a non-phase card. |

### Dark-first, light supported

Dark mode is the reference: translucent white surfaces, cream ink, violet and indigo blooms. Light mode must pass the same contrast floor against its own surfaces, not against the dark base. `Theme` already adapts ink accents one step per appearance; do not flatten an adaptive token to a single literal to make one screen look right. (HIG: Color, Accessibility.)

### Ink resolves with its surface

Surfaces read `@Environment(\.colorScheme)`; ink must read the same source. `Theme.ink(.goldInk, scheme)` resolves a text colour from that scheme, so a forced appearance cannot paint dark ink over a light card while `.preferredColorScheme` and the window's `overrideUserInterfaceStyle` are one step apart. The UIKit-backed constants (`Theme.indigo`, `.goldInk`, `.coral`, `.coralText`, `.mint`) stay for non-text pixels — tints, gradient stops, blooms, shadows — where the window trait is the authority. (HIG: Color.)

### Contrast floor

| Content | Minimum | Measured against |
| --- | --- | --- |
| Body and label text below 17 pt | 4.5:1 | The actual surface behind the text, composited. |
| Text at 17 pt semibold or larger | 3.0:1 | The actual surface behind the text. |
| Icons, borders, glyph-only controls | 3.0:1 | The surface the control sits on. |
| Increase Contrast | 7.0:1 text / 4.5:1 non-text | Same surfaces. |

`PillEnvironment` owns those targets (`ColorTokens.swift:340-345`). A ratio recorded against a nominal card base is not proof for a control on a field; resolve through the matching `PillSurface`.

### Phase colours are meaning-locked

`Theme.swift:120-130` maps deep to indigo, REM to violet, light to gold ink, awake to coral, unknown to secondary. These four are a data encoding, not a palette. They may not be reused as a button fill, a card tint, or a decorative gradient. Colour is always the second encoding: the phase label and its band position carry the meaning. (HIG: Color, Accessibility.)

## 3. Typography

System rounded, formal scale. Keep `.system(design: .rounded)`; no new font families. The sizes and tracking below are the SF Pro text styles; only the design axis changes. (HIG: Typography.)

| SF style | Size / leading | Weight | Tracking |
| --- | --- | --- | --- |
| Large Title | 34 / 41 | Regular | +0.4 |
| Title 1 | 28 / 34 | Regular | +0.38 |
| Title 2 | 22 / 28 | Regular | -0.26 |
| Title 3 | 20 / 25 | Regular | -0.45 |
| Headline | 17 / 22 | Semibold | -0.43 |
| Body | 17 / 22 | Regular | -0.43 |
| Callout | 16 / 21 | Regular | -0.31 |
| Subheadline | 15 / 20 | Regular | -0.23 |
| Footnote | 13 / 18 | Regular | -0.08 |
| Caption 1 | 12 / 16 | Regular | 0 |
| Caption 2 | 11 / 13 | Regular | +0.06 |

### App subset

| Token | SF basis | Size / leading | Weight | Tracking | Dynamic Type style |
| --- | --- | --- | --- | --- | --- |
| `display` | Large Title | 34 / 41 | Regular | +0.4 | `.largeTitle` |
| `dataTitle` | Title 1 | 28 / 34 | Regular | +0.38 | `.title1` |
| `section` | Headline | 17 / 22 | Semibold | -0.43 | `.headline` |
| `body` | Body | 17 / 22 | Regular | -0.43 | `.body` |
| `caption` | Caption 1 | 12 / 16 | Regular | 0 | `.caption1` |

`TypeScale` in `Views/DesignTokens.swift` is the contract. It exposes the base size, weight, tracking, and a `font` that scales through `UIFontMetrics` for the named text style. A view that uses `TypeScale` gets Dynamic Type; a hard-coded `.system(size:)` does not.

### Numerals

Timers, durations, percentages, scores, and any number that changes in place use tabular figures (`.monospacedDigit()`). A changing digit must not resize its container. (HIG: Typography.)

### Minimum and scaling

11 pt is the readable floor; no shipped text goes below it. Dynamic Type must reach 200% without truncating status text. Status text wraps; it does not shrink to fit. `minimumScaleFactor` on a status label is a failure, not a fix. (HIG: Typography, Accessibility.)

**Current drift:** `RecordingView.swift:371` uses a 38 pt timer; the scale's data title is 28. `Theme.swift:674` uses a 9.5 pt tab label; `HypnogramChart.swift:224` uses 9 pt. These are below the floor and are migration items, not precedents.

## 4. Layout and shape

4 pt grid: **4, 8, 12, 16, 24, 32**. Every padding, gap, and inset resolves to one of these, or to a documented chrome exception. (HIG: Layout.)

| Token | Value | Typical use |
| --- | --- | --- |
| `Space.xs` | 4 | Icon-to-label gap, tight stack. |
| `Space.s` | 8 | Inside a chip, between related rows. |
| `Space.m` | 12 | Card inner gap, grid gutter. |
| `Space.l` | 16 | Screen edge, section gap. |
| `Space.xl` | 24 | Card padding, major block gap. |
| `Space.xxl` | 32 | Empty-state breathing room, hero separation. |

### Radii — shipped values

| Name | Value | Source | Use | Token |
| --- | --- | --- | --- | --- |
| badge | 7 | `Theme.swift:699` | Armed badge only. | `Radius.badge` |
| small | 12 | `Theme.swift:49` (`tileRadius`) | Tiles, chips, small controls. | `Radius.small` |
| medium | 18 | `Theme.swift:47` (`innerRadius`) | Rows, secondary buttons, sheet sections. | `Radius.medium` |
| large | 19 | `Theme.swift:682` | Active tab slot only. | `Radius.large` |
| card | 24 | `Theme.swift:45` (`radius`) | Cards and the surfaces built from `card()`. | `Radius.card` |

The five proposed 8/12/16/22/28 values are not the shipped values. Adopting them would change every existing surface, so this document records the five real values. A sixth radius is not allowed. Sheets use the system presentation; a sheet that needs an inset surface uses `Radius.card`.

### Elevation

| Level | Shadow | May float |
| --- | --- | --- |
| flat | none | Rows, fields, inline blocks, chart marks. |
| card | blur 20, y 10 | Cards and any surface that is a distinct object on the background. |
| floating | blur 24, y 12 (18 in light) | The tab bar, the now-playing bar, and modal chrome. |

Only these three levels exist. A view may not invent a fourth shadow. Shadows convey object separation, not emphasis; use colour or scale for state. (HIG: Layout, Color.)

### Hit targets and edges

44 × 44 pt minimum for every control, including icon-only controls. A 24 pt glyph may sit inside a 44 pt target. (HIG: Layout, Accessibility.)

Screen edge padding is `Space.l` (16) on new screens; existing screens use 18 or 20 and migrate deliberately. Content that scrolls under the floating pill bar must consume `barClearance`; do not hard-code 64 or 120. Respect safe areas for the status bar, home indicator, and keyboard. A sheet's content starts at `Space.l`, not at the sheet's rounded edge.

`Form` and `List` rows keep the system separator, row height, and swipe actions. A custom row background is allowed through `formSurface()`; a custom separator is not. (HIG: Lists and tables.)

### Controls

Label-and-control rows use `ControlRow`; menu pickers use `MenuPickerRow` on top of it. Both live in `Views/Theme.swift` and read only `Space`, `TypeScale`, and the 44 pt floor. One line by default: the label truncates at its tail and the control keeps its width. At accessibility sizes the label stacks above the control and wraps. Neither component tints anything; the screen's `.tint` stays the accent source. (HIG: Layout, Controls.)

The provider menu is limited to the four known presets; a legacy saved setup stays selectable but is not offered again.

## 5. Iconography

SF Symbols only. No custom icon fonts, no bitmap glyphs, no emoji as icons. (HIG: SF Symbols.)

**Weight:** match the adjacent label. Regular with body text; medium or semibold with a semibold label or a selected state. A heavier glyph next to light text reads as a different control.

**Size:** 13 for caption/inline, 16 for body/label, 20 for a control or toolbar, 24 for a card-level glyph. The moon is the one illustration-scale symbol and is not part of this scale.

**Colour:** monochrome by default. Brand moments are the moon gradient, the armed star on gold, the live coral dot, and a category glyph in its resolved tint. No other multi-colour symbol.

### Symbols in use

| Role | Symbols |
| --- | --- |
| Navigation | `moon`, `moon.fill`, `moon.zzz`, `moon.stars.fill`, `clock.arrow.circlepath`, `ear.and.waveform`, `gearshape`, `gearshape.fill`, `chart.xyaxis.line` |
| Recording and transport | `mic.fill`, `mic.slash.fill`, `stop.fill`, `play.fill`, `pause.fill`, `play.circle.fill`, `pause.circle.fill`, `gobackward.10`, `goforward.10`, `waveform`, `waveform.slash`, `waveform.path`, `waveform.path.badge.minus`, `waveform.path.ecg` |
| Sound | `speaker.fill`, `speaker.wave.2`, `speaker.wave.2.fill`, `speaker.wave.3.fill`, `speaker.slash`, `cloud.rain.fill`, `drop.fill`, `water.waves`, `wind` |
| Status | `checkmark`, `checkmark.circle`, `checkmark.circle.fill`, `xmark`, `xmark.circle`, `xmark.circle.fill`, `exclamationmark.circle`, `exclamationmark.triangle`, `exclamationmark.triangle.fill`, `questionmark.circle`, `info.circle` |
| Objects and actions | `star`, `star.fill`, `star.slash`, `heart.fill`, `bell.slash`, `sunrise.fill`, `arrow.clockwise`, `arrow.triangle.2.circlepath`, `arrow.up.forward.app`, `chevron.left`, `chevron.right`, `plus.circle.fill`, `bubble.left`, `text.bubble`, `sparkles`, `lock.slash`, `doc.text.magnifyingglass`, `person.crop.circle.badge.questionmark` |

**One meaning per symbol.** `star.fill` means armed. `heart.fill` means favourite. `checkmark` means selected; `checkmark.circle.fill` means analysis complete. `moon.fill` is reserved for the Sleep tab and its record control, which are the same object at two levels; it may not gain a third use. (HIG: SF Symbols.)

## 6. Motion

Bands are named by intent, not by animation value. An unknown band resolves to no animation; it never falls through to a live one. The API is `MotionBand` (`press`, `swap`, `reveal`, `emphasize`) and `Motion.animation(_:reduceMotion:)` in `Views/Motion.swift`. (HIG: Motion.)

| Band | Animation | May animate | Reduce Motion |
| --- | --- | --- | --- |
| `press` | Spring, response 0.26 s, damping 0.92 | The pressed control's scale, 1 → 0.985. | `nil` |
| `swap` | Ease-in-out, 0.18 s | Content replacement inside the same card, opacity only. | 0.12 s opacity |
| `reveal` | Ease-out, 0.22 s | A state entering or leaving, opacity only. | 0.12 s opacity |
| `emphasize` | Spring, response 0.30 s, damping 0.95 | Selection highlight and armed-state emphasis. | `nil` |

### Rules

1. Motion encodes a state change that has already happened. It is not decoration.
2. At most two animated elements per screen at once.
3. Translation is at most 4 pt. Scale band for press and navigation feedback is 0.985–1.0. Data-driven level response and the recording halo are exempt and capped at 1.045 / 1.05, and are disabled under Reduce Motion.
4. Springs use damping 0.90–1.0. A visible overshoot is a bug.
5. System transitions are untouchable: sheet presentation, navigation push/pop, `List` insert/delete, `Toggle`, `ProgressView`, pull-to-refresh.
6. A state change under Reduce Motion still happens; only its transition disappears.

### Forbidden

Parallax or gyro tilt; confetti; marquees or auto-advancing content; new ambient loops; staggered form or row slide-ins; animated scrub cursors. (HIG: Motion.)

### Sanctioned loops

Only three: `Starfield`, `NightRibbon` drift, and the recording-only moon breathe. The moon breathe runs only while `isRecording` and stops when Reduce Motion is on. The other loops stop with their state.

**Existing exceptions:** `LiveDot` (1.1 s blink), the Christmas candy stripe (1.1 s), and the mistletoe sway (3.8 s) are existing loops outside this list. No new loops may be added; these are not precedents.

## 7. Feedback and haptics

Haptics confirm a user-initiated state change. They never decorate an automatic one. The set is closed; a fourth moment needs a design decision. (HIG: Playing haptics, Feedback.)

| Moment | API | Status |
| --- | --- | --- |
| Moon tap | `UIImpactFeedbackGenerator(style: .soft)` | Wired, `RecordingView.swift:797`. |
| Analysis complete | `UINotificationFeedbackGenerator().notificationOccurred(.success)` | Wired, `RecordingView.swift:778`. |
| Armed toggle | Light impact or selection feedback | Approved; not yet wired. |

Two of the three are wired today: the moon tap and the analysis-complete success. The armed toggle is approved but not wired.

Status feedback appears next to the element it describes. A failed save belongs beside the field, not in a banner at the top of the screen. VoiceOver announcements are already used at `RecordingView.swift:781` and `HistoryView.swift:120`; a message that cannot be read in place gets an announcement, once. No sound is used for UI feedback. (HIG: Feedback, Accessibility.)

## 8. Voice

Microcopy is part of the calm surface. Rules:

1. Sentence case, second person, active voice.
2. No exclamation marks. No emoji in system copy.
3. Name the state, not the feeling: "Recording stopped", not "You're all set!".
4. Every number carries a unit and a space: "12 seconds", "4.5 hours", "39 percent".
5. No jargon: "low signal", not "SNR degraded"; "request", not "payload on the wire" in user-facing copy.
6. Never blame the user: "No key saved", not "You forgot the key".
7. Empty states say what will happen next, not just that something is absent.
8. A destructive or failed action says what survived.

Privacy/voice: two destinations, never one sentence for both — the model provider
receives text only, while a manual **Transcribe** on one clip sends that clip's audio
to the separate speech address in AI settings. Never say "audio never leaves the phone".

| Bad (real string) | Good | Rule |
| --- | --- | --- |
| "This is the exact JSON the backend puts on the wire. Fields that were absent were turned off." (`PrivacyView.swift:118`) | "This is exactly what leaves this iPhone. Fields that were absent were turned off." | Jargon. |
| "\(event.durationSeconds)s" (`HistoryView.swift:737`) | "\(event.durationSeconds) seconds" | Number with a written unit. |
| "Can't sync" (`WidgetCopy.swift:251`) | "Open Sleep Tight to reconnect" (`WidgetCopy.swift:270`) | No blame; says what to do. |
| "Nothing" (`AISettingsView.swift:151`) | "Nothing was sent. This is exactly what would go to the model with your current settings." (`HistoryView.swift:538`) | Complete state, not a fragment. |
| "No events detected" (`HistoryView.swift:501`) | "No events tonight. The recording is still saved." | Says what happened and what survived. |
| "Not configured" (`SettingsView.swift:104`) | "No key saved. Add one to analyze a night." | Names the next action. |
| "dBFS" (`RecordingView.swift:373`) | "Loudness" | No meter jargon. |
| "Transcribing, measuring, asking the model…" (`RecordingView.swift:575`) | "Analyzing this night — this can take a minute." | Plain language, honest duration. |

(HIG: Writing.)

## 9. Accessibility non-negotiables

- Dynamic Type reaches 200% without truncating status text. Text wraps; it does not shrink.
- Reduce Motion is honoured by every band: `nil` or 0.12 s opacity, never a live movement.
- Contrast meets 4.5:1 body and 3.0:1 large text/icons against the real surface.
- Every target is at least 44 × 44 pt.
- Every icon-only button has an `accessibilityLabel`; a decorative icon is hidden.
- No meaning is carried by colour alone: phases have labels, scores have words, armed state has a star and a badge.
- VoiceOver order matches visual order. A card is one element when its parts are not separately actionable.
- Increase Contrast and Differentiate Without Colour are supported through tokens, not per-view overrides.

(HIG: Accessibility.)

## 10. Enforcement

**Token files.** `Views/DesignTokens.swift` owns `TypeScale`, `Space`, `Radius`, `Elevation`. `Views/Theme.swift` owns paint and phase mapping. `Shared/ColorTokens.swift` owns colour roles and measurement. `Views/Motion.swift` owns the motion bands. No view declares a raw hex, a font size, a corner radius, or a spacing literal outside these files, except chart canvas geometry and the widget mirror.

**Review checklist.** Answer yes to all:

1. Does every colour come from `Theme`, a `PillRole`, or `ColorTokens`?
2. Is every font a `TypeScale` case, or a system text style with `.rounded`?
3. Does every spacing and radius resolve to `Space` or `Radius`?
4. Is every target at least 44 × 44 pt?
5. Does the screen honour Reduce Motion through `Motion.animation`?
6. Does status text still fit at 200% Dynamic Type?
7. Is every icon-only control labelled, and every decorative icon hidden?
8. Is meaning available without colour?
9. Is there at most one primary action, and at most two animated elements?
10. Are all new strings sentence case, unit-bearing, blame-free, and free of jargon?

### Migration backlog

| Priority | File | What to change |
| --- | --- | --- |
| P1 | `SettingsView.swift:5` | Identity block uses 10/14/3/24/52 pt literals and list insets 4/20/10. Move to `Space`, `Radius`, and `TypeScale`; introduce one screen-edge token instead of 20. |
| P1 | `AISettingsView.swift:9` | Ad-hoc `.footnote`/`.callout` and 4 pt gaps. Adopt `TypeScale.caption`/`.body` and `Space.xs`; no new spacing literals. |
| P1 | `PrivacyView.swift:6` | Footnote and callout copy, 6/12 pt spacings, and `padding()` defaults. Adopt `TypeScale` and `Space`; keep the measured alert styling. |
| P2 | `ScheduleSheet.swift:8` | Custom subheadline weight and default Form spacing. Adopt `TypeScale.section`/`.body`; tokenise the sheet's block gaps. |
| P2 | `SoundsView.swift:319` | `SoundDetailSheet` uses default Form padding and mixed caption weights. Adopt `TypeScale`, `Space`, and one card radius. |
| P1 | inline padding literals | 14, 18, 20, 22, 9, 6, 5, 3 recur across `Views/`. Replace with `Space`; keep only documented chrome exceptions. |
| P1 | no shared type tokens | Every view picks its own `.font`. Route all text through `TypeScale`; the system styles remain the fallback. |
| P2 | raw paint in views | `SeasonalKit.swift`, `HypnogramChart.swift`, `Starfield.swift`, and `RecordingView.swift` still build `Color(red:…)` literals. Move illustration and chart hues into `Theme` or a named illustration role before adding a new one. |

## 11. Changelog

| Date | Change |
| --- | --- |
| 2026-11-29 | Initial design language: feel, colour, type, layout, icons, motion, feedback, voice, accessibility, enforcement. |
| 2026-11-29 | Added the shared control row (`ControlRow`, `MenuPickerRow`) and the rule that ink resolves from the same `colorScheme` as its surface. |
