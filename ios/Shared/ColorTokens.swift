import Foundation
import SwiftUI

// MARK: - Measurement domain
//
// Contrast is arithmetic, so the resolver works on numbers and only turns them into a
// `Color` at the very end. That is what makes the guarantee checkable: `scripts/
// verify-pill-contrast.swift` compiles this file on macOS and asserts exactly the sRGB
// values the phone paints, instead of trusting a screenshot.
//
// Design: `docs/DESIGN-color-and-contrast.md` (t_244fae69).

/// An opaque sRGB colour, 0…1 per channel. Never carries alpha — an alpha fill is what
/// made the original bug possible (a 14 % tint of the ink over a moving backdrop).
struct RGB: Hashable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// `RGB("#1D8C74")` — the notation every measured number in the design document uses.
    /// A malformed literal is a programmer error, not a runtime condition.
    init(_ hex: String) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        precondition(s.count == 6 && s.allSatisfy(\.isHexDigit),
                     "RGB(hex:) expects six hex digits, got \(hex)")
        func channel(_ offset: Int) -> Double {
            let start = s.index(s.startIndex, offsetBy: offset)
            let end = s.index(start, offsetBy: 2)
            return Double(Int(s[start..<end], radix: 16)!) / 255
        }
        self.init(channel(0), channel(2), channel(4))
    }

    /// `nil` for a string that is not a colour — an old or corrupted snapshot must fall
    /// back to the default hue rather than fail to draw (spec §6, "invalid pillColor").
    init?(parsing hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit) else { return nil }
        self.init("#" + s)
    }

    static let white = RGB(1, 1, 1)
    static let black = RGB(0, 0, 0)

    var hex: String {
        // Round half to even, like the reference resolver in Python (`round`), so the
        // harness can compare strings and not just ratios.
        func byte(_ value: Double) -> Int {
            Int((min(1, max(0, value)) * 255).rounded(.toNearestOrEven))
        }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    private func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    /// WCAG 2.x relative luminance.
    var relativeLuminance: Double {
        0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG 2.x contrast ratio, 1.0…21.0.
    func contrast(_ other: RGB) -> Double {
        let a = relativeLuminance
        let b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `self` at `alpha` painted over an opaque `base`.
    ///
    /// This is what makes a pill's ratio deterministic: the caller composites over a
    /// *token* (the card's nominal base), never over whatever gradient happens to be
    /// behind the capsule.
    func composited(_ alpha: Double, over base: RGB) -> RGB {
        let a = min(1, max(0, alpha))
        return RGB(a * r + (1 - a) * base.r,
                   a * g + (1 - a) * base.g,
                   a * b + (1 - a) * base.b)
    }
}

// MARK: - Layer 1: primitives
//
// Fixed literals. No component reads these directly; they exist so every semantic token
// below has one place to point at, and so the palette can be compared against `Theme`.

enum Palette {
    static let night900 = RGB("#0B0D26")
    static let night800 = RGB("#17143E")
    static let night700 = RGB("#301E63")
    static let cream = RGB("#FFFAEC")
    static let gold = RGB("#F2D398")
    /// "Live" — the dark-mode coral.
    static let coral = RGB("#F27A6D")
    static let violet = RGB("#8B6FFA")
    static let indigo = RGB("#5A4AE1")
    static let mint = RGB("#1D8C74")

    // The adaptive ink halves. A single indigo fails one of the two appearances: too
    // light for white, too dark for the night. Same hue, one step per appearance.
    static let indigoInk = RGB("#A08CFF")
    static let goldInk = RGB("#C28B2D")
    static let goldInkDark = RGB("#F2D398")
    static let coralInk = RGB("#D6493E")
    static let mintInk = RGB("#6AD8C2")
    static let secondaryLight = RGB("#6E6E73")
    static let secondaryDark = RGB("#AEAEB2")

    /// The dark card's *nominal* value. The visible card stays translucent; anything
    /// that must be measured is composited over this opaque base (spec §3.2).
    static let cardDark = RGB("#242149")
    /// The dark-mode tint the floating tab bar paints over its material. Not a pill colour:
    /// the bar is chrome, and `BarSurface` is the only reader.
    static let barTintNight = RGB("#181434")
}

// MARK: - Layer 2: semantic tokens

enum Surface {
    /// Paint token for a card — unchanged, and still translucent.
    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.white
    }

    /// The opaque value a card has at its nominal position. Measurement only.
    static func cardBase(_ scheme: ColorScheme) -> RGB {
        scheme == .dark ? Palette.cardDark : .white
    }

    /// Sheets and outlined controls: white, or white @ 8.5 % over the card base.
    static func raised(_ scheme: ColorScheme) -> RGB {
        scheme == .dark ? RGB.white.composited(0.085, over: cardBase(.dark)) : .white
    }

    /// Fields and disabled controls: an unfilled state, never a faded brand fill.
    static func field(_ scheme: ColorScheme) -> RGB {
        scheme == .dark
            ? RGB.white.composited(0.07, over: cardBase(.dark))
            : RGB.black.composited(0.035, over: cardBase(.light))
    }

    /// The widget always draws the night. `night.800` is the value the widget spec
    /// measures solids and the glass fallback against.
    static let widgetNight = Palette.night800
}

enum Ink {
    static func primary(_ scheme: ColorScheme) -> RGB {
        scheme == .dark ? Palette.cream : Palette.night900
    }

    static func secondary(_ scheme: ColorScheme) -> RGB {
        scheme == .dark ? Palette.secondaryDark : Palette.secondaryLight
    }

    /// The ink a filled brand control carries: whichever of the two extreme brand inks
    /// measures better on that fill.
    static func onBrand(_ fill: RGB) -> RGB {
        Palette.cream.contrast(fill) >= Palette.night900.contrast(fill) ? Palette.cream : Palette.night900
    }
}

enum Line {
    /// Non-brand borders: 3.60:1 on the light card, 3.53:1 on the dark one.
    static func neutral(_ scheme: ColorScheme) -> RGB {
        scheme == .dark
            ? Palette.cream.composited(0.40, over: Surface.cardBase(.dark))
            : Palette.night900.composited(0.50, over: Surface.cardBase(.light))
    }
}

/// A hue named by meaning, not by value. The resolver owns which literal that is.
enum RoleHue: Equatable {
    case brand, gold, mint, coral, violet

    func rgb(_ scheme: ColorScheme) -> RGB {
        switch self {
        case .brand: return scheme == .dark ? Palette.indigoInk : Palette.indigo
        case .gold: return scheme == .dark ? Palette.goldInkDark : Palette.goldInk
        case .mint: return scheme == .dark ? Palette.mintInk : Palette.mint
        case .coral: return scheme == .dark ? Palette.coral : Palette.coralInk
        case .violet: return Palette.violet
        }
    }
}

// MARK: - Layer 3: component roles

/// The score band a verdict pill carries. `excellent` and `good` share mint on purpose;
/// `neutral` is "no score yet", `live` is a running night — same coral, different word.
enum PillBand: Equatable {
    case excellent, good, fair, low, neutral, live

    func hue(_ scheme: ColorScheme) -> RGB {
        switch self {
        case .excellent, .good: return RoleHue.mint.rgb(scheme)
        case .fair: return RoleHue.gold.rgb(scheme)
        case .low, .live: return RoleHue.coral.rgb(scheme)
        case .neutral: return Ink.secondary(scheme)
        }
    }
}

enum ChipKind: Equatable {
    /// A quiet filter chip in the brand hue.
    case neutral
    /// An event on the hypnogram whose clip plays — cited from a finding or from the
    /// scrub card — 15 % fill.
    ///
    /// One role for both sites, not one per card: the object is the same (a moment of the
    /// night you can listen to), and the hue is what the two cards differ in. What they do
    /// *not* differ in is the layer: a scrub-card chip sits on `Surface.field`, one layer
    /// below the card, so it resolves through `PillEnvironment.field` and never through a
    /// call-site alpha (it used to hard-code `gold @ 0.14` over `Theme.fieldFill`).
    case citation(RoleHue)
    /// A citation from the Insights analysis card — 16 % fill.
    ///
    /// Two roles, not one with a number: the two sites really did use two alphas, and a
    /// call site that passes `0.16` is a call site choosing a fill again.
    case finding(RoleHue)
    /// A chip in the selected state — deeper fill, re-solved ink, visible border.
    case selected(RoleHue)
    /// An unfilled chip: the unselected half of a two-state control.
    case quiet
}

enum ControlKind: Equatable {
    /// The primary call to action. 17 pt semibold = P2, so the brand gradient is allowed
    /// where its lightest stop already clears 3.0:1.
    case cta
    /// The active half of a segmented control — the chart's zoom selector and the tab
    /// bar's selected slot — a solid brand stop.
    ///
    /// Both used to draw `Theme.accent` (indigo → violet) under a label below 17 pt: the
    /// zoom at 11 pt, the tab at 9.5 pt. Cream on violet is 3.50:1 and the gradient cannot
    /// answer a target, so both flatten to the indigo end of the same gradient.
    case zoomActive
    /// A quiet brand action.
    case soft
    /// A glyph in a tinted circle (a sound category).
    case icon(RoleHue)
}

enum NoteKind: Equatable {
    /// An inline message on a tinted surface — the microphone-denied card.
    case alert
}

/// The whole vocabulary a view has. A pill receives one of these, never a colour.
enum PillRole: Equatable {
    case start
    case stop
    case open
    case verdict(PillBand)
    case chip(ChipKind)
    case control(ControlKind)
    case note(NoteKind)

    /// The three roles that exist only on the tile. Their ink is measured against the
    /// widget's *fixed* night gradient, which is what makes their alpha fills provable —
    /// and what makes them unmeasurable anywhere else (`paint` refuses them off the tile).
    var isTileChrome: Bool {
        switch self {
        case .start, .stop, .open: return true
        default: return false
        }
    }
}

enum PillRendering: Equatable {
    case full
    /// Home Screen tinted, and Lock Screen vibrant: the system supplies the hue, so no
    /// custom fill may be drawn at all (spec §4.5, WIDGET-SPEC §5).
    case accented
    case vibrant
}

enum PillSurface: Equatable {
    case card
    /// One layer down: a chip that sits on `Surface.field` rather than on the card base —
    /// the scrub card's event row, whose backdrop is `Theme.fieldFill`. The field is
    /// darker than the card in *both* appearances (light `#F6F6F6`, dark `#333156`), so a
    /// chip resolved against the card base would record a ratio the phone never paints:
    /// the same gold chip is 7.24:1 over the dark card and 5.92:1 over the dark field.
    case field
    case widgetNight

    func rgb(_ scheme: ColorScheme) -> RGB {
        switch self {
        case .card: return Surface.cardBase(scheme)
        case .field: return Surface.field(scheme)
        case .widgetNight: return Surface.widgetNight
        }
    }
}

/// Everything the resolver may read. A view builds it from the environment; the harness
/// builds it from a loop.
struct PillEnvironment {
    var scheme: ColorScheme
    var contrast: ColorSchemeContrast
    var rendering: PillRendering = .full
    var surface: PillSurface = .card
    /// The hue of an optional `Pill colour` setting. It may replace the *brand* hue only;
    /// a "low" pill must never turn purple.
    var pillTint: RGB?

    static func app(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> PillEnvironment {
        PillEnvironment(scheme: scheme, contrast: contrast, rendering: .full,
                        surface: .card, pillTint: nil)
    }

    /// A control on a field inside a card — the scrub card's chips. Same resolver, one
    /// surface lower; never a second alpha at the call site.
    static func field(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> PillEnvironment {
        PillEnvironment(scheme: scheme, contrast: contrast, rendering: .full,
                        surface: .field, pillTint: nil)
    }

    static func widget(_ rendering: PillRendering,
                       contrast: ColorSchemeContrast = .standard,
                       pillTint: RGB? = nil) -> PillEnvironment {
        PillEnvironment(scheme: .dark, contrast: contrast, rendering: rendering,
                        surface: .widgetNight, pillTint: pillTint)
    }

    var isIncreaseContrast: Bool { contrast == .increased }

    /// P1 — text below 17 pt: every pill and chip label in this app.
    var targetText: Double { isIncreaseContrast ? 7.0 : 4.5 }
    /// P2 — text at ≥17 pt semibold: the CTA label.
    var targetLargeText: Double { isIncreaseContrast ? 4.5 : 3.0 }
    /// P3 — non-text: borders, glyph-only controls.
    var targetNonText: Double { isIncreaseContrast ? 4.5 : 3.0 }
}

/// The one value a control may be painted with. Constructed only by `PillResolver`, in
/// this file: a call site cannot hand itself a fill and an ink that were never compared.
struct PillPaint {
    enum Kind: Equatable {
        case tonal      // hue @ α over the card base, ink solved on top
        case solid      // a filled brand block
        case glass      // the fallback: the fill could not carry legible ink
        case outline    // no fill at all
        case neutral    // an unfilled state (disabled, "no score yet", unselected)
        case gradient   // the brand gradient, only where its lightest stop clears P2
        case accented   // the system's own ink; no custom colour at all
    }

    let kind: Kind
    /// The paint. `.clear` when there is no fill to draw.
    let fill: Color
    let ink: Color
    let border: Color?
    let borderWidth: CGFloat
    /// Measured text-on-fill contrast. `nil` only in `.accented`, where the ink is the
    /// system's and cannot be measured here.
    let ratio: Double?
    /// The threshold that `ratio` was solved against.
    let target: Double?

    /// The numbers behind `fill` / `ink` / `border`, kept for the harness. Views must not
    /// read these — they read `fill`, `ink`, `border`.
    ///
    /// These are the **composited** values: what the pixels would be at full opacity over
    /// the control's backdrop. Where the paint itself is a tint (`fillAlpha < 1`), the
    /// colour that is drawn is `paintFill` and the colour that was measured is `fillRGB`;
    /// painting the composite at 10 % would darken it twice, which is exactly the sort of
    /// quiet arithmetic error this file exists to make impossible.
    let fillRGB: RGB?
    let inkRGB: RGB?
    let borderRGB: RGB?
    /// 1 for an opaque paint. The widget's chrome sits on a *fixed literal* gradient, so a
    /// 10 % cream tint there is a bounded ratio (10.17…14.44 against its two stops) instead
    /// of a sample of whatever is behind it. That is the one place an alpha fill is
    /// provable, and `fillRGB` records the worse of the two stops.
    let fillAlpha: Double
    let inkAlpha: Double
    let borderAlpha: Double
    /// A stroke that is decoration (the Start capsule's cream hairline), not the shape
    /// that identifies the control. Excluded from the non-text gate.
    let borderIsDecorative: Bool

    fileprivate init(kind: Kind,
                     fillRGB: RGB?,
                     inkRGB: RGB?,
                     borderRGB: RGB?,
                     borderWidth: CGFloat,
                     ratio: Double?,
                     target: Double?,
                     fillAlpha: Double = 1,
                     inkAlpha: Double = 1,
                     borderAlpha: Double = 1,
                     paintFill: RGB? = nil,
                     paintInk: RGB? = nil,
                     paintBorder: RGB? = nil,
                     borderIsDecorative: Bool = false) {
        self.kind = kind
        self.fillRGB = fillRGB
        self.inkRGB = inkRGB
        self.borderRGB = borderRGB
        self.fill = (paintFill ?? fillRGB)?.color.opacity(fillAlpha) ?? Color.clear
        self.ink = (paintInk ?? inkRGB)?.color.opacity(inkAlpha) ?? Color.primary
        self.border = (paintBorder ?? borderRGB).map { $0.color.opacity(borderAlpha) }
        self.borderWidth = borderWidth
        self.ratio = ratio
        self.target = target
        self.fillAlpha = fillAlpha
        self.inkAlpha = inkAlpha
        self.borderAlpha = borderAlpha
        self.borderIsDecorative = borderIsDecorative

        #if DEBUG
        if let ratio, let target {
            assert(ratio >= target,
                   "PillPaint \(kind) resolved \(String(format: "%.2f", ratio)):1 below its \(target):1 target")
        }
        #endif
    }

    /// The accented/vibrant paint: the system supplies both halves, so there is nothing to
    /// measure and nothing a call site could fabricate — this initialiser is only reachable
    /// from `PillResolver.accented`.
    fileprivate init(systemInk width: CGFloat) {
        self.kind = .accented
        self.fillRGB = nil
        self.inkRGB = nil
        self.borderRGB = nil
        self.fill = Color.clear
        self.ink = Color.primary
        self.border = Color.primary
        self.borderWidth = width
        self.ratio = nil
        self.target = nil
        self.fillAlpha = 1
        self.inkAlpha = 1
        self.borderAlpha = 1
        self.borderIsDecorative = false
    }
}

// MARK: - The resolver

enum PillResolver {
    /// Margin added to the target while searching, so 8-bit rounding cannot eat it. The
    /// assertion is still against the target itself.
    static let solveMargin = 0.10

    static func paint(_ role: PillRole, _ env: PillEnvironment) -> PillPaint {
        // Tinted/clear Home Screen and vibrant Lock Screen: the system supplies the hue.
        // Drawing a custom fill there is exactly the 1.00:1 collision.
        guard env.rendering == .full else { return accented(role) }

        // Start, Stop and Open are the tile's chrome: their two alpha fills are only
        // provable over the widget's *fixed* gradient. Off the tile the same arithmetic is
        // meaningless — 72 % cream over a white card is 1.03:1 against the card it lies on
        // — and nothing draws it there (WIDGET-SPEC §5). Refusing it here makes the
        // mistake impossible rather than unlikely: these three roles can only ever reach
        // a paint whose ink was solved against the surface it is actually on.
        if role.isTileChrome, env.surface != .widgetNight { return unfilled(env) }

        switch role {
        case .stop:
            let hue = env.pillTint ?? RoleHue.coral.rgb(.dark)
            return solid(hue, glassInk: Palette.cream, env)

        case .start:
            // Cream @ 10 % over the widget's *lightest* gradient stop — the worse of the
            // two, and a known literal, so this is the one alpha fill whose range is
            // bounded (10.17:1 at `night.700`, 14.44:1 at `night.900`). It stays a tint
            // rather than an opaque block because the tile's gradient is fixed: the
            // measured value is the worst case, not a sample.
            let worst = Palette.night700
            let measurement = Palette.cream.composited(0.10, over: worst)
            let borderMeasurement = Palette.cream.composited(0.22, over: measurement)
            return PillPaint(kind: .outline, fillRGB: measurement, inkRGB: Palette.cream,
                             borderRGB: borderMeasurement, borderWidth: 1,
                             ratio: Palette.cream.contrast(measurement), target: env.targetText,
                             fillAlpha: 0.10, borderAlpha: 0.22,
                             paintFill: Palette.cream, paintBorder: Palette.cream,
                             borderIsDecorative: true)

        case .open:
            // Chrome, not a control: no fill, and the ink is 72 % cream over the same
            // worst-case stop. The alpha is kept (it is what the tile has always drawn);
            // what the ratio records is the composite at the lightest stop.
            let worst = Palette.night700
            let measured = Palette.cream.composited(0.72, over: worst)
            return PillPaint(kind: .outline, fillRGB: nil, inkRGB: measured,
                             borderRGB: nil, borderWidth: 0,
                             ratio: measured.contrast(worst), target: env.targetText,
                             inkAlpha: 0.72, paintInk: Palette.cream)

        case .verdict(let band):
            if band == .neutral { return unfilled(env) }
            return tonal(hue: band.hue(env.scheme), alpha: 0.14, interactive: false, env)

        case .chip(let kind):
            switch kind {
            case .quiet:
                return unfilled(env)
            case .neutral:
                return tonal(hue: RoleHue.brand.rgb(env.scheme), alpha: 0.14, interactive: true, env)
            case .citation(let hue):
                return tonal(hue: hue.rgb(env.scheme), alpha: 0.15, interactive: true, env)
            case .finding(let hue):
                return tonal(hue: hue.rgb(env.scheme), alpha: 0.16, interactive: true, env)
            case .selected(let hue):
                return tonal(hue: hue.rgb(env.scheme), alpha: 0.22, interactive: true, env)
            }

        case .control(let kind):
            switch kind {
            case .cta:
                return cta(env)
            case .zoomActive:
                return solid(Palette.indigo, env)
            case .soft:
                // A filled button is identified by its fill and label; the hairline is an
                // Increase Contrast affordance, not a default-state edge (the soft button
                // measures 5.19:1 at rest and must keep its look).
                return tonal(hue: RoleHue.brand.rgb(env.scheme), alpha: 0.10,
                             interactive: env.isIncreaseContrast, env)
            case .icon(let hue):
                return tonal(hue: hue.rgb(env.scheme), alpha: 0.15, interactive: false, env)
            }

        case .note(.alert):
            return tonal(hue: RoleHue.coral.rgb(env.scheme), alpha: 0.12, interactive: false, env)
        }
    }

    // MARK: Shapes

    /// Tonal: an opaque fill, and the first ink that measures on it.
    ///
    /// The candidate list is `hue → hue shaded the minimum distance → the surface's own
    /// ink`. The fill is never a candidate, so the reported collision (ink == fill) has
    /// no code path that could produce it.
    private static func tonal(hue: RGB, alpha: Double, interactive: Bool,
                              _ env: PillEnvironment) -> PillPaint {
        let surface = env.surface.rgb(env.scheme)
        let target = env.targetText
        let fill = hue.composited(alpha, over: surface)
        let candidates = [
            hue,
            shade(hue, to: target + solveMargin, against: fill),
            fill.relativeLuminance > 0.18 ? Palette.night900 : Palette.cream,
        ]
        for ink in candidates {
            let ratio = ink.contrast(fill)
            if ratio >= target {
                return PillPaint(kind: .tonal, fillRGB: fill, inkRGB: ink,
                                 borderRGB: interactive ? border(hue, on: surface, env) : nil,
                                 borderWidth: interactive ? (env.isIncreaseContrast ? 1.5 : 1) : 0,
                                 ratio: ratio, target: target)
            }
        }
        let glassed = glass(hue, surface: surface, target: target, ink: nil, env)
        if let ratio = glassed.ratio, ratio >= target { return glassed }
        // §4.5, the last step, and the reason the field surface could not simply be declared
        // supported: a mid-tone surface (`#333156` in the night) with a light hue at 22 % makes
        // a fill that neither brand ink can carry — gold on the field under Increase Contrast
        // measured 6.54:1 — and a deeper tint only moves it further from both. So the fill is
        // what goes: the label takes the surface's own ink, the hue stays in the hairline.
        return outline(hue, surface: surface, target: target, env)
    }

    /// No fill, the surface's own ink, the hue kept only in the edge. Always solvable, which
    /// is what makes "every pill clears its target" a guarantee and not a sample.
    private static func outline(_ hue: RGB, surface: RGB, target: Double,
                                _ env: PillEnvironment) -> PillPaint {
        let extreme = Ink.onBrand(surface)
        let ink = extreme.contrast(surface) >= target
            ? extreme
            : shade(extreme, to: target + solveMargin, against: surface)
        return PillPaint(kind: .outline, fillRGB: nil, inkRGB: ink,
                         borderRGB: border(hue, on: surface, env),
                         borderWidth: env.isIncreaseContrast ? 1.5 : 1,
                         ratio: ink.contrast(surface), target: target)
    }

    /// A border is solved against the surface the control sits on, never against the
    /// fill: it is the control's edge, and an edge is only visible against what is behind
    /// it (spec §4.4).
    private static func border(_ hue: RGB, on surface: RGB, _ env: PillEnvironment) -> RGB {
        shade(hue, to: (env.isIncreaseContrast ? 4.0 : 3.0) + solveMargin, against: surface)
    }

    /// Solid: a filled brand block. Only the two extreme brand inks may sit on it — no
    /// hue shading, because a shaded mid-tone label on a mid-tone fill is not a button.
    private static func solid(_ hue: RGB, glassInk: RGB? = nil, target: Double? = nil,
                              _ env: PillEnvironment) -> PillPaint {
        let surface = env.surface.rgb(env.scheme)
        let bar = target ?? env.targetText
        let ink = Ink.onBrand(hue)
        let ratio = ink.contrast(hue)
        if ratio >= bar {
            // A fill that is nearly the surface has no edge; the shape needs a stroke
            // (spec §6, a custom pill colour equal to the night).
            let needsEdge = hue.contrast(surface) < 1.5
            return PillPaint(kind: .solid, fillRGB: hue, inkRGB: ink,
                             borderRGB: needsEdge ? Line.neutral(env.scheme) : nil,
                             borderWidth: needsEdge ? 1.25 : 0,
                             ratio: ratio, target: bar)
        }
        return glass(hue, surface: surface, target: bar, ink: glassInk, env)
    }

    /// The fallback: when no allowed ink can carry the fill, the fill is what goes.
    private static func glass(_ hue: RGB, surface: RGB, target: Double, ink forced: RGB?,
                              _ env: PillEnvironment) -> PillPaint {
        let fill = hue.composited(0.24, over: surface)
        let ink = forced ?? Ink.onBrand(fill)
        return PillPaint(kind: .glass, fillRGB: fill, inkRGB: ink,
                         borderRGB: border(hue, on: surface, env), borderWidth: 1,
                         ratio: ink.contrast(fill), target: target)
    }

    /// The unfilled state: fields, disabled controls, "no score yet", unselected chips.
    ///
    /// A *disabled* control keeps `Ink.secondary` at 4.5 even under Increase Contrast:
    /// WCAG 1.4.3 exempts inactive components, and a 7.0 neutral on a field is not a
    /// colour this palette has. An *enabled* one — "no score yet", the unselected half of
    /// the zoom — is a label like any other and is solved to the text target.
    private static func unfilled(_ env: PillEnvironment, disabled: Bool = false) -> PillPaint {
        let fill = Surface.field(env.scheme)
        let secondary = Ink.secondary(env.scheme)
        guard !disabled else {
            return PillPaint(kind: .neutral, fillRGB: fill, inkRGB: secondary, borderRGB: nil,
                             borderWidth: 0, ratio: secondary.contrast(fill), target: 4.5)
        }
        for ink in [secondary,
                    shade(secondary, to: env.targetText + solveMargin, against: fill),
                    Ink.primary(env.scheme)] where ink.contrast(fill) >= env.targetText {
            return PillPaint(kind: .neutral, fillRGB: fill, inkRGB: ink, borderRGB: nil,
                             borderWidth: 0, ratio: ink.contrast(fill), target: env.targetText)
        }
        return PillPaint(kind: .neutral, fillRGB: fill, inkRGB: secondary, borderRGB: nil,
                         borderWidth: 0, ratio: secondary.contrast(fill), target: env.targetText)
    }

    /// The primary call to action.
    ///
    /// Its label is 17 pt semibold = P2, which is why the gradient survives at default
    /// settings (lightest stop 3.65:1). Increase Contrast raises P2 to 4.5 and the
    /// gradient cannot answer a range, so it flattens to the indigo stop (cream 5.75:1).
    private static func cta(_ env: PillEnvironment) -> PillPaint {
        if !env.isIncreaseContrast {
            let stop = Palette.violet
            let ink = RGB.white
            return PillPaint(kind: .gradient, fillRGB: stop, inkRGB: ink, borderRGB: nil,
                             borderWidth: 0, ratio: ink.contrast(stop), target: env.targetLargeText)
        }
        return solid(Palette.indigo, target: env.targetLargeText, env)
    }

    /// Disabled: unfilled and neutral, never a faded brand fill (spec §5.3, D6).
    static func disabled(_ env: PillEnvironment) -> PillPaint { unfilled(env, disabled: true) }

    private static func accented(_ role: PillRole) -> PillPaint {
        // 1.25 pt for Start/Open, 2 pt for Stop — WIDGET-SPEC §5, and the only stroke width
        // that survives a tinted Home Screen, where the fill is gone.
        PillPaint(systemInk: role == .stop ? 2.0 : 1.25)
    }

    // MARK: Colour maths

    /// Move `hue` to the nearest OKLCH lightness that reaches `target` against `base`,
    /// keeping its hue and taking the minimum distance. Direction is away from the base:
    /// darker on a light surface, lighter on a dark one.
    static func shade(_ hue: RGB, to target: Double, against base: RGB) -> RGB {
        let searchDarker = base.relativeLuminance > 0.18
        let (l0, c0, h0) = OKLCH.from(hue)
        var low = searchDarker ? 0.0 : l0
        var high = searchDarker ? l0 : 1.0
        var best: RGB?
        for _ in 0..<50 {
            let mid = (low + high) / 2
            let candidate = OKLCH.toRGB(L: mid, C: c0, H: h0)
            if candidate.contrast(base) >= target {
                best = candidate
                if searchDarker { low = mid } else { high = mid }
            } else {
                if searchDarker { high = mid } else { low = mid }
            }
        }
        return best ?? (searchDarker ? Palette.night900 : Palette.cream)
    }
}

// MARK: - The floating tab bar
//
// The bar is the one text-on-a-fill surface in the app that is not a pill: it is chrome,
// with no state to encode, and it keeps its `.ultraThinMaterial`. A material cannot be
// *solved* the way a card can — but it can be *measured*, once, on a shipped capture, and
// then pinned. That is the difference between "outside the spec" and "checked".
//
// Measured, not modelled, on purpose: `.ultraThinMaterial` is a grey veil, so it is *darker*
// than the backdrop by day and *lighter* than it by night. A model built from `AppBackground`
// alone (background stop + our tint) predicts light #F5F3FE and night #231849 — wrong in
// exactly the direction that flatters the inks. The numbers below come from the running app:
//
//   device      iPhone 17 simulator (iOS 27.2), 1206 × 2622 px, `simctl io screenshot`
//   screen      the Sleep tab, empty state — the bar floats over `AppBackground` only, which
//               is the lightest thing that can pass under it (see `fill`)
//   geometry    capsule x 62…1140, y 2338…2496 in that capture
//   sampled     the glyph-free band y 2344…2356, 48 px wide patches, x 340…1135 (the active
//               slot's indigo pill starts at x 62, the labels sit below y 2400, so the band
//               is material only)
//   result      light  #EFEEF6 (x 360) → #ECEBF5 (x 1040)   ← worst for a dark ink
//               night  #251F3F (x 360) → #2C264A (x 1040)   ← worst for a light ink
//
// Both of the bar's shipped inks failed that fill: the light idle label was 3.76:1 and the
// night's 4.29:1 under a 9.5 pt label that needs 4.5, and the selected slot's label sat on
// `Theme.accent`'s gradient (cream 5.75:1 on the indigo stop, 3.50:1 on the violet one, so
// 2.84–3.74:1 across the real sweep). `scripts/verify-pill-contrast.swift` (`tabBar`)
// re-derives every number below, and asserts the capture values and the guard rule.

/// One resolved pair of ink-on-fill for the bar. Not a `PillPaint`: nothing may paint the
/// bar with `fill` — it draws a material, and `fill` is the value the ink was solved
/// against, not a colour anyone applies.
struct BarInk {
    /// The composite the label was solved on, at its worse end.
    let fill: RGB
    /// The ink to draw: the result of the solve, never a literal at the call site.
    let ink: RGB
    let ratio: Double
    let target: Double

    /// The ink as the view draws it. `ink` stays the measured value the harness reads.
    var color: Color { ink.color }
}

enum BarSurface {
    /// The tint we paint over the material — the bar's only colour of its own.
    ///
    /// Pinned, because the fill below was measured *with* it: changing either number
    /// invalidates the measurement, so `tabBar` asserts this spec. A tint change has to be
    /// followed by a new capture, not silently by a stale ratio.
    static func tintSpec(_ scheme: ColorScheme) -> (rgb: RGB, alpha: Double) {
        scheme == .dark ? (Palette.barTintNight, 0.55) : (RGB.white, 0.45)
    }

    static func tint(_ scheme: ColorScheme) -> Color {
        let spec = tintSpec(scheme)
        return spec.rgb.color.opacity(spec.alpha)
    }

    /// The bar's hairline: the brand's violet edge in the night, a 5 % black by day. A
    /// decoration, so it is not solved — but it is a token like everything else on the bar.
    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Palette.violet.color.opacity(0.22) : Color.black.opacity(0.05)
    }

    /// The label ink the bar shipped with, before this card. Kept as data, because the
    /// solve below and the guard rule both start from it (and the harness reports the
    /// untouched ratio as the "before").
    static func shippedInk(_ scheme: ColorScheme) -> RGB {
        scheme == .dark ? RGB("#9C92C8") : RGB("#7A729E")
    }

    /// What the capture shows at the bar's worse end: the darkest clean patch by day, the
    /// lightest by night. See the table above for device, geometry and patch coordinates.
    static func measuredWorst(_ scheme: ColorScheme) -> RGB {
        scheme == .dark ? RGB("#2C264A") : RGB("#ECEBF5")
    }

    /// What the labels are solved against: whichever of the capture and the app's own
    /// `Surface.field` leaves the shipped ink *less* room, per appearance.
    ///
    /// The capture alone is not enough. The bar floats over whatever the tab scrolls, so the
    /// composite moves with its backdrop, and a single still only pins one state of it. The
    /// field is the lightest surface this app paints behind the bar (a card is darker than
    /// the washed backdrop in the night, and `Surface.raised` is only used inside sheets,
    /// where the bar is not on screen), so taking the worse of the two covers both: on a
    /// still it is the measured patch, in the night it is the field one notch above it.
    ///
    /// The cases that move it further only move it the safe way: an opaque material (Reduce
    /// Transparency) is `#F2F2F7` by day and `#1C1C1E` by night, i.e. further from both inks.
    static func fill(_ scheme: ColorScheme) -> RGB {
        let measured = measuredWorst(scheme)
        let field = Surface.field(scheme)
        let shipped = shippedInk(scheme)
        return shipped.contrast(field) < shipped.contrast(measured) ? field : measured
    }

    /// An unselected slot's label. 9.5 pt semibold is P1, so the text target — and re-solved
    /// for Increase Contrast (7.0) like every other label in the app. The shipped tints are
    /// shaded one step where the fill does not carry them.
    static func idleInk(_ scheme: ColorScheme,
                        contrast: ColorSchemeContrast = .standard) -> BarInk {
        let fill = fill(scheme)
        let target = contrast == .increased ? 7.0 : 4.5
        let shipped = shippedInk(scheme)
        let ink = shipped.contrast(fill) >= target
            ? shipped
            : PillResolver.shade(shipped, to: target + PillResolver.solveMargin, against: fill)
        return BarInk(fill: fill, ink: ink, ratio: ink.contrast(fill), target: target)
    }
}

// MARK: - OKLCH
//
// A faithful port of `docs/design/color/spec_numbers.py`, including its gamut handling:
// the reference clamps each sRGB channel inside the transfer function, so the chroma
// walk always accepts its first sample. Porting the *behaviour* — not an improved
// version of it — is what lets the harness compare to two decimals.

enum OKLCH {
    private static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// Linear → sRGB, clamped to the display range (the reference's `l2s`).
    private static func fromLinear(_ c: Double) -> Double {
        let v = min(1, max(0, c))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    static func from(_ color: RGB) -> (L: Double, C: Double, H: Double) {
        let r = toLinear(color.r), g = toLinear(color.g), b = toLinear(color.b)
        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
        func cubeRoot(_ v: Double) -> Double { v < 0 ? -pow(-v, 1.0 / 3) : pow(v, 1.0 / 3) }
        let lc = cubeRoot(l), mc = cubeRoot(m), sc = cubeRoot(s)
        let L = 0.2104542553 * lc + 0.7936177850 * mc - 0.0040720468 * sc
        let a = 1.9779984951 * lc - 2.4285922050 * mc + 0.4505937099 * sc
        let bb = 0.0259040371 * lc + 0.7827717662 * mc - 0.8086757660 * sc
        return (L, (a * a + bb * bb).squareRoot(), atan2(bb, a) * 180 / .pi)
    }

    static func toRGB(L: Double, C: Double, H: Double) -> RGB {
        let radians = H * .pi / 180
        let a = C * cos(radians)
        let b = C * sin(radians)
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        return RGB(fromLinear(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                   fromLinear(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                   fromLinear(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}
