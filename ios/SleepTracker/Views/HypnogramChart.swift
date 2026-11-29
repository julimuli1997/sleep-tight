import Charts
import SwiftUI

/// One night, three layers on one time axis: phases, sound, movement.
///
/// A pure view: it takes prepared `NightChartData` and never runs inference. That is
/// what keeps a scrub at 60 fps — the only work in a gesture handler is a binary
/// search-free `first(where:)` over pre-computed segments.
///
/// Interaction model, deliberately explicit instead of relying on Charts' built-in
/// scroll/selection (which cannot both be active on a scrollable chart):
/// * the visible window is a value (`visibleStart` + `visibleLength`), not a scroll view
/// * a horizontal drag scrubs; a tap on a pin plays or opens its cluster
/// * pinch and the parent's zoom buttons change `visibleLength`
struct HypnogramChart: View {
    let data: NightChartData
    /// Window into the night. Owned by the caller so the overview strip and the
    /// finding deep links can move it too.
    @Binding var visibleStart: Date
    @Binding var visibleLength: TimeInterval
    @Binding var selection: Date?

    var healthSegments: [PhaseSegment] = []
    var highlightedEventID: UUID?
    var showsMotion = true
    var onSelectEvent: (ChartEvent) -> Void
    var onZoomToCluster: (ClosedRange<Date>) -> Void
    var onPinch: (CGFloat) -> Void

    @Environment(\.colorScheme) private var scheme

    /// Rows of the plot, top to bottom. Phase levels come from `SleepPhase.level`.
    private let motionRow: ClosedRange<Double> = 0...0.95
    private let soundRow: Double = 1.6
    private let phaseCeiling: Double = 6.5

    @State private var dragged = false

