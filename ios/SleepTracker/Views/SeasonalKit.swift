import SwiftUI

/// One night a year, the app dresses up.
///
/// Everything seasonal lives here; the screens only ever ask `Season.isDecember24`.
enum Season {
    /// December 24th, local clock, midnight to midnight. `-christmas` in DEBUG
    /// forces the look, so the dress can be screenshotted and tuned in November.
    static var isChristmasEve: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-christmas") { return true }
        #endif
        let parts = Calendar.current.dateComponents([.month, .day], from: Date())
        return parts.month == 12 && parts.day == 24
    }

    /// Christmas Eve is dark-night territory: true keeps the moon, false lets it.
    static var isWarm: Bool { true }
}

// MARK: - Snow on the top bar

/// The drift as mocked: a soft crest across the top with uneven humps, drawn
/// from the mock's own control points so the app and the design agree.
struct SnowDrift: Shape {
    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x / 229 * rect.width, y: y / 13.5 * rect.height)
        }
        var p = Path()
        p.move(to: pt(0, 0))
        p.addLine(to: pt(229, 0))
        p.addLine(to: pt(229, 5))
        p.addCurve(to: pt(196, 10.5), control1: pt(218, 8), control2: pt(208, 11))
        p.addCurve(to: pt(160, 12), control1: pt(182, 10), control2: pt(174, 13))
        p.addCurve(to: pt(126, 12), control1: pt(148, 11), control2: pt(140, 13.5))
        p.addCurve(to: pt(90, 12), control1: pt(112, 10.5), control2: pt(104, 13))
        p.addCurve(to: pt(54, 12), control1: pt(76, 11), control2: pt(68, 13.5))
        p.addCurve(to: pt(16, 11), control1: pt(40, 10.5), control2: pt(30, 13))
        p.addCurve(to: pt(0, 9), control1: pt(8, 10), control2: pt(4, 10.5))
        p.closeSubpath()
        return p
    }
}

/// Two-layer crest: a soft under-shadow, then the snow. Sits on the top edge.
struct SnowCap: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            SnowDrift()
                .fill(Color.white.opacity(scheme == .dark ? 0.20 : 0.28))
                .offset(y: 3.5)
            SnowDrift()
                .fill(Color.white.opacity(scheme == .dark ? 0.82 : 0.93))
        }
        .frame(height: 14)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A pinch of snow on the star chip's top edge.
struct ChipSnow: View {
    var body: some View {
        Ellipse()
            .fill(Color.white.opacity(0.95))
            .frame(width: 12.5, height: 3.6)
            .overlay(alignment: .leading) {
                Ellipse()
                    .fill(Color.white.opacity(0.9))
                    .frame(width: 5.2, height: 1.9)
                    .offset(x: -5.5, y: -2)
            }
            .overlay(alignment: .trailing) {
                Ellipse()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 3.4, height: 1.6)
                    .offset(x: 3.5, y: -2)
            }
            .offset(y: -1.3)
            .shadow(color: Color(red: 0.11, green: 0.08, blue: 0.25).opacity(0.16), radius: 1.2, y: 0.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Mistletoe

/// A sprig hung from the moon's horn: thread, four strap leaves, white berries.
///
/// The thread's top sits at (22, 0) of the frame — that point is pinned to the
/// horn, and the sway rotates around it like a hanging decoration, not a flag.
struct MistleToeSprig: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var sway = false

    var body: some View {
        thread
            .overlay(alignment: .top) { sprig }
        // The rotation anchor is the thread's top: the sprig dangles, it does not
        // fan out from its own belly.
            .rotationEffect(.degrees(swayAngle), anchor: UnitPoint(x: 0.5, y: 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 3.8).repeatForever(autoreverses: true)) { sway = true }
            }
    }

    private var swayAngle: Double { sway ? -4 : 4 }

    private var threadColor: Color {
        scheme == .dark
            ? Color(red: 0.604, green: 0.561, blue: 0.431)
            : Color(red: 0.420, green: 0.396, blue: 0.322)
    }

    /// Thread from the pinned point (22, 0) down to the node at (24.5, 22).
    private var thread: some View {
        Path { p in
            p.move(to: CGPoint(x: 22, y: 0))
            p.addLine(to: CGPoint(x: 24.5, y: 22))
        }
        .stroke(threadColor, style: StrokeStyle(lineWidth: 1, lineCap: .round))
        .frame(width: 44, height: 64, alignment: .top)
    }

    /// Leaves and berries radiate from the node at (24.5, 22).
    @ViewBuilder
    private var sprig: some View {
        ZStack {
            leaf(leafA, fill: palette.leafA)
            leaf(leafD, fill: palette.leafD)
            leaf(leafB, fill: palette.leafB)
            leaf(leafC, fill: palette.leafC)
            berry(x: 27, y: 27.5, r: 2.6)
            berry(x: 31.5, y: 25.5, r: 2.2)
        }
    }

