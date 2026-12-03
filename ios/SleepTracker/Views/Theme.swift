import SwiftUI

/// Design tokens for Sleep Tight.
///
/// The palette comes straight from the app icon: an indigo-to-violet night, a
/// cream-to-gold moon, and a warm coral for "live". Everything here is adaptive
/// — the brand gradient never sits on a surface it cannot be read against.
enum Theme {
    // Brand fills (fixed: they sit on the moon, the icon and the gradient)
    static let violet = Color(red: 0.545, green: 0.435, blue: 0.980)   // #8B6FFA
    static let cream  = Color(red: 1.000, green: 0.980, blue: 0.925)
    static let gold   = Color(red: 0.949, green: 0.827, blue: 0.596)

    /// One adaptive ink: the light half and the dark half, stored once so the
    /// trait-backed constant and the scheme-aware resolver cannot drift apart.
    private typealias InkPair = (light: (Double, Double, Double), dark: (Double, Double, Double))

    // Accents are used as ink, so they adapt: darker on white, lighter on night.
    // A single indigo fails one of the two — it disappears in dark mode.
    private static let indigoPair: InkPair = (light: (0.353, 0.290, 0.882), dark: (0.627, 0.549, 1.000))
    private static let goldInkPair: InkPair = (light: (0.760, 0.545, 0.176), dark: (0.949, 0.827, 0.596))
    private static let coralPair: InkPair = (light: (0.839, 0.286, 0.243), dark: (0.949, 0.478, 0.427))
    private static let coralTextPair: InkPair = (light: (0.796, 0.271, 0.231), dark: (0.949, 0.478, 0.427))
    private static let mintPair: InkPair = (light: (0.114, 0.549, 0.455), dark: (0.416, 0.847, 0.760))

    static let indigo = adaptive(light: indigoPair.light, dark: indigoPair.dark)
    static let goldInk = adaptive(light: goldInkPair.light, dark: goldInkPair.dark)
    static let coral = adaptive(light: coralPair.light, dark: coralPair.dark)
    /// Coral as **text on a card** — the live timer's fading countdown.
    ///
    /// One step deeper than `coral` in light mode, on purpose: `coral`'s light half is
    /// #D6493E, 4.30:1 on the white card, under the 4.5:1 an 11-pt label needs. `.orange`
    /// (what that label used to be) is 2.20:1 there — a system colour the app never
    /// measured. #CB453B is 4.72:1 on white and #F27A6D is 5.60:1 on the dark card base
    /// (#242149). `coral` itself does not move: it is a fill and a phase hue, and the pill
    /// matrix in `scripts/verify-pill-contrast.swift` is gated on it.
    static let coralText = adaptive(light: coralTextPair.light, dark: coralTextPair.dark)
    static let mint  = adaptive(light: mintPair.light, dark: mintPair.dark)
    /// Success text. The light half is #007861: 4.9:1 on the white card and
    /// distinct from `mint`, which is tuned for fills rather than small text.
    static let mintText = adaptive(light: (0.000, 0.471, 0.380), dark: mintPair.dark)