    var body: some View {
Chart {
            if showsMotion {
                motionMarks
            }
            gapMarks
            phaseMarks
            healthMarks
            eventMarks
            highlightMarks
        }
        .chartXScale(domain: visibleStart...visibleEnd, range: .plotDimension(padding: 6))
        .chartYScale(domain: 0...6.9)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.25))
                // A short night (or a 10-minute zoom) needs seconds, otherwise four
                // ticks read "19:39, 19:39, 19:39, 19:39".
                if visibleLength < 180 {
                    AxisValueLabel(format: .dateTime.hour().minute().second())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    AxisValueLabel(format: .dateTime.hour().minute())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.45, soundRow, 3, 4, 5, 6]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.18))
                AxisValueLabel {
                    if let level = value.as(Double.self) {
                        // Fixed size on purpose: the plot is one
                        // `accessibilityElement(children: .ignore)` with a spoken summary,
                        // so these tick labels are never read aloud — they are chrome in a
                        // 290 pt frame that does not grow. At `.caption2` they scaled ~3×
                        // at AX5 and collided inside a plot whose height never moved.
                        Text(axisLabel(level))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                let plot = proxy.plotFrame.map { geometry[$0] }
                    ?? CGRect(origin: .zero, size: geometry.size)
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .simultaneousGesture(scrubGesture(proxy: proxy, plot: plot))
                    // The cursor is drawn here, not as a RuleMark inside the chart: a
                    // selection change must not rebuild the ~300 marks of the night
                    // sixty times a second. It is anchored to `plotFrame`: on iOS 27 the
                    // overlay's geometry is wider than the plot, and without the offset
                    // the line sat left of the event it marked and ran past the axis.
                    if let selection,
                       selection >= visibleStart, selection <= visibleEnd,
                       let x = proxy.position(forX: selection) {
                        Rectangle()
                            .fill(Theme.indigo.opacity(0.75))
                            .frame(width: 1, height: plot.height)
                            .offset(x: plot.minX + x, y: plot.minY)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .simultaneousGesture(
            MagnifyGesture()
                .onEnded { value in onPinch(value.magnification) }
        )
        .frame(height: 290)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: - Marks

    @ChartContentBuilder
    private var motionMarks: some ChartContent {
        ForEach(data.motion) { bucket in
            if let range = clipped(bucket.start, bucket.end) {
                RectangleMark(
                    xStart: .value("Start", range.lowerBound),
                    xEnd: .value("End", range.upperBound),
                    yStart: .value("Base", motionRow.lowerBound),
                    yEnd: .value("Motion", motionRow.lowerBound + max(0.05, bucket.intensity) * (motionRow.upperBound - motionRow.lowerBound))
                )
                .cornerRadius(3)
                .foregroundStyle(Theme.phase(.deep).opacity(motionOpacity(isBurst: bucket.isBurst)))
            }
        }
    }

    /// The movement strip is data, not ornament, and the same opacity is not the same
    /// contrast on the two surfaces. In dark mode the ink (`Theme.indigo`) is the lighter
    /// colour and 28 % already reads; on the white card it was ~1.4:1 and the strip was a
    /// smudge that only the burst marks escaped. The light surface has to carry the
    /// contrast itself, so it gets roughly twice the ink — and the burst/non-burst
    /// difference stays, because that is the distinction the strip exists for.
    private func motionOpacity(isBurst: Bool) -> Double {
        if scheme == .dark { return isBurst ? 0.55 : 0.28 }
        return isBurst ? 0.78 : 0.50
    }

    /// A gap is painted over everything: no phase, no sound, no movement was recorded.
    /// A chart that bridges it would be quietly claiming data it never had.
    @ChartContentBuilder
    private var gapMarks: some ChartContent {
        ForEach(data.gaps) { gap in
            if let range = clipped(gap.start, gap.end) {
                RectangleMark(
                    xStart: .value("Start", range.lowerBound),
                    xEnd: .value("End", range.upperBound),
                    yStart: .value("Base", motionRow.lowerBound),
                    yEnd: .value("Top", phaseCeiling + 0.3)
                )
                .cornerRadius(4)
                .foregroundStyle(Color.secondary.opacity(scheme == .dark ? 0.14 : 0.10))
            }
        }
    }

    @ChartContentBuilder
    private var phaseMarks: some ChartContent {
        ForEach(data.segments.filter { $0.phase.level != nil }) { segment in
            if let level = segment.phase.level, let range = clipped(segment.start, segment.end) {
                RectangleMark(
                    xStart: .value("Start", range.lowerBound),
                    xEnd: .value("End", range.upperBound),
                    yStart: .value("Low", level - 0.30),
                    yEnd: .value("High", level + 0.30)
                )
                // The radius keeps bands from reading as hard slabs; fill opacity
                // *is* the confidence, a reader cannot get a phase without it.
                .cornerRadius(3)
                .foregroundStyle(Theme.phase(segment.phase).opacity(0.30 + 0.62 * segment.confidence))
            }
        }
    }

    /// Apple Health stages, if the build has the entitlement and the night has data.
    /// Drawn as thin ticks over the estimate — the point is the disagreement, so the
    /// two are read in the same place instead of side by side.
    @ChartContentBuilder
    private var healthMarks: some ChartContent {
        ForEach(healthSegments.filter { $0.phase.level != nil }) { segment in
            if let level = segment.phase.level, let range = clipped(segment.start, segment.end) {
                RectangleMark(
                    xStart: .value("Start", range.lowerBound),
                    xEnd: .value("End", range.upperBound),
                    yStart: .value("Low", level + 0.16),
                    yEnd: .value("High", level + 0.30)
                )
                .cornerRadius(2)
                .foregroundStyle(Theme.mint.opacity(0.95))
            }
        }
    }

    @ChartContentBuilder
    private var eventMarks: some ChartContent {
        // Pins obey the window like every rectangle does. Without this a cluster
        // outside the domain paints past the plot edge and keeps drifting while the
        // graph stops — the "dots are falling out of the chart" effect.
        ForEach(clusters.filter { $0.time >= visibleStart && $0.time <= visibleEnd }) { cluster in
            PointMark(
                x: .value("Time", cluster.time),
                y: .value("Sound", soundRow)
            )
            .symbol(EventStar())
            // A four-point star reads smaller than the circle it replaces, so the
            // size steps up with it.
            .symbolSize(cluster.count > 1 ? 150 : 85)
            .foregroundStyle(cluster.count > 1 ? Theme.phase(.light) : eventColor(cluster.events[0].type))
            // The count badge widens the cluster and an endpoint can spill past the
            // plot's padding, so resolve the overflow against the chart itself.
            .annotation(
                position: .top,
                spacing: 1,
                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
            ) {
                if cluster.count > 1 {
                    Text("\(cluster.count)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        // Surface halo: neighbouring badges and the marks behind them
                        // stay legible where counts sit close together.
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.surface(scheme)))
                }
            }
        }
    }

    @ChartContentBuilder
    private var highlightMarks: some ChartContent {
        if let highlightedEventID,
           let event = data.events.first(where: { $0.id == highlightedEventID }),
           event.time >= visibleStart, event.time <= visibleEnd {
            RuleMark(x: .value("Highlighted", event.time))
                .foregroundStyle(Theme.goldInk.opacity(0.9))
                .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
            PointMark(x: .value("Highlighted time", event.time), y: .value("Sound", soundRow))
                .symbol(EventStar())
                .symbolSize(150)
                .foregroundStyle(Theme.goldInk)
                .annotation(position: .leading, spacing: 2) {
                    // The label belongs on the sound row, not at the plot's top edge:
                    // there it collided with the card's own header line.
                    Text(event.type.capitalized)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.ink(.goldInk, scheme))
                }
        }
    }

    // MARK: - Gestures

    private func scrubGesture(proxy: ChartProxy, plot: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                // Vertical drags belong to the page underneath. Only a horizontal drag
                // scrubs; otherwise the chart would swallow scrolling.
                guard abs(dx) > abs(dy) + 4 || dragged else { return }
                dragged = true
                if let date: Date = proxy.value(atX: value.location.x - plot.minX) {
                    selection = clamp(date)
                }
            }
            .onEnded { value in
                let distance = hypot(value.translation.width, value.translation.height)
                let wasTap = distance < 8
                if wasTap, let date: Date = proxy.value(atX: value.location.x - plot.minX) {
                    handleTap(at: date, x: value.location.x - plot.minX, proxy: proxy)
                }
                dragged = false
            }
    }

    private func handleTap(at date: Date, x: CGFloat, proxy: ChartProxy) {
        let hitRadius: CGFloat = 16
        let nearest = clusters
            .compactMap { cluster -> (EventCluster, CGFloat)? in
                guard let position = proxy.position(forX: cluster.time) else { return nil }
                let distance = abs(position - x)
                return distance <= hitRadius ? (cluster, distance) : nil
            }
            .min { $0.1 < $1.1 }?
            .0

        if let nearest {
            if nearest.count > 1 {
                let half = clusterWindow / 2
                onZoomToCluster(nearest.time.addingTimeInterval(-half)...nearest.time.addingTimeInterval(half))
            } else if let event = nearest.events.first {
                selection = event.time
                onSelectEvent(event)
            }
            return
        }
        selection = clamp(date)
    }

    /// Intersect a mark's time span with the visible window, or nil when it is outside.
    ///
    /// Charts does not reliably clip a rectangle whose interval starts far before the
    /// domain: at 10-minute zoom a three-hour deep block painted across the whole card,
    /// axis labels included. Clipping the data instead of trusting the renderer is one
    /// line and cannot regress.
    private func clipped(_ start: Date, _ end: Date) -> ClosedRange<Date>? {
        let lower = max(start, visibleStart)
        let upper = min(end, visibleEnd)
        guard upper > lower else { return nil }
        return lower...upper
    }

    // MARK: - Geometry helpers

    private var visibleEnd: Date {
        visibleStart.addingTimeInterval(max(visibleLength, 60))
    }

    private var clusterWindow: TimeInterval {
        max(20, visibleLength * 0.025)
    }

    private func clamp(_ date: Date) -> Date {
        min(max(date, visibleStart), visibleEnd)
    }

    private func axisLabel(_ level: Double) -> String {
        if level < 1 { return "Move" }
        if abs(level - soundRow) < 0.1 { return "Sound" }
        switch Int(level.rounded()) {
        case 3: return "Deep"
        case 4: return "Light"
        case 5: return "REM"
        case 6: return "Awake"
        default: return ""
        }
    }

    private func eventColor(_ type: String) -> Color {
        switch type {
        case "snoring": return Theme.phase(.deep)
        case "talking": return Theme.phase(.rem)
        case "noise": return Theme.phase(.awake)
        default: return Theme.phase(.light)
        }
    }

    // MARK: - Clustering

    /// Pins that are a few pixels apart would be one unreadable blot at full-night
    /// zoom. `clusterWindow` scales with the visible span, so zooming in explodes a
    /// badge into the events it stands for.
    private var clusters: [EventCluster] {
        var result: [EventCluster] = []
        for event in data.events.sorted(by: { $0.time < $1.time }) {
            if var last = result.last, event.time.timeIntervalSince(last.time) <= clusterWindow {
                last.events.append(event)
                last.time = last.events[0].time
                result[result.count - 1] = last
            } else {
                result.append(EventCluster(id: event.id, time: event.time, events: [event]))
            }
        }
        return result
    }

    private struct EventCluster: Identifiable {
        let id: UUID
        var time: Date
        var events: [ChartEvent]
        var count: Int { events.count }
    }

    // MARK: - VoiceOver

    private var accessibilitySummary: String {
        let summary = data.summary
        guard summary.coveredSeconds > 0 else {
            return "No movement data for this night. Nothing is estimated."
        }
        let deep = Int((summary.fraction(.deep) * 100).rounded())
        let rem = Int((summary.fraction(.rem) * 100).rounded())
        let light = Int((summary.fraction(.light) * 100).rounded())
        let awake = Int((summary.fraction(.awake) * 100).rounded())
        let events = data.events.count
        let gaps = data.gaps.count
        return "Estimated sleep: deep \(deep) percent, REM \(rem) percent, light \(light) percent, "
            + "awake \(awake) percent. \(events) sound \(events == 1 ? "event" : "events"), "
            + "\(gaps) recording \(gaps == 1 ? "gap" : "gaps"). "
            + "Confidence \(Int((summary.averageConfidence * 100).rounded())) percent."
    }
}