    private let leafA = Path { p in
        p.move(to: CGPoint(x: 25, y: 21))
        p.addCurve(to: CGPoint(x: 44, y: 16), control1: CGPoint(x: 31, y: 17), control2: CGPoint(x: 38, y: 15))
        p.addCurve(to: CGPoint(x: 25, y: 21), control1: CGPoint(x: 41, y: 20), control2: CGPoint(x: 32, y: 22))
    }
    private let leafB = Path { p in
        p.move(to: CGPoint(x: 25, y: 23))
        p.addCurve(to: CGPoint(x: 37, y: 37), control1: CGPoint(x: 31, y: 26), control2: CGPoint(x: 36, y: 31))
        p.addCurve(to: CGPoint(x: 25, y: 23), control1: CGPoint(x: 33, y: 35), control2: CGPoint(x: 28, y: 29))
    }
    private let leafC = Path { p in
        p.move(to: CGPoint(x: 24, y: 23))
        p.addCurve(to: CGPoint(x: 18, y: 37), control1: CGPoint(x: 20, y: 27), control2: CGPoint(x: 18, y: 31))
        p.addCurve(to: CGPoint(x: 24, y: 23), control1: CGPoint(x: 22, y: 35), control2: CGPoint(x: 24, y: 29))
    }
    private let leafD = Path { p in
        p.move(to: CGPoint(x: 24, y: 22))
        p.addCurve(to: CGPoint(x: 5, y: 18), control1: CGPoint(x: 18, y: 19), control2: CGPoint(x: 11, y: 17))
        p.addCurve(to: CGPoint(x: 24, y: 22), control1: CGPoint(x: 8, y: 23), control2: CGPoint(x: 16, y: 25))
    }

    private func leaf(_ path: Path, fill color: Color) -> some View {
        path.fill(color)
    }

    private var palette: SprigPalette {
        scheme == .dark ? .night : .day
    }

    private func berry(x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        let fill = palette.berry
        let rim = palette.rim
        let glint = Circle()
            .fill(Color.white)
            .frame(width: r * 0.6)
            .offset(x: -r * 0.25, y: -r * 0.25)

        let berry = Circle()
            .fill(fill)
            .frame(width: r * 2, height: r * 2)
            .background {
                Circle().strokeBorder(rim, lineWidth: 0.6)
            }
            .overlay { glint }
            .position(x: x, y: y)
        return berry
    }
}

/// Colours for the sprig, per scheme.
private struct SprigPalette {
    let leafA, leafB, leafC, leafD: Color
    let berry, rim: Color

    static let day = SprigPalette(
        leafA: Color(red: 0.235, green: 0.478, blue: 0.353),       // #3F7A5C
        leafB: Color(red: 0.184, green: 0.365, blue: 0.275),       // #2F5D46
        leafC: Color(red: 0.184, green: 0.365, blue: 0.275),
        leafD: Color(red: 0.282, green: 0.522, blue: 0.416),       // #48856A
        berry: Color(red: 0.965, green: 0.953, blue: 0.914),       // #F6F3E9
        rim: Color(red: 0.788, green: 0.769, blue: 0.706).opacity(0.6))

    static let night = SprigPalette(
        leafA: Color(red: 0.298, green: 0.541, blue: 0.408),       // #4C8A68
        leafB: Color(red: 0.224, green: 0.408, blue: 0.310),       // #39684F
        leafC: Color(red: 0.224, green: 0.408, blue: 0.310),
        leafD: Color(red: 0.333, green: 0.584, blue: 0.478),       // #55957A
        berry: Color(red: 0.965, green: 0.953, blue: 0.914),
        rim: Color.black.opacity(0.35))
}

// MARK: - Candy meter

/// 45° stripes, white over the coral base. Horizontal period = 7 pt, so a
/// one-period offset loops seamlessly: the march is an animation of the offset,
/// never of the shape.
struct CandyStripes: Shape {
    var spacing: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Closed parallelogram stripes, not strokes: a mask takes the shape's
        // FILLED geometry, and open lines fill to nothing. White width 7, coral
        // gap 7: the step is 14, and any offset that is a multiple of 14 tiles.
        let step = spacing * 2
        let count = Int((rect.width + rect.height) / step) + 2
        let reach = rect.height
        for i in 0...count {
            let x = rect.maxX + step - CGFloat(i) * step
            p.move(to: CGPoint(x: x, y: rect.minY))
            p.addLine(to: CGPoint(x: x + spacing, y: rect.minY))
            p.addLine(to: CGPoint(x: x + spacing - reach, y: rect.maxY))
            p.addLine(to: CGPoint(x: x - reach, y: rect.maxY))
            p.closeSubpath()
        }
        return p
    }
}