    /// The UIKit-backed half of an adaptive ink, kept for the pixels where the window is
    /// the correct authority.
    ///
    /// The dynamic `UIColor` follows `trait.userInterfaceStyle`, i.e. the window's
    /// `overrideUserInterfaceStyle`. That is right for a **non-text** pixel that the
    /// system paints or that must match the system's own chrome: a tint the platform
    /// resolves, a gradient stop, a bloom, a shadow. Those should follow the window the
    /// system is drawing, not the environment one view happens to read.
    ///
    /// **Do not choose text ink with this.** Text must agree with the surface behind it,
    /// and every surface resolves from `@Environment(\.colorScheme)` (`surface(_:)`,
    /// `fieldFill(_:)`, `CardStyle`). `AppearanceScope` applies `.preferredColorScheme`
    /// and `overrideUserInterfaceStyle` as separate steps, so the trait and the
    /// environment can disagree for a frame — white text on a light card. Text resolves
    /// through `ink(_:_:)` with the scheme read at the call site. These constants stay
    /// byte-identical to that resolver once trait and environment agree, which is why
    /// they can remain for the sites that have not migrated yet.
    private static func adaptive(light: (Double, Double, Double),
                                 dark: (Double, Double, Double)) -> Color {
        Color(UIColor { trait in
            let c = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    // MARK: - Ink resolution

    /// The adaptive inks, named as roles so a call site asks for meaning and not a hex.
    enum Ink {
        case indigo
        case goldInk
        case coral
        case coralText
        case mint
    }

    /// Resolves ink from the **same** `ColorScheme` as the surface behind it.
    ///
    /// Surfaces (`surface(_:)`, `fieldFill(_:)`, `hairline(_:)`, `shadow(_:)`),
    /// `AppBackground`, `CardStyle` and the resolver all read `@Environment(\.colorScheme)`.
    /// The `adaptive(light:dark:)` constants read the window trait instead. Read the
    /// scheme at the call site and pass it here, so ink and surface can never disagree
    /// for the frame in which a forced appearance lands:
    ///
    /// ```swift
    /// @Environment(\.colorScheme) private var scheme
    /// Text("Night window").foregroundStyle(Theme.ink(.goldInk, scheme))
    /// ```
    ///
    /// The halves are the same triples as the constants above. Once the trait and the
    /// environment agree — every steady state — the two paths render the identical colour.
    static func ink(_ ink: Ink, _ scheme: ColorScheme) -> Color {
        switch ink {
        case .indigo: return inkColor(indigoPair, scheme)
        case .goldInk: return inkColor(goldInkPair, scheme)
        case .coral: return inkColor(coralPair, scheme)
        case .coralText: return inkColor(coralTextPair, scheme)
        case .mint: return inkColor(mintPair, scheme)
        }
    }

    private static func inkColor(_ pair: InkPair, _ scheme: ColorScheme) -> Color {
        let c = scheme == .dark ? pair.dark : pair.light
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    // Radii, one per role. Before this the surfaces used nine hardcoded numbers (10, 11,
    // 12, 15, 16, 17, 18, 19, 20) for three jobs, so the same "card" was 18 on a History
    // row and 20 on a Sound card for no reason anyone could point at. A token that only
    // one call site reads (`radius` was used by `card()` alone) is not a token, it is a
    // private constant with public spelling. The pill bar's slot and the armed badge
    // keep their own numbers: they are chrome drawn inside a 44-pt slot, not surfaces.
    /// A card: `card()`.
    static let radius: CGFloat = 24
    /// A block inside a card — rows, secondary buttons, sheet sections.
    static let innerRadius: CGFloat = 18
    /// A small tile or chip.
    static let tileRadius: CGFloat = 12

    static var accent: LinearGradient {
        LinearGradient(colors: [indigo, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The crescent's fill. Adaptive, like every other surface token: a fixed
    /// cream→gold loses its lower horn in light mode, where the crescent sits inside
    /// the violet bloom on a `#F9F8FF` wash and cream is barely a shade off the
    /// background. The light stops are one step deeper for the same reason the ink
    /// accents are — the moon is the Sleep tab's only control, so it has to hold an edge
    /// at every brightness. (A stroked outline was tried and dropped: an SF Symbol's
    /// outline sits inside the fill, so it drew a band along the rim instead of a
    /// contour, and the gradient alone reads better.)
    static func moon(_ scheme: ColorScheme) -> LinearGradient {
        let stops: [Color] = scheme == .dark
            ? [Color(red: 1.0, green: 0.996, blue: 0.976), cream, gold]
            : [Color(red: 1.000, green: 0.976, blue: 0.886),
               Color(red: 0.973, green: 0.878, blue: 0.694),
               Color(red: 0.902, green: 0.741, blue: 0.443)]
        return LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The moon while it is listening: the same light, warmed up.
    static var listening: LinearGradient {
        LinearGradient(colors: [Color(red: 1.0, green: 0.925, blue: 0.851),
                                Color(red: 1.0, green: 0.753, blue: 0.663),
                                coral],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// "Tonight is booked": the star chip's fill, and the moon's warm family.
    static var goldGradient: LinearGradient {
        LinearGradient(colors: [Color(red: 1.0, green: 0.965, blue: 0.878), gold],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Ink that stays readable on the gold gradient.
    static let onGold = Color(red: 0.231, green: 0.165, blue: 0.043)

    /// Mint → gold → coral, so the meter keeps its "quiet/loud" meaning without
    /// dropping a traffic light into a night sky.
    static var level: LinearGradient {
        LinearGradient(colors: [mint, gold, coral], startPoint: .leading, endPoint: .trailing)
    }

    // Adaptive surfaces
    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.white
    }

    static func fieldFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.035)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    /// Editable-field outline. Kept at ≥3:1 against `fieldFill` in both schemes:
    /// the hairline alone is a surface separator, not a control boundary.
    static func fieldBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.42) : Color.black.opacity(0.45)
    }

    static func shadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.07)
    }

    // MARK: - Sleep phases

    /// Phase hues come from the existing palette: deep = indigo, REM = violet,
    /// light = gold, awake = coral.
    ///
    /// Colour is the *second* encoding. On the hypnogram a phase is identified by its
    /// band on the axis (and its label), so a reader with colour blindness loses
    /// nothing but ornament.
    static func phase(_ phase: SleepPhase) -> Color {
        switch phase {
        case .deep: return indigo
        case .rem: return violet
        case .light: return goldInk
        case .awake: return coral
        case .unknown: return Color.secondary
        }
    }
}

extension PillRole {
    /// The app's score band as a resolver role. The word still comes from `SleepScore`;
    /// only the colour is a role, and the resolver owns both halves of it.
    static func score(_ band: SleepScore.Band) -> PillRole {
        switch band {
        case .excellent: return .verdict(.excellent)
        case .good: return .verdict(.good)
        case .fair: return .verdict(.fair)
        case .low: return .verdict(.low)
        }
    }
}

// MARK: - Background

/// Full-bleed night (or a lavender wash in light mode) with two soft blooms.
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.043, green: 0.051, blue: 0.149),
                       Color(red: 0.090, green: 0.078, blue: 0.243),
                       Color(red: 0.188, green: 0.118, blue: 0.388)]
                    : [Color(red: 0.980, green: 0.976, blue: 1.000),
                       Color(red: 0.953, green: 0.945, blue: 0.996),
                       Color(red: 0.925, green: 0.914, blue: 0.996)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(colors: [Theme.violet.opacity(scheme == .dark ? 0.34 : 0.16), .clear],
                           center: UnitPoint(x: 0.12, y: 0.02),
                           startRadius: 8, endRadius: 430)
            RadialGradient(colors: [Theme.indigo.opacity(scheme == .dark ? 0.28 : 0.10), .clear],
                           center: UnitPoint(x: 0.92, y: 0.92),
                           startRadius: 8, endRadius: 390)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Card

private struct CardStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(Theme.surface(scheme))
                    .shadow(color: Theme.shadow(scheme), radius: 20, y: 10)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(Theme.hairline(scheme), lineWidth: 1)
            }
    }
}

extension View {
    func card(padding: CGFloat = 20) -> some View { modifier(CardStyle(padding: padding)) }
}

// MARK: - Row surface for Form / List

/// Puts the brand surface under every row of a `Form` or `List`.
///
/// The grouped list style fills its rows with `secondarySystemGroupedBackground`:
/// opaque, adaptive to the *system*, and in dark mode a near-black `#1C1C1E` block
/// sitting on the violet gradient. `.scrollContentBackground(.hidden)` only hides the
/// page fill, never the rows — so Settings, AI Model, What gets sent, a session's
/// detail, a sound's detail and the Night window each read as a different app than the
/// four screens that use `Theme.card()`. This is the one-line convergence: the same
/// translucent `Theme.surface` that `card()` fills with, on every row.
///
/// Applied to a `Section` it lands on every row inside it; there is no per-section
/// background API, and a row background is the only hook that also covers the
/// disclosure indicator (which otherwise floats outside a card drawn in the row's
/// label — see `SessionRowView`).
///
/// The separator is left to the system: it is a hairline in the same adaptive family,
/// and hiding it merges consecutive rows into one undifferentiated block.
///
/// **Apply it to a `Section`, not to the `Form`.** A list-row modifier is collected from
/// the row's own subtree; set on the `Form` it is silently ignored (measured: the rows
/// stayed `#1C1C1E` and the screenshot looked unchanged). The page's own fill still needs
/// `.scrollContentBackground(.hidden)` on the `Form`/`List`.
private struct FormSurfaceStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.listRowBackground(Theme.surface(scheme))
    }
}