/// The chart's scrollbar: the whole night as a calm sky, the visible window as the
/// thumb.
///
/// Deliberately Canvas, not Charts: at 34 pt the axis plumbing is dead weight, and a
/// drag here resolves to one linear mapping — the same "one gesture per surface"
/// contract as the chart. The sky is decorative on purpose: clouds and stars only,
/// no data marks, so it reads as a night and not as a second, smaller chart.
struct NightRibbon: View {
    let data: NightChartData
    /// The window the chart is showing; the owner clamps it.
    let window: ClosedRange<Date>
    /// Maps a tap/drag X to a time and hands it to the owner to recentre on.
    var onCenter: (Date) -> Void
    /// While the night is being recorded the clouds drift a little, like the sky
    /// above the moon on the Sleep tab.
    var isActive = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift: Double = 0

    private var start: Date { data.startedAt }
    private var end: Date { max(data.endedAt, data.startedAt.addingTimeInterval(60)) }
    private var span: TimeInterval { end.timeIntervalSince(start) }

    var body: some View {
        VStack(spacing: 5) {
            TimelineView(.animation(minimumInterval: isActive ? 1.0 / 10.0 : 2.0, paused: false)) { context in
                GeometryReader { geo in
                    ribbon(size: geo.size, at: context.date.timeIntervalSinceReferenceDate)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    onCenter(time(atX: value.location.x, width: geo.size.width))
                                }
                        )
                }
                .frame(height: 34)
            }

