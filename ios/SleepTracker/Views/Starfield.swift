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

/// Flat, hand-cut cumulus after the reference sheet: a wide soft base with two to
/// five bumps, drawn as ONE silhouette (union path), filled white, given a cool
/// gradient at the bottom and — at moon scale — a soft halo.
///
/// The shapes are the ten from the approved proposal board: wide, tall-left,
/// small, stacked, lopsided, long-low, chunky, narrow, dip-right, small-tail.
enum NightCloud {
    struct Shape {
        let base: (cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat)
        let bumps: [(x: CGFloat, y: CGFloat, r: CGFloat)]
    }

    /// All shapes live in the same 200 × 100 reference box.
    static let shapes: [Shape] = [
        Shape(base: (100, 76, 84, 19), bumps: [(40, 60, 24), (78, 46, 33), (122, 44, 31), (164, 60, 22)]),
        Shape(base: (104, 76, 80, 19), bumps: [(54, 40, 40), (106, 58, 28), (152, 66, 18)]),
        Shape(base: (100, 78, 58, 15), bumps: [(76, 62, 22), (124, 60, 24)]),
        Shape(base: (100, 78, 76, 18), bumps: [(46, 62, 20), (76, 44, 30), (112, 34, 32), (148, 52, 24), (172, 66, 14)]),
        Shape(base: (96, 76, 82, 19), bumps: [(40, 64, 20), (74, 54, 26), (118, 42, 36), (166, 56, 24)]),
        Shape(base: (104, 78, 88, 17), bumps: [(34, 66, 18), (66, 58, 22), (100, 52, 25), (136, 56, 22), (168, 64, 18)]),
        Shape(base: (100, 74, 82, 21), bumps: [(52, 48, 34), (104, 38, 40), (158, 50, 32)]),
        Shape(base: (100, 76, 64, 18), bumps: [(74, 44, 34), (112, 38, 36), (146, 56, 24)]),
        Shape(base: (98, 76, 82, 19), bumps: [(44, 58, 26), (84, 46, 33), (126, 50, 28), (160, 66, 15)]),
        Shape(base: (96, 78, 62, 15), bumps: [(72, 60, 24), (112, 58, 22), (150, 70, 12)]),
    ]