extension View {
    func formSurface() -> some View { modifier(FormSurfaceStyle()) }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        // One resolver call for both halves. The label is 17 pt semibold = P2, which is why
        // the gradient is allowed at rest (3.65:1 at its lightest stop) and flattens to the
        // indigo stop under Increase Contrast (cream 5.75:1). Disabled is *unfilled*:
        // `.opacity(0.45)` over a brand fill measured 1.75–2.11:1 and was the one control in
        // the app that could not be read (spec §5.3).
        let env = PillEnvironment.app(scheme, contrast: contrast)
        let paint = isEnabled ? PillResolver.paint(.control(.cta), env) : PillResolver.disabled(env)
        return configuration.label
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .foregroundStyle(paint.ink)
            .background {
                RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                    .fill(paint.kind == .gradient ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(paint.fill))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(isEnabled ? 0.18 : 0), lineWidth: 1)
            }
            .shadow(color: isEnabled ? Theme.indigo.opacity(configuration.isPressed ? 0.18 : 0.32) : .clear,
                    radius: configuration.isPressed ? 8 : 18, y: configuration.isPressed ? 4 : 9)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(Motion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// Quiet secondary action that still belongs to the same family.
struct SoftButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        // 5.19:1 at rest, unchanged. The pressed state scales rather than deepening the
        // fill: an alpha shift is the mechanism that produced the original collision, and
        // the spec's state table keeps "pressed" colour-neutral.
        let env = PillEnvironment.app(scheme, contrast: contrast)
        let paint = isEnabled
            ? PillResolver.paint(.control(.soft), env)
            : PillResolver.disabled(env)
        return configuration.label
            .font(.system(.subheadline, design: .rounded).weight(.medium))
            .foregroundStyle(paint.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .background { Capsule().fill(paint.fill) }
            .overlay {
                if let border = paint.border {
                    Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(Motion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

// MARK: - Status pill

/// A status text on a capsule. It takes a **role**, never a colour: `PillResolver` returns
/// the fill, the ink and the border together, so the two can never be the same colour
/// (`docs/DESIGN-color-and-contrast.md`, D1/D4).
struct StatusPill: View {
    let text: String
    let role: PillRole
    /// Tabular figures for pills that carry a number, so a changing score does not
    /// shift the capsule's width digit by digit. Off by default: every existing pill
    /// (History rows) is text-only and must not change.
    var monospacedDigits: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Padding grows at accessibility sizes so the capsule keeps a margin around the
    /// label; the *colour* target never moves with size (spec §5.4: P1 does not become P2
    /// by growing). 4 pt is the shipped value at every default size.
    private var verticalPadding: CGFloat { dynamicTypeSize > .xxLarge ? 6 : 4 }

    var body: some View {
        let paint = PillResolver.paint(role, .app(scheme, contrast: contrast))
        return content
            .padding(.horizontal, 9)
            .padding(.vertical, verticalPadding)
            .background {
                if paint.fillRGB != nil { Capsule().fill(paint.fill) }
            }
            .overlay {
                if let border = paint.border {
                    Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                }
            }
            .foregroundStyle(paint.ink)
    }

    @ViewBuilder
    private var content: some View {
        if monospacedDigits {
            Text(text)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        } else {
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

// MARK: - Moon button

/// The record control *is* the moon: tapping the crescent starts the night,
/// tapping it again stops. While listening it warms up, breathes, and answers
/// the microphone level.
struct MoonButton: View {
    let isRecording: Bool
    let level: CGFloat
    let action: () -> Void

    @State private var breathe = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fill: AnyShapeStyle {
        isRecording ? AnyShapeStyle(Theme.listening) : AnyShapeStyle(Theme.moon(scheme))
    }

    private var halo: Color {
        isRecording ? Theme.coral : (scheme == .dark ? Theme.violet : Theme.indigo)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [halo.opacity(0.38), halo.opacity(0.12), halo.opacity(0)],
                                         center: .center, startRadius: 8, endRadius: 168))
                    .frame(width: 336, height: 336)
                    // Reduce Motion never changes the resting look: it only stops the
                    // repeat, parking at the loop's midpoint (1.01) instead of a frame.
                    .scaleEffect(reduceMotion && isRecording ? 1.01 : (breathe ? 1.05 : 0.97))
                    .opacity(isRecording ? 1.0 : 0.85)

                Image(systemName: "moon.fill")
                    .font(.system(size: 172))
                    .foregroundStyle(fill)
                    .shadow(color: halo.opacity(0.45), radius: 28, y: 8)
                    // Data-driven: Reduce Motion freezes the answer at scale 1 instead of
                    // moving continuously at the metering rate.
                    .scaleEffect(1 + 0.045 * (reduceMotion ? 0 : level))
                    .offset(x: -4, y: -2)

                // December 24th: a sprig dangles from the horn thread and all.
                if Season.isChristmasEve {
                    MistleToeSprig()
                        .frame(width: 44, height: 64)
                        .offset(x: -39, y: -44)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 310, height: 300)
            .contentShape(Circle())
        }
        .buttonStyle(PressableMoonStyle())
        .accessibilityLabel(isRecording ? "Stop recording" : "Start recording")
        .accessibilityHint(isRecording ? "Stops this sleep session" : "Starts listening for the night")
        .onAppear { syncBreath() }
        .onChange(of: isRecording) { _, _ in syncBreath() }
        .onChange(of: reduceMotion) { _, _ in syncBreath() }
        .onDisappear {
            // The loop is state-driven: parking the flag cancels the repeat instead of
            // leaving an offscreen animation running for the whole session.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { breathe = false }
        }
    }

    /// The breath runs only while recording, and only when Reduce Motion is off.
    ///
    /// Called from appear and from both setting changes, so the loop starts, stops and
    /// restarts with the state instead of running for the screen's whole lifetime.
    private func syncBreath() {
        if isRecording && !reduceMotion {
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                breathe = true
            }
        } else {
            // A disabled transaction parks the flag immediately, which is what stops
            // the repeat instead of letting it finish on its own time.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { breathe = false }
        }
    }
}

private struct PressableMoonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(Motion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

// MARK: - Section label

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Tab bar

/// The star chip in the toolbar: opens the Night window sheet.
///
/// Unarmed it is a quiet chip that belongs to the same surface family as the
/// cards. Armed it fills with the moon's gold and glows, because that is the
/// state the user has to be able to read at a glance from across the room.
/// (The pill bar carries the same state as its badge.)
struct NightWindowButton: View {
    let isArmed: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(isArmed ? AnyShapeStyle(Theme.goldGradient) : AnyShapeStyle(Theme.surface(scheme)))

                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .strokeBorder(isArmed ? Theme.gold.opacity(0.85) : Theme.hairline(scheme),
                                  lineWidth: 1)

                // The bounce is a symbol effect, so it does not pass through the
                // `.animation(…)` modifier below and would ignore Reduce Motion. Render the
                // plain glyph in that branch; the star/fill swap still carries the armed state.
                if reduceMotion {
                    Image(systemName: isArmed ? "star.fill" : "star")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isArmed ? Theme.onGold : Theme.ink(.goldInk, scheme))
                } else {
                    Image(systemName: isArmed ? "star.fill" : "star")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isArmed ? Theme.onGold : Theme.ink(.goldInk, scheme))
                        .symbolEffect(.bounce, value: isArmed)
                }
            }
            .frame(width: 34, height: 34)
            .shadow(color: isArmed ? Theme.gold.opacity(0.45) : Theme.shadow(scheme),
                    radius: isArmed ? 10 : 4, y: 2)
            .overlay(alignment: .top) {
                if Season.isChristmasEve { ChipSnow() }
            }
            // 34 pt visual, 44 pt touch target — the glass capsule used to pad it.
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.animation(.emphasize, reduceMotion: reduceMotion), value: isArmed)
        .accessibilityLabel(isArmed ? "Night window, armed" : "Night window")
        .accessibilityHint("Choose when recording starts tonight")
    }
}