            HStack {
                Text(start, style: .time)
                Spacer()
                Text(end, style: .time)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Whole night overview. Drag to move the visible window.")
        .onAppear { drift = isActive ? 1 : 0 }
        .onChange(of: isActive) { _, active in
            withAnimation(.easeInOut(duration: 2.4)) { drift = active ? 1 : 0 }
        }
    }

    // MARK: - Painting

    private func ribbon(size: CGSize, at time: Double) -> some View {
        Canvas { ctx, size in
            let h = size.height
            let motion = reduceMotion ? 0.0 : drift

            // The night itself.
            let body = Path(roundedRect: CGRect(x: 0, y: 0, width: size.width, height: h),
                            cornerRadius: 9, style: .continuous)
            ctx.fill(body, with: .linearGradient(
                Gradient(colors: scheme == .dark
                    ? [Color(red: 0.055, green: 0.063, blue: 0.165),
                       Color(red: 0.145, green: 0.110, blue: 0.357)]
                    : [Color(red: 0.957, green: 0.953, blue: 1.0),
                       Color(red: 0.894, green: 0.882, blue: 0.988)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))

            // Dust: hashed, so the stars need neither a shipped table nor a seed.
            let starTint = scheme == .dark
                ? Color(red: 1.0, green: 0.988, blue: 0.953)
                : Theme.indigo
            for index in 0..<18 {
                let fx = hash(index, 1)
                let fy = hash(index, 2)
                let brightness = hash(index, 3)
                let alpha = 0.22 + brightness * 0.55
                let point = CGPoint(x: 6 + fx * max(10, size.width - 12),
                                    y: 5 + fy * max(4, h - 16))
                if index % 5 == 0 {
                    // The biggest ones twinkle: the same star as the pins above.
                    let arm = 3.5 + brightness * 2.5
                    ctx.fill(sparklePath(centre: point, arm: arm), with: .color(starTint.opacity(alpha)))
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: point.x - 1.1, y: point.y - 1.1, width: 2.2, height: 2.2)),
                        with: .color(starTint.opacity(min(1.0, alpha + 0.2)))
                    )
                } else {
                    let r: CGFloat = 0.9
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                        with: .color(starTint.opacity(alpha))
                    )
                }
            }

