# DESIGN — manual light/dark toggle (Settings › Appearance)

> **Status: supplementary audit — superseded as a contract.** This card
> (t_7cdb4090) was retired from the board mid-run; the live feature family is
> t_8e7bd8cb → t_e1eb40cb → t_247fd925. The canonical contract is
> **APPEARANCE-SPEC.md** (attachment on t_8e7bd8cb): `AppAppearance` enum, key
> `app.appearance`, labelsHidden **menu** Picker, `.preferredColorScheme` +
> `UIWindow.overrideUserInterfaceStyle`. Where this document disagrees
> (segmented "Mode" picker, `ThemePreference`, key `appearance.mode`,
> single-modifier propagation), **APPEARANCE-SPEC.md wins**. What remains
> authoritative here: the full literal ledger (§4b–4e, resolver-backed) and
> the two measured contrast fixes in §4a, which the canonical audit missed —
> offered to the implementer under its own §4 ("colors found during
> implementation").

Card t_7cdb4090 (audit + spec). Implementer: t_fdeb79f4. QA: t_cb131349.
Branch `design/theme-toggle-t_7cdb4090`, base `1cf16e0` (0.5.0 build 14).
Evidence: `docs/design/theme-toggle/` — `mockup.html`, `THEME-SHEET@2x.png`,
per-frame PNGs, and the reference resolver `resolve.py` → `report.txt`
(every hex and ratio in this document is computed there; re-run and
byte-compare before trusting a changed number).

**Scope line: the only new UI is one Settings row. Nothing else on any screen
changes shape, size or copy. Two off-brand system colors in the clip player are
replaced by brand tokens (bug fixes the audit surfaced); no shipped token value
moves.**

---

## 1. Audit result — the app is already dual-scheme

Sleep Tight does **not** need a color migration. Every surface already resolves
per appearance, and the app currently follows the OS because nothing overrides
the scheme:

- `ios/SleepTracker/Views/Theme.swift` — adaptive brand inks via
  `UIColor { trait in … }` (`Theme.adaptive`), scheme-parameterised surfaces
  (`surface/fieldFill/hairline/shadow(_ scheme:)`), `AppBackground`, moon.
- `ios/Shared/ColorTokens.swift` — the measured token system: `Palette`,
  `Surface`, `Ink`, `Line`, `RoleHue`, `PillResolver` → `PillPaint`. Every
  pill/chip/control takes a **role**, never a color; all of them read
  `ColorScheme` from the environment.
- Views read `@Environment(\.colorScheme)`; system semantics
  (`.primary/.secondary/.tertiary`, `Color.accentColor` under
  `.tint(Theme.indigo)`) adapt on their own.
- **No Asset Catalog color sets exist** (`Assets.xcassets` holds only the app
  icon). **No `.preferredColorScheme` and no `UIUserInterfaceStyle` anywhere**
  in the app target (verified by grep at `1cf16e0`).

Therefore a root `.preferredColorScheme(...)` is sufficient to flip the entire
app: environment-scheme readers and UIColor trait colors both follow it,
including sheets presented from the hierarchy. The work is (a) a persisted
preference, (b) one root modifier, (c) one Settings row, (d) the two literal
fixes in §4.

Out of scope, by existing design: the **widget extension and Live Activity stay
night-pinned** (`WidgetTheme` mirrors `Theme`'s dark values on purpose;
`PillEnvironment.widget` pins `.dark`; `docs/widget.md` §7 gates the mirror).
`preferredColorScheme` does not cross the process boundary. Do not touch
`ios/SleepTrackerWidget/**` or `ios/Shared/Widget*.swift`.

## 2. Theme architecture (decided)

**State type:** `enum ThemePreference: String, CaseIterable, Identifiable`
with cases `system`, `light`, `dark` (raw values exactly those strings).

```swift
// NEW FILE: ios/SleepTracker/Services/ThemePreference.swift
import SwiftUI

/// The user's appearance choice. `system` follows the OS; the other two pin
/// the whole app via one root `.preferredColorScheme`.
enum ThemePreference: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }

    var label: String {
        switch self {
        case .system: return "System"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }
}
```

**Persistence:** `@AppStorage("appearance.mode") private var appearanceMode:
ThemePreference = .system` — UserDefaults key **`appearance.mode`**, default
**System** on first launch (matches the dot-namespaced key family:
`provider.config`, `privacy.policy`, `ui.tab`). `@AppStorage` supports
String-raw-value enums directly; no ObservableObject, no ThemeManager — one
source of truth, read at the root and at the picker, both through the same key.

**Application point (exactly one):** `ContentView.body`
(`ios/SleepTracker/Views/ContentView.swift`), on the `MainTabView` chain:

```swift
MainTabView(sleepRoute: sleepRoute)
    .tint(Theme.indigo)
    .environmentObject(insightsRouter)
    .preferredColorScheme(appearanceMode.colorScheme)   // ← the one override
    .modifier(WidthProbe())
    …
```

`nil` for System restores OS-following. No per-view overrides anywhere else —
grep gate: `preferredColorScheme` occurs exactly once in `ios/`.

## 3. The control (decided)

**Where:** `SettingsView.swift`, a new **fourth section between Analysis and
About** (order: Recording / Analysis / **Appearance** / About, at every type
size). One row, one trailing value column — the Settings-menu rule.

**What:**

```swift
Section {
    Picker("Mode", selection: $appearanceMode) {
        ForEach(ThemePreference.allCases) { Text($0.label).tag($0) }
    }
    .pickerStyle(dynamicTypeSize.isAccessibilitySize ? .menu : .segmented)
} header: {
    SectionLabel(text: "Appearance")
}
.formSurface()
```

- Exact strings: header **"Appearance"** (SectionLabel uppercases it), row label
  **"Mode"**, segments **"System" / "Light" / "Dark"**. No footer text.
- `@AppStorage("appearance.mode") private var appearanceMode: ThemePreference = .system`
  declared on `SettingsView` (same key as the root — the two stay in sync live,
  no relaunch, no notification plumbing).
- **AX fallback:** at accessibility sizes the segmented style cannot hold three
  labels in a 320-pt column, so the same Picker renders `.menu` (trailing value
  + chevron). This mirrors the identity row's existing
  `isAccessibilitySize` stack pattern in the same file. Mockup frame 3.
- The native segmented control paints its own system materials; under the
  forced scheme those materials resolve to the forced appearance. **No
  hand-painted fill, no new surface token, no `Capsule()`** — the capsule audit
  (`scripts/verify-pill-contrast.swift` §13) is untouched and stays green.
- VoiceOver: the picker reads "Mode"; each segment reads its own label with the
  system-selected trait. Touch targets: segments ≥ 44 pt tall via the row's
  standard 44-pt minimum height (row padding 11 pt vertical + 31-pt control).
- Toggling is instant: `@AppStorage` writes synchronously and the root modifier
  re-evaluates in the same runloop turn.

Evidence frames (all inspected at 1× before publishing):
`light-390@2x.png` (Light while OS dark), `dark-390@2x.png` (Dark while OS
light), `ax5-320-menu@2x.png` (AX5 menu fallback), sheet `THEME-SHEET@2x.png`.

## 4. Color-token mapping — every literal in the app

Number source: `docs/design/theme-toggle/report.txt` (resolver output; hex =
painted sRGB byte of the real float literal, banker's rounding like
`RGB.hex`). "L/D" = value painted in light / dark.

### 4a. Fixes required (system colors that ignore the brand and fail contrast)

Both live in `ios/SleepTracker/Views/ClipPlayerView.swift`; both are visible in
History's player section and Insights' scrub card.

| # | Site | Today | L / D today | Problem | Replace with | L / D after | Ratio after |
|---|------|-------|-------------|---------|--------------|-------------|-------------|
| F1 | `ClipPlayerView.swift:104` play/pause glyph | `.foregroundStyle(.indigo)` (system) | `#5856D6` / `#5E5CE6` | off-brand; **2.99:1 on the dark card — fails P3 (3.0)** | `Theme.indigo` | `#5A4AE1` / `#A08CFF` | 6.00 / 5.54 ✔ |
| F2 | `ClipPlayerView.swift:50` fading-timer text | `.foregroundStyle(timer.isFading ? .orange : .primary)` | `#FF9500` / `#FF9F0A` | off-brand; **2.20:1 on the white card — fails P1 (4.5)** | `timer.isFading ? Theme.coralText : .primary` | `#CB453B` / `#F27A6D` | 4.72 / 5.60 ✔ |

**One new token** (the only palette addition this feature makes):

```swift
// Theme.swift, next to `coral`:
/// Urgency ink for small text (the fading sleep timer). `coral`'s light half
/// is 4.30:1 on the white card — below P1 — so text one step deeper: #CB453B.
/// Dark half is the same coral the app already ships (#F27A6D, 5.60:1).
static let coralText = adaptive(light: (0.796, 0.271, 0.231), dark: (0.949, 0.478, 0.427))
```

`Theme.coral` itself does **not** move — its other call sites (error captions,
live pills via the resolver) keep their shipped, gated renderings.

### 4b. Already adaptive — no change (light + dark values both assigned)

These read `scheme` (or UIColor traits) and flip automatically under the root
override. The ledger in `report.txt` ("full literal ledger") lists every float
literal with its painted hex; summary:

| File | Colors | Light | Dark |
|------|--------|-------|------|
| `Theme.swift:16–19` | `indigo / goldInk / coral / mint` (UIColor adaptive) | `#5A4AE1 / #C28B2D / #D6493E / #1D8C74` | `#A08CFF / #F2D398 / #F27A6D / #6AD8C2` |
| `Theme.swift:54–61` | `moon(_:)` gradient stops | `#FFF9E2 → #F8E0B1 → #E6BD71` | `#FFFEF9 → #FFFAEC → #F2D398` |
| `Theme.swift:87–101` | `surface / fieldFill / hairline / shadow` | white card; black @ 3.5 % field; black @ 6 % hairline; black @ 7 % shadow | white @ 5.5 % card (nominal `#242149`); white @ 7 % field; white @ 10 % hairline; black @ 45 % shadow |
| `Theme.swift:111–119` | `phase(_:)` | indigo/violet/goldInk/coral light halves + `.secondary` | dark halves + `.secondary` |
| `Theme.swift:143–159` | `AppBackground` gradient + blooms | `#FAF9FF → #F3F1FE → #ECE9FE`, violet @ 16 %, indigo @ 10 % | `#0B0D26 → #17143E → #301E63`, violet @ 34 %, indigo @ 28 % |
| `Theme.swift:360` | moon halo | `Theme.indigo` L | `Theme.violet` |
| `Theme.swift:440–453` | star chip armed/idle | surface/hairline L + goldInk L | surface/hairline D + goldInk D |
| `Theme.swift:577–603` | tab bar tint/border/idle ink (`BarSurface`) | white @ 45 % tint, black @ 5 % border, solved ink | `#181434` @ 55 % tint, violet @ 22 % border, solved ink |
| `Theme.swift:582` | bar shadow | black @ 10 % | black @ 50 % |
| `ColorTokens.swift` (all) | `Palette`-backed `Surface/Ink/Line/RoleHue`, `PillResolver`, `BarSurface` | per-scheme functions, gated by `check.sh contrast` | same |
| `HypnogramChart.swift:463–468` | scrubber ribbon gradient | `#F4F3FF → #E4E1FC` | `#0E102A → #251C5B` |
| `HypnogramChart.swift:472–474` | ribbon star tint | `Theme.indigo` L | `#FFFCF3` |
| `HypnogramChart.swift:523–526` | ribbon cloud shade | `#8F94DB` @ 0.5 | `#B8C2F5` @ 0.34 |
| `HypnogramChart.swift:341–348` | `eventColor` | `Theme.phase` L | `Theme.phase` D |
| `Starfield.swift:21–27` | star tint / cross | `Theme.indigo` L / `#C9CFF2` | `#FFFCF3` / `#DEE3FF` |
| `Starfield.swift:431–438` | MoonClouds shade / glow | `#8F94DB` / `#9994F0` | `#B8C2F5` / white |
| `HistoryView.swift:642–646` | `qualityColor` | mint/goldInk/coral L | same tokens D |
| `SeasonalKit.swift:53–56` | snow cap | white @ 28 % / 93 % | white @ 20 % / 82 % |
| `SeasonalKit.swift:116–119` | mistletoe thread | `#6B6552` | `#9A8F6E` |
| `SeasonalKit.swift:196–212` | sprig palettes `day`/`night` | leaves `#3C7A5A #2F5D46 #48856A`, rim `#C9C4B4` @ 60 % | leaves `#4C8A68 #39684F #55957A`, rim black @ 35 % |

### 4c. Fixed by design — same value in both appearances (assigned, unchanged)

| File | Color | L = D | Why fixed |
|------|-------|-------|-----------|
| `Theme.swift:10–12` | `violet / cream / gold` | `#8B6FFA / #FFFAEC / #F2D398` | brand fills on the moon/icon/gradients; their inks are solved separately |
| `Theme.swift:64–69` | `listening` gradient | `#FFECD9 → #FFC0A9 →` coral (adaptive end) | warm "live" family; halo/glyph, no text on it |
| `Theme.swift:72–75` | `goldGradient` | `#FFF6E0 → #F2D398` | armed-state fill; ink is `onGold` |
| `Theme.swift:78` | `onGold` | `#3B2A0B` | 9.56:1 on the gold stop, both schemes |
| `Theme.swift:252` | CTA hairline | white @ 18 % | decorative stroke on the brand fill (gate-excluded) |
| `RecordingView.swift:428–430` | candy-cane base + stripes | `#EF8B80` + white | Dec-24 decoration; written exception in `capsuleAudit` |
| `SeasonalKit.swift:69–84,177` | chip snow / berry glint / shadow | white @ 95/90/85 %, white, `#1C1440` @ 16 % | snow is white in both schemes; shadow decorative |
| `SeasonalKit.swift:203,211` | sprig berry | `#F6F3E9` | white berry, both palettes |
| `Starfield.swift:76,313–409` | snow flakes / cloud masks | white | flakes: seasonal; `.white` in `clipToLayer` is a **mask**, not paint |
| `RecordingView.swift:73–75` | starfield fade mask | white → clear | **mask** alpha, not paint |
| `RecordingView.swift:422` | meter track | `Color.primary.opacity(0.08)` | semantic, adapts; written capsule exception |
| `ContentView.swift:41` | `WidthProbe` letterbox | black | DEBUG `-ui.width` probe backdrop, not app UI |

### 4d. System semantics — keep (adapt under the forced scheme)

`.primary / .secondary / .tertiary` (all views), `Color.accentColor`
(`ClipPlayerView.swift:43,46`, `HistoryView.swift:707` — resolves to the root
`.tint(Theme.indigo)`, already adaptive), `.ultraThinMaterial` (tab bar, gated
by `BarSurface`), `ProgressView`, `Toggle` tint, `Form` separators.

### 4e. Widget extension — night-pinned, untouched

`WidgetTheme.swift` (mirror of Theme's dark values), `SleepTimeWidgetView`,
`SleepAccessoryWidgetView`, `SleepRecordingLiveActivity` (system materials
only). The toggle does not reach the widget process; `docs/widget.md` §7 keeps
the mirror gated. **No diff allowed here.**

## 5. Files to change, in order

| Step | File | Change |
|------|------|--------|
| 1 | **NEW** `ios/SleepTracker/Services/ThemePreference.swift` | enum from §2 |
| 2 | `ios/SleepTracker/Views/ContentView.swift` | `@AppStorage("appearance.mode")` + the one `.preferredColorScheme` (§2) |
| 3 | `ios/SleepTracker/Views/Theme.swift` | add `Theme.coralText` (§4a); nothing else moves |
| 4 | `ios/SleepTracker/Views/ClipPlayerView.swift` | F1: `.indigo` → `Theme.indigo`; F2: `.orange` → `Theme.coralText` |
| 5 | `ios/SleepTracker/Views/SettingsView.swift` | `@AppStorage` + Appearance section (§3), between Analysis and About |
| 6 | gates + build | `scripts/check.sh contrast` (and full `check.sh`) unchanged and green; `scripts/ios.sh build` on the Mac — **no Xcode on your-host**, the implementer must not claim a build from this host |

No project.yml change (new file is inside the existing `SleepTracker` source
path; XcodeGen picks it up). No asset catalog work. No widget diff.

## 6. Acceptance criteria (checkable)

1. `grep -rn "preferredColorScheme" ios/` → exactly **1** hit, in
   `ContentView.swift` (scope: branch diff).
2. `grep -rn '"appearance.mode"' ios/` → exactly **2** hits (root + Settings).
3. `grep -nE '\.foregroundStyle\(\.(orange|indigo)\)' ios/SleepTracker/Views/ClipPlayerView.swift`
   → **0** hits.
4. `git diff <base>..HEAD --name-only` touches only the five files in §5 —
   `ios/SleepTrackerWidget/**`, `ios/Shared/**`, `scripts/**` untouched.
5. `scripts/check.sh contrast` green with the same check count (no new
   capsules, no exception-table edit).
6. Behavior (QA card t_cb131349 owns the run): fresh install = System; Light
   while OS dark and Dark while OS light flip the **whole app live** including
   tab bar, sheets and the clip player; force-quit + relaunch keeps the choice;
   System + OS flip follows; AX sizes show the menu-style picker at 320 pt.
7. Contrast: fading-timer text ≥ 4.5:1 in both schemes (4.72 / 5.60 measured),
   play glyph ≥ 3.0:1 (6.00 / 5.54) — numbers from `report.txt`, not re-typed.

## 7. Decisions closed here (implementer does not re-decide)

- Key `appearance.mode`, enum `ThemePreference` (String raw values
  `system/light/dark`), default System; `@AppStorage`, no manager object.
- One root modifier in `ContentView`; nil = follow OS.
- Settings › Appearance › "Mode", segmented Picker, menu style at AX sizes;
  section order Recording / Analysis / Appearance / About; no footer copy.
- One new token `Theme.coralText` (`#CB453B` / `#F27A6D`); `Theme.coral` and
  every gated value stay byte-identical.
- Widget/Live Activity remain night-pinned; out of scope.