extension AppTab {
    var pillTitle: String {
        switch self {
        case .sleep: return "Sleep"
        case .history: return "History"
        case .sounds: return "Sounds"
        case .settings: return "Settings"
        }
    }

    func pillIcon(active: Bool) -> String {
        switch self {
        case .sleep: return active ? "moon.fill" : "moon"
        case .history: return "clock.arrow.circlepath"
        case .sounds: return "ear.and.waveform"
        case .settings: return active ? "gearshape.fill" : "gearshape"
        }
    }
}

private let pillTabs: [AppTab] = [.sleep, .history, .sounds, .settings]

/// The pill bar's measured height.
///
/// The bottom inset used to be the literal `64`, and the bar is 54 pt at rest plus 8 pt
/// of its own padding — so every scrolling screen ended 14 pt short of clearing it, which
/// is exactly the clipped line in the AX5/xS screenshots. A literal is the wrong shape for
/// this: the labels are 11 pt inside a fixed 44 pt slot frame, so the bar does not grow
/// with type today, but any later change to that frame or its padding would invalidate a
/// literal again, silently, at the one size nobody screenshots.
struct MoonPillBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// How much room the floating pill bar needs at the bottom of a scrolling screen.
///
/// `safeAreaInset` on the `TabView` covers `List` and `Form`, but a `ScrollView` inside it
/// does not reliably get the extra room — the Insights page ended 14 pt under the bar with
/// the old literal `64`, and still ended under it at 320 pt / AX5 once the inset was
/// measured. So the number is also published as an environment value, and each scrolling
/// screen that owns its own `ScrollView` pads its content with it.
private struct BarClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 78
}