            // Clouds: the sketch family from the reference sheet — soft bases with
            // distinct outlined lobes, drifting a little while live.
            for index in 0..<6 {
                // Even slots with jitter so the sky is populated edge to edge.
                let slot = (CGFloat(index) + 0.5) / 6
                let proximity = 0.45 + hash(index, 12) * 0.55        // far ↔ near
                let shape = index % NightCloud.shapes.count
                // A cloud wider than the bar is tall would be cropped.
                let width = min(46, (32.0 + hash(index, 9) * 22.0) * proximity)
                let height = width * NightCloud.aspect(shape: shape)
                let sway = time * (0.10 + hash(index, 10) * 0.08) + Double(index) * 2.1
                let jitterX = (hash(index, 13) - 0.5) * (size.width / 6) * 0.6
                let centerX = slot * size.width + jitterX
                    + CGFloat(sin(sway)) * (3.0 + 7.0 * motion)
                // Sit the silhouette on the bar's floor.
                let centreY = h - height / 2 - 3.5 - hash(index, 8) * 2.0

                NightCloud.draw(
                    into: &ctx,
                    at: CGPoint(x: centerX, y: centreY),
                    width: width,
                    shape: shape,
                    alpha: scheme == .dark ? 0.92 : 0.88,
                    glow: 0,
                    shade: scheme == .dark
                        ? Color(red: 0.72, green: 0.76, blue: 0.96)
                        : Color(red: 0.56, green: 0.58, blue: 0.86),
                    shadeStrength: scheme == .dark ? 0.34 : 0.5
                )
            }

