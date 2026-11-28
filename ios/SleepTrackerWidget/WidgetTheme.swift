import SwiftUI

/// The app's palette, reduced to the five things a widget needs.
///
/// **A mirror, on purpose.** `Views/Theme.swift` reads `SleepPhase`, `Season` and
/// `Starfield`, none of which belong in an extension; pulling it in would drag the
/// whole view layer across the process boundary to draw one crescent. The numbers are
/// copied, so the only real risk is drift — `docs/widget.md` §7 makes that a gate:
/// these literals must equal `Theme`'s, checked by grep, not by memory.
enum WidgetTheme {
    static let violet = Color(red: 0.545, green: 0.435, blue: 0.980)   // #8B6FFA
    static let cream = Color(red: 1.000, green: 0.980, blue: 0.925)
    static let gold = Color(red: 0.949, green: 0.827, blue: 0.596)
    /// Doc-only token: the pre-merge stop pill's ink. No shipped view reads it; the tile
    /// paints through `PillResolver`. Kept because `docs/widget-frame.md` names it when
    /// describing the retired composition.
    static let nightInk = Color(red: 0.043, green: 0.051, blue: 0.149)
    /// The app's dark-mode coral ink — the one hue that means "live".
    static let coral = Color(red: 0.949, green: 0.478, blue: 0.427)

    // Paint and accessory type sizes that are not frame geometry: they scale with the
    // content, not with the tile.
    static let moonHaloOpacity: Double = 0.45
    static let moonHaloRadiusRatio: CGFloat = 0.18
    static let moonHaloOffsetY: CGFloat = 4
    static let liveDot: CGFloat = 6
    /// The medium tile's two ink levels. `secondary` is the measured 4.5:1 floor on the
    /// fixed night gradient; Increase Contrast raises it to 0.88.
    static let primaryInkOpacity: Double = 0.92
    static let secondaryInkOpacity: Double = 0.72
    static let secondaryInkOpacityIncreased: Double = 0.88
    /// The score ring: a cream track under the band-coloured arc, plus a soft glow that
    /// is omitted under Increase Contrast and the tinted `.accented` rendering. The
    /// stroke width is geometry (`WidgetFrame`) — this file owns only the paint.
    static let scoreTrackOpacity: Double = 0.14
    static let scoreTrackOpacityIncreased: Double = 0.25
    static let scoreGlowOpacity: Double = 0.18
    static let scoreGlowSize: CGFloat = 96
    /// The one place the track is painted. Under `.accented` the caller asks for the
    /// system ink at a reduced opacity so the arc still reads as a proportion.
    static func scoreTrackColor(increased: Bool) -> Color {
        cream.opacity(increased ? scoreTrackOpacityIncreased : scoreTrackOpacity)
    }
    /// Differentiate Without Colour draws a ring on the live dot: 1 pt normally, 2 pt
    /// under Increase Contrast.
    static let liveDotRingWidth: CGFloat = 1
    static let liveDotRingWidthIncreased: CGFloat = 2
    /// The accessory's recording dot is deliberately smaller than the Home Screen's
    /// `liveDot`; naming it keeps the literal out of the accessory view.
    static let accessoryRecordingDot: CGFloat = 5
    static let accessoryGlyphSize: CGFloat = 22
    static let accessoryCircularValueHeight: CGFloat = 20
    static let accessoryTimerSize: CGFloat = 13
    static let accessoryArmedTimeSize: CGFloat = 14

    /// One band vocabulary for the score ring, the verdict word and its glow. The map is
    /// deliberate: `PillBand` already owns the palette hue, so the widget cannot invent a
    /// second score colour.
    static func scoreBand(_ band: SleepScore.Band) -> Color {
        let pillBand: PillBand
        switch band {
        case .excellent: pillBand = .excellent
        case .good: pillBand = .good
        case .fair: pillBand = .fair
        case .low: pillBand = .low
        }
        return pillBand.hue(.dark).color
    }

    /// `Theme.moon(_:)`, dark branch. A widget sits on the night gradient in both
    /// appearances (see `NightBackground`), so only the dark stops are ever drawn.
    static var moonGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 1.0, green: 0.996, blue: 0.976), cream, gold],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// `Theme.listening` — the same light, warmed up.
    static var listeningGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 1.0, green: 0.925, blue: 0.851),
                     Color(red: 1.0, green: 0.753, blue: 0.663),
                     coral],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }


    /// The app's night, with the same two blooms, minus the starfield: a widget cannot
    /// animate, and a still sky is the honest still version of a moving one.
    struct NightBackground: View {
        var body: some View {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.043, green: 0.051, blue: 0.149),
                             Color(red: 0.090, green: 0.078, blue: 0.243),
                             Color(red: 0.188, green: 0.118, blue: 0.388)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                RadialGradient(
                    colors: [violet.opacity(0.34), .clear],
                    center: UnitPoint(x: 0.12, y: 0.02),
                    startRadius: 8, endRadius: 260
                )
                RadialGradient(
                    // `Theme.indigo`'s **dark** branch (0.627, 0.549, 1.000) at the app's
                    // 0.28 — the widget only ever draws the night, so the light branch of
                    // that adaptive token would be a different, muddier bloom. A widget has
                    // no trait variations to switch between: it is night or nothing.
                    colors: [Color(red: 0.627, green: 0.549, blue: 1.000).opacity(0.28), .clear],
                    center: UnitPoint(x: 0.92, y: 0.92),
                    startRadius: 8, endRadius: 240
                )
            }
        }
    }
}