extension EnvironmentValues {
    var barClearance: CGFloat {
        get { self[BarClearanceKey.self] }
        set { self[BarClearanceKey.self] = newValue }
    }
}

/// The night's own tab bar — replacement of the stock Liquid Glass pill.
///
/// Still TabView underneath (`.toolbar(.hidden, for: .tabBar)`), so every tab
/// keeps its state and InsightsRouter still reaches History. The active slot
/// slides between the four tabs; when a night
/// is armed a small gold star appears on the pill, and while a keyboard is up the
/// whole bar slides out of the way, exactly like the system bar did.
struct MoonPillBar: View {
    @Binding var selection: AppTab
    var isArmed: Bool

    @Namespace private var highlight
    @State private var keyboardVisible = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topTrailing) {
            capsule

            if isArmed {
                armedBadge
                    .transition(.opacity)
            }
        }
        // Same disappearance the system bar has: a focused text field wins.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // Reduce Motion: the bar only fades, it does not travel the 120 pt.
        .offset(y: reduceMotion ? 0 : (keyboardVisible ? 120 : 0))
        .opacity(keyboardVisible ? 0 : 1)
        // A faded bar must not stay in the touch or VoiceOver trees, especially in the
        // Reduce Motion branch where it never leaves its slot. The hidden flag comes after
        // `.accessibilityElement` so it lands on the container, not on a child.
        .allowsHitTesting(reduceMotion ? !keyboardVisible : true)
        .animation(reduceMotion
                   ? Motion.animation(.swap, reduceMotion: true)
                   : .spring(response: 0.35, dampingFraction: 0.85),
                   value: keyboardVisible)
        // The armed badge is the one thing that enters and leaves this bar, so it is
        // the reveal band: opacity only, 0.22 s, and a 0.12 s fade under Reduce Motion.
        .animation(Motion.animation(.reveal, reduceMotion: reduceMotion), value: isArmed)
        // InsightsRouter also sets the selection; every change slides, however it comes.
        .animation(Motion.animation(.emphasize, reduceMotion: reduceMotion), value: selection)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityHidden(reduceMotion && keyboardVisible)
    }

    /// The bar is chrome, not a pill: it keeps its material and has no state to encode. Its
    /// two label inks are still measured — against a composite of that material sampled from
    /// a capture and then guarded by the field surface (`BarSurface.fill`), because a
    /// material cannot be solved but it can be measured. The tint and the hairline are ours;
    /// neither is a literal here.
    private var capsule: some View {
        HStack(spacing: 4) {
            ForEach(pillTabs, id: \.self) { slot($0) }
        }
        .padding(5)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay { Capsule().fill(BarSurface.tint(scheme)) }
        }
        .overlay {
            Capsule().strokeBorder(BarSurface.border(scheme), lineWidth: 1)
        }
        .shadow(color: scheme == .dark ? Color.black.opacity(0.5) : Color.black.opacity(0.10),
                radius: scheme == .dark ? 24 : 18, y: 12)
        // Measured on the capsule, not on the enclosing `ZStack`: the armed star is
        // offset upwards and would otherwise inflate a height it does not occupy. Its
        // 8 pt are added separately by `ContentView`.
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: MoonPillBarHeightKey.self, value: proxy.size.height)
            }
        }
    }

    private func slot(_ tab: AppTab) -> some View {
        let isActive = selection == tab
        // The selected slot is the same filled brand block the chart's zoom uses: the
        // gradient's violet stop is 3.50:1 under this 11 pt label, short of the 4.5:1 body
        // target, and a gradient cannot answer one, so the slot paints the role's solid
        // indigo end (cream 5.75:1,
        // and the resolver's own glass fallback under Increase Contrast).
        let active = PillResolver.paint(.control(.zoomActive), .app(scheme, contrast: contrast))
        // The idle slice: measured material, solved ink (4.60:1 on both appearances, 7.10
        // under Increase Contrast). The shipped tint was 3.76:1 by day and 4.31:1 by night.
        let idle = BarSurface.idleInk(scheme, contrast: contrast)
        return Button {
            withAnimation(Motion.animation(.emphasize, reduceMotion: reduceMotion)) { selection = tab }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.pillIcon(active: isActive))
                    .font(.system(size: 17, weight: .medium))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                Text(tab.pillTitle)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .tracking(0.3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .foregroundStyle(isActive ? active.ink : idle.color)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .fill(active.fill)
                        .shadow(color: Theme.indigo.opacity(0.45), radius: 10, y: 5)
                        .matchedGeometryEffect(id: "activeSlot", in: highlight)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.pillTitle)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    /// The armed state lives on the bar: this is the first thing you glance at
    /// before putting the phone down.
    private var armedBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Theme.goldGradient)
            Image(systemName: "star.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.onGold)
        }
        .frame(width: 22, height: 22)
        .shadow(color: Theme.gold.opacity(0.5), radius: 8, y: 2)
        .offset(x: 5, y: -6)
    }
}