            // The window: a lantern over the stretch you are looking at.
            guard let wx0 = fractionX(window.lowerBound, size),
                  let wx1 = fractionX(window.upperBound, size) else { return }
            let thumb = CGRect(x: wx0, y: 3.5,
                               width: max(12, wx1 - wx0), height: h - 7)
            ctx.fill(
                Path(roundedRect: thumb.insetBy(dx: -2.5, dy: -2.5), cornerRadius: 9, style: .continuous),
                with: .color(Theme.indigo.opacity(0.13))
            )
            let shape = Path(roundedRect: thumb, cornerRadius: 7, style: .continuous)
            ctx.fill(shape, with: .color(Theme.indigo.opacity(0.13)))
            ctx.stroke(shape, with: .color(Theme.indigo.opacity(0.85)), lineWidth: 1.2)

            // Grip dots, so it reads as something you can move, not a divider.
            if thumb.width > 26 {
                for offset in stride(from: -4.0, through: 4.0, by: 4.0) {
                    let dot = CGRect(x: thumb.midX + offset - 1.2, y: h / 2 - 1.2, width: 2.4, height: 2.4)
                    ctx.fill(Path(ellipseIn: dot), with: .color(Theme.indigo.opacity(0.65)))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Mapping

    private func time(atX x: CGFloat, width: CGFloat) -> Date {
        let fraction = min(max(x / max(width, 1), 0), 1)
        return start.addingTimeInterval(Double(fraction) * span)
    }

    /// X of a date inside the ribbon, or nil when the offset is not a number.
    private func fractionX(_ date: Date, _ size: CGSize) -> CGFloat? {
        let offset = date.timeIntervalSince(start) / span
        guard offset.isFinite else { return nil }
        let clamped = min(max(offset, 0), 1)
        return clamped * size.width
    }

    private func sparklePath(centre: CGPoint, arm: CGFloat) -> Path {
        let pinch = arm * 0.18
        var path = Path()
        path.move(to: CGPoint(x: centre.x, y: centre.y - arm))
        path.addQuadCurve(to: CGPoint(x: centre.x + arm, y: centre.y),
                          control: CGPoint(x: centre.x + pinch, y: centre.y - pinch))
        path.addQuadCurve(to: CGPoint(x: centre.x, y: centre.y + arm),
                          control: CGPoint(x: centre.x + pinch, y: centre.y + pinch))
        path.addQuadCurve(to: CGPoint(x: centre.x - arm, y: centre.y),
                          control: CGPoint(x: centre.x - pinch, y: centre.y + pinch))
        path.addQuadCurve(to: CGPoint(x: centre.x, y: centre.y - arm),
                          control: CGPoint(x: centre.x - pinch, y: centre.y - pinch))
        path.closeSubpath()
        return path
    }

    private func hash(_ index: Int, _ salt: Int) -> CGFloat {
        let value = sin(Double(index + 1) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return CGFloat(value - floor(value))
    }
}

// MARK: - Symbol

/// The pin for a sound event: the same four-point star as the app icon and the
/// ribbon's dust, so every star in the app is the same star.
private struct EventStar: ChartSymbolShape {
    /// Circle-equivalent box: arms may overshoot it visually, but hit testing and
    /// symbol spacing stay circle-sized so pins never collide harder than before.
    nonisolated var perceptualUnitRect: CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let arm = rect.width * 0.62
        let pinch = arm * 0.16
        var path = Path()
        path.move(to: CGPoint(x: centre.x, y: centre.y - arm))
        path.addQuadCurve(to: CGPoint(x: centre.x + arm, y: centre.y),
                          control: CGPoint(x: centre.x + pinch, y: centre.y - pinch))
        path.addQuadCurve(to: CGPoint(x: centre.x, y: centre.y + arm),
                          control: CGPoint(x: centre.x + pinch, y: centre.y + pinch))
        path.addQuadCurve(to: CGPoint(x: centre.x - arm, y: centre.y),
                          control: CGPoint(x: centre.x - pinch, y: centre.y + pinch))
        path.addQuadCurve(to: CGPoint(x: centre.x, y: centre.y - arm),
                          control: CGPoint(x: centre.x - pinch, y: centre.y - pinch))
        path.closeSubpath()
        return path
    }
}
