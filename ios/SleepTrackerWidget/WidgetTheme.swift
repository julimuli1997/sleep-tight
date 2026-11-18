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
    /// The app's dark-mode coral ink — the one hue that means "live".
    static let coral = Color(red: 0.949, green: 0.478, blue: 0.427)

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

    /// `Theme.goldGradient` — an armed night, the third of the app's three moon fills
    /// (`MoonButton` switches between exactly these). Without it the small tile renders an
    /// armed night identically to an idle one.
    static var goldGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 1.0, green: 0.965, blue: 0.878), gold],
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