// MARK: - Control rows

/// One label on the leading side, one control on the trailing side.
///
/// The app has 70 control sites, 57 of them written inline, and they disagreed on where
/// the control went, how tall the row was, and what happened to the label when the control
/// grew. This is the one row. A hand-built `Text` + `Spacer` + variable-width `Picker`
/// wraps onto two lines on a long vendor label; here the label yields instead.
///
/// ```swift
/// ControlRow("Night window") {
///     Toggle("", isOn: $isArmed).labelsHidden()
/// }
/// ```
///
/// Single line by default: the label is `lineLimit(1)` with tail truncation, the gap is
/// `Space.s`, and the control keeps its ideal width through `layoutPriority`, so a long
/// control value truncates inside the control rather than pushing the label down a line.
/// At `.isAccessibilitySize` the label stacks above the control and is allowed to wrap:
/// two columns leave a label a few characters wide at 310% type, and a truncated label is
/// not a label. Every row is at least 44 pt tall (HIG: Layout, Accessibility).
///
/// The row paints nothing and sets no `.tint`: the screen's tint stays the accent source.
struct ControlRow<Control: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let label: Text
    private let control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.init(label: Text(title), control: control)
    }

    init(label: Text, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xs) {
                    label
                        .font(TypeScale.body.font)
                    control
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 0) {
                    label
                        .font(TypeScale.body.font)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: Space.s)
                    control
                        .layoutPriority(1)
                }
            }
        }
        .frame(minHeight: 44)
    }
}