    /// Bounding box of a shape in its own 200 × 100 box.
    private static func bounds(of shape: Shape) -> CGRect {
        var minX = shape.base.cx - shape.base.rx
        var maxX = shape.base.cx + shape.base.rx
        var minY = shape.base.cy - shape.base.ry
        var maxY = shape.base.cy + shape.base.ry
        for bump in shape.bumps {
            minX = min(minX, bump.x - bump.r)
            maxX = max(maxX, bump.x + bump.r)
            minY = min(minY, bump.y - bump.r)
            maxY = max(maxY, bump.y + bump.r)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static let boxes: [CGRect] = shapes.map(bounds(of:))

    /// Width ÷ height of a shape, so callers can reserve the right box.
    static func aspect(shape index: Int) -> CGFloat {
        let box = boxes[abs(index) % boxes.count]
        return box.height / max(box.width, 1)
    }

    /// Fills every primitive (base ellipse + bump circles) of a shape.
    ///
    /// The parts are drawn opaque in one colour, so they merge into a single flat
    /// silhouette — no seams, no internal outlines. `inflate` grows each part, which
    /// is how the halo pass is built.
    private static func fillParts(into ctx: inout GraphicsContext,
                                  _ shape: Shape,
                                  box: CGRect,
                                  centre: CGPoint,
                                  width: CGFloat,
                                  inflate: CGFloat,
                                  mirrored: Bool = false,
                                  color: Color) {
        let scale = width / max(box.width, 1)
        let flip: CGFloat = mirrored ? -1 : 1
        let x = { (value: CGFloat) in (value - box.midX) * scale * flip + centre.x }
        let y = { (value: CGFloat) in (value - box.midY) * scale + centre.y }

        let baseW = shape.base.rx * 2 * scale + inflate * 2
        let baseH = shape.base.ry * 2 * scale + inflate * 2
        let baseRect = CGRect(x: x(shape.base.cx) - baseW / 2,
                              y: y(shape.base.cy) - baseH / 2,
                              width: baseW, height: baseH)
        ctx.fill(Path(ellipseIn: baseRect), with: .color(color))

        for bump in shape.bumps {
            let r = bump.r * scale + inflate
            let rect = CGRect(x: x(bump.x) - r, y: y(bump.y) - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(color))
        }
    }

    static func draw(into ctx: inout GraphicsContext,
                     at centre: CGPoint,
                     width: CGFloat,
                     shape index: Int,
                     alpha: CGFloat = 1,
                     glow: CGFloat = 0,
                     glowColor: Color = .white,
                     shade: Color,
                     shadeStrength: CGFloat = 0.34,
                     mirrored: Bool = false,
                     tint: Color = .white) {
        let shape = shapes[abs(index) % shapes.count]
        let box = boxes[abs(index) % shapes.count]
        let height = box.height * (width / max(box.width, 1))
        let bodyBox = CGRect(x: centre.x - width / 2, y: centre.y - height / 2,
                             width: width, height: height)

        // Halo: two blurred passes of the same parts. Inflated rings left visible
        // steps around the silhouette; a blur has no rings at all.
        if glow > 0 {
            for pass in [(9.0, 0.50), (22.0, 0.28)] {
                var halo = ctx
                halo.addFilter(.blur(radius: pass.0 * glow))
                fillParts(into: &halo, shape, box: box, centre: centre, width: width,
                          inflate: 0, mirrored: mirrored,
                          color: glowColor.opacity(pass.1 * glow))
            }
        }

        // The cloud itself, composited at `alpha` as one layer so overlapping parts
        // cannot double-blend.
        let previousOpacity = ctx.opacity
        ctx.opacity = alpha
        ctx.drawLayer { layer in
            fillParts(into: &layer, shape, box: box, centre: centre, width: width,
                      inflate: 0, mirrored: mirrored, color: tint)

            // T3 texture: a cool vertical gradient, clipped to the silhouette by
            // clipToLayer (blend modes inside a layer did not clip here).
            var shaded = layer
            shaded.clipToLayer { mask in
                fillParts(into: &mask, shape, box: box, centre: centre,
                          width: width, inflate: 0, mirrored: mirrored, color: .white)
            }
            shaded.fill(Path(bodyBox.insetBy(dx: -1, dy: -1)), with: .linearGradient(
                Gradient(stops: [
                    .init(color: shade.opacity(0), location: 0.30),
                    .init(color: shade.opacity(shadeStrength), location: 1.0),
                ]),
                startPoint: CGPoint(x: bodyBox.midX, y: bodyBox.minY),
                endPoint: CGPoint(x: bodyBox.midX, y: bodyBox.maxY)
            ))
        }
        ctx.opacity = previousOpacity
    }
}

extension NightCloud {
    struct PlacedCloud {
        let shape: Int
        let centre: CGPoint
        let width: CGFloat
        var mirrored = false
    }

    /// Draws each cloud in turn — rim, body, shade — so the two clouds stay visibly
    /// separate: the later cloud's outline cuts across the earlier one's body, which
    /// is exactly what makes an overlap legible.
    static func drawGroup(into ctx: inout GraphicsContext,
                          clouds: [PlacedCloud],
                          alpha: CGFloat = 1,
                          glow: CGFloat = 0,
                          glowColor: Color = .white,
                          shade: Color,
                          shadeStrength: CGFloat = 0.34,
                          outline: Color? = nil,
                          outlineWidth: CGFloat = 2,
                          tint: Color = .white) {
        for cloud in clouds {
            let index = abs(cloud.shape) % shapes.count
            let box = boxes[index]
            let height = box.height * (cloud.width / max(box.width, 1))
            let bodyBox = CGRect(x: cloud.centre.x - cloud.width / 2,
                                 y: cloud.centre.y - height / 2,
                                 width: cloud.width, height: height)

            func paint(into target: inout GraphicsContext, color: Color, inflate: CGFloat = 0) {
                fillParts(into: &target, shapes[index], box: box, centre: cloud.centre,
                          width: cloud.width, inflate: inflate,
                          mirrored: cloud.mirrored, color: color)
            }

            if glow > 0 {
                for pass in [(9.0, 0.50), (22.0, 0.28)] {
                    var halo = ctx
                    halo.addFilter(.blur(radius: pass.0 * glow))
                    paint(into: &halo, color: glowColor.opacity(pass.1 * glow))
                }
            }

            // Rim: the silhouette grown by `outlineWidth`, sitting under the body so
            // only the outside remains. No union path needed, and no inner edges.
            if let outline {
                paint(into: &ctx, color: outline, inflate: outlineWidth)
            }

            let previousOpacity = ctx.opacity
            ctx.opacity = alpha
            ctx.drawLayer { layer in
                paint(into: &layer, color: tint)

                var shaded = layer
                shaded.clipToLayer { mask in paint(into: &mask, color: .white) }
                shaded.fill(Path(bodyBox.insetBy(dx: -2, dy: -2)), with: .linearGradient(
                    Gradient(stops: [
                        .init(color: shade.opacity(0), location: 0.34),
                        .init(color: shade.opacity(shadeStrength), location: 1.0),
                    ]),
                    startPoint: CGPoint(x: bodyBox.midX, y: bodyBox.minY),
                    endPoint: CGPoint(x: bodyBox.midX, y: bodyBox.maxY)
                ))
            }
            ctx.opacity = previousOpacity
        }
    }
}

/// The cloud bed the moon sits in on the Sleep tab: one cloud silhouette, mirrored
/// into a symmetric pair that meets in the dip under the moon, parting when a night
/// starts.
///
/// Drawn as a single Canvas so the two halves share one body and one shade pass —
/// separate layers left a seam down the middle. The slide is driven by an explicit
/// damped spring on a timeline: SwiftUI's implicit animation does not interpolate a
/// Canvas's drawing closure, so `withAnimation` would have snapped the clouds out.
struct MoonClouds: View {
    var isRecording: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var from: CGFloat = 0
    @State private var to: CGFloat = 0
    @State private var startedAt = Date()
    @State private var animating = false

    private let slideDuration: Double = 1.05

    private var shade: Color {
        scheme == .dark
            ? Color(red: 0.72, green: 0.76, blue: 0.96)
            : Color(red: 0.56, green: 0.58, blue: 0.86)
    }

    private var shadeStrength: CGFloat { scheme == .dark ? 0.34 : 0.52 }

    /// The rim that keeps the two clouds distinct where they overlap.
    private var outline: Color {
        scheme == .dark
            ? Color(red: 0.60, green: 0.64, blue: 0.94)
            : Color(red: 0.54, green: 0.57, blue: 0.88)
    }
    private var glowColor: Color { scheme == .dark ? .white : Color(red: 0.60, green: 0.58, blue: 0.94) }

    /// Under-damped step response, ζ = 0.72, ω = 5: settles in about a second with a
    /// small, friendly overshoot.
    private func progress(at date: Date) -> CGFloat {
        guard animating else { return to }
        let t = min(max(date.timeIntervalSince(startedAt) / slideDuration, 0), 1)
        let zeta = 0.72, omega = 5.0
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let eased = 1 - exp(-zeta * omega * t) * (cos(damped * t) + (zeta * omega / damped) * sin(damped * t))
        return from + (to - from) * CGFloat(eased)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animating)) { context in
            Canvas { ctx, size in
                let spread = reduceMotion ? to : progress(at: context.date)
                let w = size.width
                let h = size.height
                // Closed bed, as before: the two clouds hug the moon's lower half and
                // stay touching. They only nudge apart when a night starts.
                let slide = w * 0.085 * spread
                let y = h * 0.72

                NightCloud.drawGroup(
                    into: &ctx,
                    clouds: [
                        .init(shape: 0, centre: CGPoint(x: w * 0.36 - slide, y: y),
                              width: w * 0.60),
                        .init(shape: 0, centre: CGPoint(x: w * 0.64 + slide, y: y),
                              width: w * 0.60, mirrored: true),
                    ],
                    alpha: 1,
                    glow: 1,
                    glowColor: glowColor,
                    shade: shade,
                    shadeStrength: shadeStrength,
                    outline: outline,
                    outlineWidth: 2.2
                )
            }
        }
        .frame(height: 380)
        .onAppear { to = isRecording ? 1 : 0; from = to }
        .onChange(of: isRecording) { _, recording in
            from = progress(at: Date())
            to = recording ? 1 : 0
            startedAt = Date()
            animating = !reduceMotion
        }
        .task(id: animating) {
            guard animating else { return }
            try? await Task.sleep(nanoseconds: UInt64((slideDuration + 0.2) * 1_000_000_000))
            animating = false
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
