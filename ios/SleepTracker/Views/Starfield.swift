import SwiftUI

/// The sky behind the moon.
///
/// Idle it is dust: fixed in place, breathing slowly. While the night is live it
/// drifts — a few points, no more. Positions are a pure function of time, so
/// nothing can desync, and the drift eases in over a couple of seconds instead of
/// snapping when recording starts.
///
/// Deliberately cheap: the timeline idles at 1 Hz and only runs at ~14 Hz while
/// live, because this screen can stay open for a whole night.
struct Starfield: View {
    var isActive: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift: Double = 0

    /// Cream on the night, indigo on the lavender wash — white stars would be
    /// invisible in light mode.
    private var tint: Color {
        scheme == .dark ? Color(red: 1.0, green: 0.988, blue: 0.953) : Theme.indigo
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: isActive ? 1.0 / 14.0 : 1.0)) { context in
            Canvas(opaque: false, rendersAsynchronously: true) { ctx, size in
                let now = context.date.timeIntervalSinceReferenceDate
                let motion = reduceMotion ? 0 : drift

                for star in Self.sky {
                    let point = star.point(in: size, at: now, drift: motion)
                    let color = tint.opacity(star.alpha(at: now, drift: motion))

                    if star.sparkle {
                        ctx.fill(star.sparklePath(at: point), with: .color(color))
                    } else {
                        if star.radius >= 1.7 {
                            // A soft bloom on the brightest dust, no drop shadow.
                            let halo = star.radius * 2.6
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: point.x - halo, y: point.y - halo,
                                                       width: halo * 2, height: halo * 2)),
                                with: .color(color.opacity(0.16))
                            )
                        }
                        let r = star.radius
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r,
                                                   width: r * 2, height: r * 2)),
                            with: .color(color)
                        )
                    }
                }
            }
        }
        .onAppear { drift = isActive ? 1 : 0 }
        .onChange(of: isActive) { _, active in
            withAnimation(.easeInOut(duration: 2.4)) { drift = active ? 1 : 0 }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Sky

    private struct Star {
        let x: CGFloat            // unit coordinates
        let y: CGFloat
        let radius: CGFloat
        let opacity: Double
        let twinkleSpeed: Double
        let phase: Double
        let driftRadius: CGFloat
        let driftSpeed: Double
        let sparkle: Bool

        func point(in size: CGSize, at time: Double, drift: Double) -> CGPoint {
            let base = CGPoint(x: x * size.width, y: y * size.height)
            guard drift > 0 else { return base }
            let angle = time * driftSpeed + phase
            return CGPoint(
                x: base.x + CGFloat(cos(angle)) * driftRadius * CGFloat(drift),
                y: base.y + CGFloat(sin(angle * 0.6 + phase)) * driftRadius * CGFloat(drift)
            )
        }

        /// Calm (0.92, barely moving) blends into a twinkle between 0.72 and 1.0.
        func alpha(at time: Double, drift: Double) -> Double {
            let twinkle = 0.72 + 0.28 * sin(time * twinkleSpeed + phase)
            return opacity * (0.92 + (twinkle - 0.92) * drift)
        }

        func sparklePath(at center: CGPoint) -> Path {
            let arm = radius * 3.1
            var path = Path()
            path.move(to: CGPoint(x: center.x, y: center.y - arm))
            path.addQuadCurve(to: CGPoint(x: center.x + arm, y: center.y),
                              control: CGPoint(x: center.x + arm * 0.18, y: center.y - arm * 0.18))
            path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + arm),
                              control: CGPoint(x: center.x + arm * 0.18, y: center.y + arm * 0.18))
            path.addQuadCurve(to: CGPoint(x: center.x - arm, y: center.y),
                              control: CGPoint(x: center.x - arm * 0.18, y: center.y + arm * 0.18))
            path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - arm),
                              control: CGPoint(x: center.x - arm * 0.18, y: center.y - arm * 0.18))
            path.closeSubpath()
            return path
        }
    }

    /// Fixed, seeded sky: the same night every launch, and no `onAppear` reshuffle
    /// that would make the stars jump when the tab comes back.
    private static let sky: [Star] = {
        var rng = SplitMix64(state: 0x5EED_5EED_51EE_7001)
        var stars: [Star] = []

        // 44 motes of dust, denser toward the top of the frame and clear of the
        // cards further down (RecordingView also fades them out by then).
        for _ in 0..<44 {
            let depth = pow(Double.random(in: 0...1, using: &rng), 1.5)
            let size = pow(Double.random(in: 0...1, using: &rng), 2.4)
            stars.append(Star(
                x: CGFloat.random(in: 0.02...0.98, using: &rng),
                y: CGFloat(depth) * 0.72,
                radius: 0.7 + CGFloat(size) * 2.1,
                opacity: Double.random(in: 0.22...0.78, using: &rng),
                twinkleSpeed: Double.random(in: 0.35...1.5, using: &rng),
                phase: Double.random(in: 0...(2 * .pi), using: &rng),
                driftRadius: CGFloat.random(in: 1.5...6.5, using: &rng),
                driftSpeed: Double.random(in: 0.07...0.22, using: &rng),
                sparkle: false
            ))
        }

        // Four sparkles for character — the same four-point shape as the icon.
        for _ in 0..<4 {
            stars.append(Star(
                x: CGFloat.random(in: 0.08...0.92, using: &rng),
                y: CGFloat.random(in: 0.06...0.40, using: &rng),
                radius: CGFloat.random(in: 1.6...2.3, using: &rng),
                opacity: Double.random(in: 0.55...0.90, using: &rng),
                twinkleSpeed: Double.random(in: 0.30...0.70, using: &rng),
                phase: Double.random(in: 0...(2 * .pi), using: &rng),
                driftRadius: CGFloat.random(in: 2...7, using: &rng),
                driftSpeed: Double.random(in: 0.06...0.16, using: &rng),
                sparkle: true
            ))
        }

        return stars
    }()
}

// MARK: - Deterministic randomness

/// Tiny SplitMix64 so the sky is identical on every launch without shipping a
/// table of coordinates.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