/// The canonical menu-picker row: appearance, provider, and any picker whose value is the
/// thing worth reading.
///
/// A menu picker shows its current value as the control's own content, so it belongs on
/// the trailing side of a `ControlRow` and never in a hand-built `HStack`. The width floor
/// keeps the value stable between choices; a longer vendor label truncates inside the
/// picker instead of wrapping the row.
///
/// ```swift
/// MenuPickerRow("Appearance", selection: $appearance,
///               accessibilityHint: "Sets the app's theme") {
///     ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
/// }
/// ```
///
/// No `.tint` here: the screen sets the accent once.
struct MenuPickerRow<SelectionValue: Hashable, Options: View>: View {
    /// Wide enough for the shipped values ("System", "Dark", "Anthropic Claude") at the
    /// default size. It is a floor, not a cap: a longer value truncates in the control.
    private static var valueWidth: CGFloat { 132 }

    private let title: String
    @Binding private var selection: SelectionValue
    private let options: Options
    private let customAccessibilityLabel: String?
    private let customAccessibilityHint: String?

    init(_ title: String,
         selection: Binding<SelectionValue>,
         accessibilityLabel: String? = nil,
         accessibilityHint: String? = nil,
         @ViewBuilder options: () -> Options) {
        self.title = title
        self._selection = selection
        self.options = options()
        self.customAccessibilityLabel = accessibilityLabel
        self.customAccessibilityHint = accessibilityHint
    }

    var body: some View {
        ControlRow(title) {
            Picker(title, selection: $selection) {
                options
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(minWidth: Self.valueWidth, alignment: .trailing)
            .contentShape(Rectangle())
            .frame(minHeight: 44)
            .accessibilityLabel(customAccessibilityLabel ?? title)
            .accessibilityHint(customAccessibilityHint ?? "")
        }
    }
}
