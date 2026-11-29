import SwiftUI

/// One night, one chart, and every number labelled as an estimate.
///
/// Rendered inside History (`HistoryView`'s graph mode) — it used to own a tab of its
/// own, but a night's list and its graph answer the same question, and the tab bar
/// kept the space for Sounds.
///
/// The screen is built around one rule: it must never show a phase without the
/// confidence behind it. That is why the summary is a share of *covered* time (not of
/// the session), why the fill opacity is the confidence, and why a night without
/// motion data shows an empty chart and a sentence instead of a plausible hypnogram.
struct InsightsContent: View {
    @EnvironmentObject private var sessionManager: SleepSessionManager
    @EnvironmentObject private var router: InsightsRouter

    @State private var selectedSessionID: UUID?
    @State private var chart: NightChartData?
    @State private var isLoading = false
    @State private var loadError: String?

    @State private var visibleStart = Date()
    @State private var visibleLength: TimeInterval = 3600
    @State private var selection: Date?
    @State private var highlightedEventID: UUID?

    @State private var showsMotion = true
    @State private var showsHealthOverlay = false
    @State private var healthSegments: [PhaseSegment] = []
    @State private var healthMessage: String?

    @State private var selfReport: NightSelfReport?
    @State private var stored: StoredAnalysis?
    /// The night `stored` belongs to. `stored` is set in `load`, which runs before the
    /// chart lands, so the row must not pair it with a chart from the previous night.
    @State private var storedSessionID: UUID?
    /// The graph's own way into AI settings: the no-key row leads here.
    @State private var showsAISettings = false
    @State private var showsExplainer = false
    /// An event jump requested before its night's chart was ready.
    @State private var pendingEventID: UUID?
    /// `-insights.probe YES` jumps into the first event once, so a headless simulator
    /// run can screenshot the zoomed chart, the cursor card and the highlight. Inert
    /// without the flag.
    @State private var probeApplied = false

    /// The score pill's state. `.pending` is "a chart load is in flight", `.running` is
    /// "the night this chart was prepared from had no end yet", and `.ready(nil)` is a
    /// finished night with nothing honest to report. Finished-ness is read from this
    /// snapshot and never from the live session: the chart's own `endedAt` falls back to
    /// the last motion sample (never nil, so it cannot gate anything), and a live read of
    /// `session.endedAt` turns into a date the moment recording stops — one render after
    /// this state was resolved from a night that was still running.
    @State private var scoreState: ScoreState = .pending

    private enum ScoreState: Equatable {
        case pending
        case running
        case ready(Int?)
    }

    @StateObject private var playback = ClipPlaybackController()

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    /// A selected chip gains a checkmark while this is on: the deeper fill alone would
    /// make hue the only signal (spec §5.4).
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    /// The pill bar's measured clearance (see `MainTabView.barInset`), pushed down as an
    /// environment value because this page's `ScrollView` has to pad its own end.
    @Environment(\.barClearance) private var barClearance
    /// Only the legend's *arrangement* changes with it — the chart's tick labels are
    /// chrome (the plot is one `accessibilityElement`, see `HypnogramChart`), so they keep
    /// a fixed size while the copy that is read aloud does not.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Motion here only crossfades the night that is already on screen. Reduce Motion
    /// keeps the same state change and drops the transition.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // MARK: - Nights

    /// Newest first. A running night is included and marked: watching the estimate
    /// grow is more honest than hiding the tab until morning.
    private var nights: [SleepSession] {
        var list = sessionManager.savedSessions
        if let current = sessionManager.currentSession,
           !list.contains(where: { $0.id == current.id }) {
            list.insert(current, at: 0)
        }
        return list
    }

    private var selected: SleepSession? {
        guard let selectedSessionID else { return nights.first }
        return nights.first { $0.id == selectedSessionID } ?? nights.first
    }

    /// True while the chart on screen was prepared from a night that has since been
    /// stopped. Nothing else re-prepares it: a running night resolves to `.running`, so
    /// the pill cannot appear until this reload happens, and the reload turns the state
    /// into `.ready`, which makes the condition false again — one reload, no loop.
    private var waitingForEnd: Bool {
        guard case .running = scoreState else { return false }
        guard let chart, let selected, chart.sessionID == selected.id else { return false }
        return selected.endedAt != nil
    }

    private var nightStart: Date { chart?.startedAt ?? selected?.startedAt ?? Date() }
    private var nightEnd: Date { chart?.endedAt ?? nightStart.addingTimeInterval(3600) }
    private var nightDuration: TimeInterval { max(60, nightEnd.timeIntervalSince(nightStart)) }

    var body: some View {

        ZStack {
            AppBackground()

            if nights.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        nightSwitcher
                        if let chart {
                            chartCard(chart)
                            // The analysis line sits directly under the chart it belongs
                            // to. It is its own sibling, so the chart keeps its height,
                            // its identity and the night switcher above it.
                            analysisStatusRow(chart)
                            // No whole-card crossfade: a fading card that leaves the stack
                            // at t=0 collapses the layout under the fade. The night change
                            // is carried by the numbers inside the fixed tiles (see
                            // `statTile`), which cannot move the stack.
                            summaryCard(chart)
                            findingsCard(chart)
                            diagnosticsCard(chart)
                            explainerCard
                                .background(GeometryReader { geo in
                                    Color.clear
                                        .onAppear {
                                            PageEndProbe.lastCard(maxY: geo.frame(in: .global).maxY,
                                                                  width: geo.size.width)
                                        }
                                        .onChange(of: geo.frame(in: .global).maxY) { _, value in
                                            PageEndProbe.lastCard(maxY: value, width: geo.size.width)
                                        }
                                })
                        } else if isLoading {
                            loadingCard
                        } else if let loadError {
                            errorCard(loadError)
                        }
                        // The scroll view's last child: an anchor for anything that wants
                        // to reach the end of the page (a UI test, or a future probe).
                        Color.clear
                            .frame(height: 1)
                            .id(InsightsContent.bottomAnchor)
                    }
                    // `-insights.layoutProbe YES` logs this page's real width to
                    // Documents/insights-layout.log. A child wider than the screen
                    // shows up here as a number > 370 — that is how the citation-chip
                    // overflow was found on the phone while the simulator looked fine.
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { InsightsLayoutProbe.record(label: "stack", contentWidth: geo.size.width) }
                            .onChange(of: geo.size.width) { _, width in
                                InsightsLayoutProbe.record(label: "stack", contentWidth: width)
                            }
                    })
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    // The bar's measured clearance, plus breathing room — belt and braces
                    // next to the `safeAreaInset` on the TabView. Padding can only add
                    // slack, never clip; whether the page end is clear of the bar is not
                    // yet proven by a capture (see the thread).
                    .padding(.bottom, barClearance + 8)
                }
                .modifier(PageEndAnchor())
            }
        }
        

        .onAppear {
            if chart == nil { load(sessionID: selected?.id, resetWindow: true) }
            else if waitingForEnd { load(sessionID: selected?.id, resetWindow: false) }
            applyRouterFocus()
        }
        .onChange(of: sessionManager.savedSessions.count) { _, _ in
            // A night that just finished becomes selectable without reopening the tab.
            if chart == nil, let first = nights.first { load(sessionID: first.id, resetWindow: true) }
            // Stopping happens on the Sleep tab, so the graph keeps the live night's chart
            // until it is asked again — and a chart prepared from a running night can never
            // carry a score. This is the ask.
            else if waitingForEnd { load(sessionID: selected?.id, resetWindow: false) }
        }
        .onChange(of: router.request) { _, _ in applyRouterFocus() }
        .onChange(of: sessionManager.analyzingSessionID) { _, running in
            // Only the night the chart is showing: a finished run for another row must
            // not pair its analysis with this chart.
            guard running == nil, let id = chart?.sessionID else { return }
            stored = AnalysisStore.load(for: id)
            storedSessionID = id
        }
        .onDisappear { playback.handleDisappear() }
        // The no-key row asks for the screen that fixes it, without leaving the chart.
        .sheet(isPresented: $showsAISettings) {
            NavigationStack {
                AISettingsView()
            }
        }
    }

    // MARK: - Analysis row

    /// The night's analysis, in one line, under the chart. The lookup is by the chart's
    /// own session id so a switch cannot pair the old chart with the new night's file.
    @ViewBuilder
    private func analysisStatusRow(_ data: NightChartData) -> some View {
        if let session = nights.first(where: { $0.id == data.sessionID }) {
            AnalysisStatusRow(
                session: session,
                stored: storedSessionID == session.id ? stored : nil,
                presence: sessionManager.presence(for: session.id),
                onFinished: {
                    stored = AnalysisStore.load(for: session.id)
                    storedSessionID = session.id
                },
                onOpenSettings: { showsAISettings = true }
            )
            // Fresh state per night: a failure on one night must not follow the switcher
            // to the next, and each night gets its own reveal.
            .id(session.id)
        }
    }

    // MARK: - Empty / loading

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Theme.accent)
            Text("Nothing to chart yet")
                .font(.system(.title3, design: .rounded).weight(.semibold))
            Text("A night appears here once it has been recorded and stopped.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
        }
    }

    private var loadingCard: some View {
        HStack {
            Text("Reading the night's movement…").font(.callout).foregroundStyle(.secondary)
            Spacer()
            ProgressView()
        }
        .card()
    }

    private func errorCard(_ message: String) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(Theme.ink(.coral, scheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
    }

    // MARK: - Night switcher

    /// The two arrows and the night's name.
    ///
    /// At accessibility sizes the row becomes a column: three runs on one 311-pt line
    /// squeezed the date into a hyphenated three-line block between two circles, and the
    /// gaps collapsed to a couple of points. Stacked, the name gets the full width and the
    /// arrows get a row of their own — the same rule as `SessionRowView`.
    private var nightSwitcher: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    nightMenu
                    HStack(spacing: 12) {
                        newerNight
                        olderNight
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    newerNight
                    nightMenu
                    olderNight
                }
            }
        }
    }

    private var newerNight: some View {
        SwitcherChevron(direction: .newer, isEnabled: indexOfSelected > 0) { step(by: -1) }
    }

    private var olderNight: some View {
        SwitcherChevron(
            direction: .older,
            isEnabled: selectedSessionID != nil && indexOfSelected < nights.count - 1
        ) { step(by: 1) }
    }

    private var nightMenu: some View {
        Menu {
            ForEach(nights) { night in
                Button {
                    load(sessionID: night.id, resetWindow: true)
                } label: {
                    Text(night.startedAt.formatted(date: .abbreviated, time: .shortened))
                }
            }
        } label: {
            VStack(spacing: 2) {
                Text(switcherDate)
                    .font(.system(.headline, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(selected.map { $0.startedAt.formatted(.dateTime.weekday(.wide).month(.wide).day()) } ?? "No night")
                Text(switcherSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// "Tuesday, 10. Nov" hyphenated as "Tues-/day" at 320 pt / AX5: the word is wider
    /// than the column, and SwiftUI breaks it rather than overflow. The abbreviated
    /// weekday fits at every size; the full date stays in the menu and in the spoken
    /// label, where there is no line to fit.
    private var switcherDate: String {
        guard let selected else { return "No night" }
        return selected.startedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    static let bottomAnchor = "insights.bottom"

    private var indexOfSelected: Int {
        guard let selected else { return 0 }
        return nights.firstIndex { $0.id == selected.id } ?? 0
    }

    private var switcherSubtitle: String {
        guard let selected else { return "" }
        let events = selected.events.count
        var parts = [selected.durationLabel, "\(events) \(events == 1 ? "event" : "events")"]
        if selected.endedAt == nil { parts.append("recording") }
        return parts.joined(separator: " · ")
    }

    private func step(by delta: Int) {
        let target = indexOfSelected + delta
        guard nights.indices.contains(target) else { return }
        load(sessionID: nights[target].id, resetWindow: true)
    }

    // MARK: - Chart

    /// The card's title, and — when the night is finished — the verdict that adds up to.
    ///
    /// Two claims used to share this row and lie about each other. The estimate's
    /// confidence sat next to the score at `.caption2`: "84 · Good" and "39% confidence"
    /// on one baseline, two scales, one sentence — read as "84 out of 100, but only 39%
    /// sure". The confidence lives under the plot now (`confidenceLine`), next to the
    /// thing it grades; this row makes one claim at a time.
    ///
    /// The title hyphenated ("Esti-/mated/hypno-/gram") for a reason worth writing down:
    /// `ViewThatFits` cannot reject a candidate whose `Text` **wraps** — a wrapping label
    /// always reports that it fits. The horizontal candidate therefore pins
    /// `.lineLimit(1)`, which makes its failure real, and the vertical candidate is the
    /// only one allowed to wrap: two lines, no hyphenation, no `Spacer` competing for
    /// the title's width.
    ///
    /// `pillBelowMeta` moves only the pill in both children, so nothing here branches on
    /// text size — the existing `ViewThatFits` in `chartCard` picks.
    @ViewBuilder
    private func chartHeader(pillBelowMeta: Bool) -> some View {
        if pillBelowMeta {
            VStack(alignment: .leading, spacing: 8) {
                chartTitle(lineLimit: 2)
                scorePillIfReady
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                chartTitle(lineLimit: 1)
                Spacer(minLength: 8)
                scorePillIfReady
            }
        }
    }

    /// "Night stages", not "Estimated hypnogram": the second is jargon *and* 19
    /// characters, and the title is the one string that has to survive AX5. The estimate
    /// is carried by the caption under the plot and by this spoken label — "hypnogram"
    /// still appears in the explainer, where there is room to explain it.
    private func chartTitle(lineLimit: Int) -> some View {
        Label("Night stages", systemImage: "waveform.path.ecg")
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .lineLimit(lineLimit)
            .allowsTightening(true)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text("Night stages. Estimated from movement, not measured."))
    }

    @ViewBuilder
    private var scorePillIfReady: some View {
        if case .ready(let value) = scoreState {
            scorePill(for: value)
        }
    }

    /// The score pill: number + verdict word in the band's colour, with the absence state
    /// sharing the slot and the capsule. The view pairs word and colour and derives
    /// neither — `SleepScore` owns both, here as on the analysis card.
    ///
    /// `.pending` and `.running` render nothing at all: a chart still preparing has not
    /// been asked, and a live night is not a night yet. Only `.ready` renders, and only
    /// `.ready(nil)` renders the neutral pill.
    @ViewBuilder
    private func scorePill(for score: Int?) -> some View {
        let band = score.map(SleepScore.band(for:))
        StatusPill(
            text: score.map { "\($0) · \(SleepScore.band(for: $0).verdictWord)" } ?? "— · No score yet",
            role: band.map(PillRole.score) ?? .verdict(.neutral),
            monospacedDigits: true
        )
        .layoutPriority(1)
        // One element, one sentence — the number and the word read as a verdict, not as
        // "seven" "eight" "Good".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            score.map { "Sleep quality: \($0). \(SleepScore.band(for: $0).verdictWord)." }
                ?? "Sleep quality: no score yet."
        )
    }

    /// Verdict colour — the second encoding behind the word, same pattern as the
    /// hypnogram. Excellent and Good share mint on purpose; absence is neutral,
    /// because "no data" is not "slept badly". The band becomes a *role* (`PillRole.score`),
    /// so the fill and the ink are one measured pair.

    private func chartCard(_ data: NightChartData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // One placement rule, no state-based branch: the verdict trails the meta
            // while the row can hold it and takes its own line — same capsule, same
            // tokens, same strings — when it cannot. On this card that second line is
            // the shipped layout at 375/390-pt widths for a scored night and for
            // "— · No score yet" at every supported width (contract §A: 333.4 pt scored,
            // 369.0 pt scoreless, against 311–366 pt columns).
            ViewThatFits(in: .horizontal) {
                chartHeader(pillBelowMeta: false)
                chartHeader(pillBelowMeta: true)
            }

            if data.summary.coveredSeconds == 0 {
                Text("This night has no movement data, so no stage is estimated. "
                     + "The chart draws only what was recorded.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HypnogramChart(
                data: data,
                visibleStart: $visibleStart,
                visibleLength: $visibleLength,
                selection: $selection,
                healthSegments: showsHealthOverlay ? healthSegments : [],
                highlightedEventID: highlightedEventID,
                showsMotion: showsMotion,
                onSelectEvent: { event in play(event, in: data) },
                onZoomToCluster: { range in setWindow(around: range) },
                onPinch: { magnification in zoom(by: magnification) }
            )

            // A night without motion has no overview worth drawing: only the window
            // frame would remain, which reads as a filled progress bar.
            if !data.motion.isEmpty {
                NightRibbon(
                    data: data,
                    window: visibleStart...visibleStart.addingTimeInterval(visibleLength),
                    onCenter: centerWindow(on:),
                    isActive: sessionManager.isRecording
                )
            }
            zoomControls(data)

            if let selection, let segment = data.segment(at: selection) {
                scrubCard(data, at: selection, segment: segment)
            }

            // A tap on a pin whose audio is already gone must say so. The controller
            // refuses to open an empty player, so the message would otherwise go nowhere.
            if let message = playback.errorMessage, !playback.isPlayerVisible {
                Label(message, systemImage: "waveform.slash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if playback.isPlayerVisible {
                clipPlayerCard
            }

            confidenceLine(data)
            legend(data)
        }
        .card(padding: 16)
    }


    private func zoomControls(_ data: NightChartData) -> some View {
        HStack(spacing: 8) {
            zoomButton("Night", active: visibleLength >= nightDuration - 1) { fitWholeNight(data) }
            zoomButton("1 h", active: abs(visibleLength - 3600) < 1) { setLength(3600) }
            zoomButton("30 m", active: abs(visibleLength - 1800) < 1) { setLength(1800) }
            zoomButton("10 m", active: abs(visibleLength - 600) < 1) { setLength(600) }
            Spacer()
            // A glyph-only two-state control: the same quiet chip the zoom buttons beside
            // it use in their unselected state, so the row reads as one control family.
            let paint = PillResolver.paint(.chip(.quiet), .app(scheme, contrast: contrast))
            Button {
                showsMotion.toggle()
            } label: {
                Image(systemName: showsMotion ? "waveform.path" : "waveform.path.badge.minus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 30, height: 26)
                    .background(Capsule().fill(paint.fill))
                    .foregroundStyle(paint.ink)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsMotion ? "Hide the movement strip" : "Show the movement strip")
        }
    }

    private func zoomButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        // Active is a solid brand stop (cream 5.75:1); inactive is the unfilled state.
        // The two are the same control in two modes, and neither picks its own ink.
        let paint = PillResolver.paint(active ? .control(.zoomActive) : .chip(.quiet),
                                       .app(scheme, contrast: contrast))
        return Button(action: action) {
            Text(title)
                .font(.caption2.weight(active ? .semibold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(paint.fill))
                .overlay {
                    if let border = paint.border {
                        Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                    }
                }
                .foregroundStyle(paint.ink)
        }
        .buttonStyle(.plain)
    }

    /// What the cursor is standing on: time, phase, confidence, nearest sounds.
    private func scrubCard(_ data: NightChartData, at date: Date, segment: PhaseSegment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(date.formatted(date: .omitted, time: .shortened))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                Spacer()
                if segment.phase == .unknown {
                    Text("no data")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    // Two claims, two lines. The interpunct joined a phase with a measure
                    // of the *estimate* ("Light · 39%"), which reads as equivalence —
                    // "39% light" — and re-creates the score/confidence confusion one
                    // level down, at the touch point. The interpunct now only ever joins
                    // two attributes of the same subject ("84 · Good").
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(segment.phase.title)
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .foregroundStyle(Theme.phase(segment.phase))
                        Text("\(Int((segment.confidence * 100).rounded()))% confident")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            let nearby = data.events(near: date, within: 300)
            if nearby.isEmpty {
                Text("No sound within five minutes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    ForEach(nearby.prefix(3)) { event in
                        // The same object as a History citation — a moment of the night
                        // whose clip plays — one layer lower: this row sits on
                        // `Theme.fieldFill`, so the resolver is told `.field` and measures
                        // the tint it actually paints. It used to hard-code
                        // `Theme.phase(.light).opacity(0.14)` with the label's ink
                        // inherited, which is the one thing a pill may never do.
                        let paint = PillResolver.paint(.chip(.citation(.gold)),
                                                       .field(scheme, contrast: contrast))
                        Button {
                            play(event, in: data)
                        } label: {
                            Label(event.type.capitalized, systemImage: icon(for: event.type))
                                .font(.caption2)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(paint.fill))
                                .overlay {
                                    if let border = paint.border {
                                        Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                                    }
                                }
                                .foregroundStyle(paint.ink)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .fill(Theme.fieldFill(scheme))
        }
    }

    /// The same player as History, inline: a pin tap plays, and transport stays within
    /// reach while the user keeps scrubbing the night.
    @ViewBuilder
    private var clipPlayerCard: some View {
        if let eventID = playback.selectedEventID, let session = selected {
            VStack(spacing: 6) {
                HStack {
                    Spacer()
                    Button {
                        playback.dismissPlayer()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close the player")
                }
                ClipPlayerView(
                    player: playback.player,
                    timer: playback.timer,
                    sessionID: session.id,
                    eventID: eventID,
                    title: playback.loadedTitle ?? "Clip",
                    subtitle: playback.loadedSubtitle ?? "",
                    isPlayerVisible: playback.isPlayerVisible
                )
                if let message = playback.errorMessage {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(Theme.ink(.coral, scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .background {
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(Theme.fieldFill(scheme))
            }
        }
    }

    /// One legend chip. `lineLimit(1)` for the same reason the card title has it: a
    /// wrapping label reports that it fits, and a hyphenated phase name is not a name.
    private func legendChip(_ phase: SleepPhase) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.phase(phase))
                .frame(width: 10, height: 10)
            Text(phase.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .allowsTightening(true)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The estimate's own confidence, under the plot it grades.
    ///
    /// It used to sit in the card header, next to the sleep score: two numbers, two
    /// scales, one baseline — "84 · Good" beside "39% confidence" reads as "84 out of
    /// 100, but only 39% sure". The score says how the night went; this says how sure
    /// the *stage estimate* is. Separated by the whole chart, each number sits with the
    /// thing it describes, and the sentence that explains the difference is one line
    /// below it in `legend`.
    private func confidenceLine(_ data: NightChartData) -> some View {
        let percent = Int((data.summary.averageConfidence * 100).rounded())
        return Text("\(percent)% confident")
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text("Stage estimate: \(percent) percent confident."))
    }

    /// Phase names in one row while they fit, two columns when they do not.
    ///
    /// The `HStack` could not wrap: at AX5 four chips hyphenated exactly like the title
    /// did ("Awake / REM / Li-/ght / Deep" across a 358 pt card). No initials, no second
    /// encoding — the same four chips, two columns.
    private func legend(_ data: NightChartData) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(
                    columns: [GridItem(.flexible(), alignment: .leading),
                              GridItem(.flexible(), alignment: .leading)],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(SleepPhase.estimated, id: \.self) { legendChip($0) }
                }
            } else {
                HStack(spacing: 12) {
                    ForEach(SleepPhase.estimated, id: \.self) { legendChip($0) }
                    Spacer()
                }
            }
            Text("Phases are estimated from movement, not measured. The fill's opacity is the confidence; "
                 + "deep and REM can never be as certain as awake or light, because both look still.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            if !data.gaps.isEmpty {
                Label(
                    gapSentence(data),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func gapSentence(_ data: NightChartData) -> String {
        let total = data.gaps.reduce(0) { $0 + $1.duration }
        return "\(data.gaps.count) recording \(data.gaps.count == 1 ? "gap" : "gaps") "
            + "(\(durationLabel(total))) — those stretches are not sleep."
    }

    // MARK: - Summary

    private func summaryCard(_ data: NightChartData) -> some View {
        let summary = data.summary
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(text: "This night")
                Spacer()
                if summary.coveredSeconds > 0 {
                    Text("of \(durationLabel(summary.coveredSeconds)) covered")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                statTile(.deep, summary)
                statTile(.rem, summary)
                statTile(.light, summary)
                statTile(.awake, summary)
            }

            HStack(spacing: 14) {
                Label("\(summary.burstCount) movement bursts", systemImage: "waveform.path")
                Label("\(data.events.count) sounds", systemImage: "speaker.wave.2")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if summary.longestDeepSeconds > 0 {
                Text("Longest still stretch: \(durationLabel(summary.longestDeepSeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !summary.usesPersonalBaseline {
                Label(
                    "No personal baseline yet — this chart leans on tonight's own stillness and is drawn more cautiously.",
                    systemImage: "person.crop.circle.badge.questionmark"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            if summary.placementChanged {
                Label(
                    "The phone lay much differently than on earlier nights. The stillness baseline was restarted, "
                    + "so this night is compared with itself only.",
                    systemImage: "iphone.gen3.radiowaves.left.and.right"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            if summary.lowSignal {
                Label(
                    "Barely any movement all night (\(summary.burstCount) \(summary.burstCount == 1 ? "burst" : "bursts")). "
                    + "Without movement the sleep cycles are invisible, so these bands are drawn much paler: "
                    + "stillness alone cannot separate deep from REM.",
                    systemImage: "waveform.slash"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            morningNoteRow
        }
        .card()
    }

    private func statTile(_ phase: SleepPhase, _ summary: SleepStageSummary) -> some View {
        // The rendered string is the animation value: it changes on a night switch *and*
        // on a same-night reload, where the session id does not. Its identity is stable
        // (no `.id`), so the content transition can actually run.
        let percent = summary.coveredSeconds > 0
            ? "\(Int((summary.fraction(phase) * 100).rounded()))%"
            : "—"
        return VStack(alignment: .leading, spacing: 3) {
            Text(phase.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(percent)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.phase(phase))
                // Reduce Motion gets a plain crossfade, never a digit roll.
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(Motion.animation(.swap, reduceMotion: reduceMotion),
                           value: percent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background {
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .fill(Theme.fieldFill(scheme))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                        .fill(Theme.phase(phase).opacity(scheme == .dark ? 0.10 : 0.07))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                        .strokeBorder(Theme.hairline(scheme), lineWidth: 1)
                }
        }
    }

    private var morningNoteRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How did it feel?")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(NightSelfReport.allCases, id: \.self) { note in
                    let paint = PillResolver.paint(
                        selfReport == note ? .chip(.selected(.gold)) : .chip(.quiet),
                        .app(scheme, contrast: contrast)
                    )
                    Button {
                        selfReport = selfReport == note ? nil : note
                        if let id = selected?.id {
                            MorningNoteStore.set(selfReport, for: id)
                            // The note lowers confidence, so the chart has to be rebuilt.
                            load(sessionID: id, resetWindow: false)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            if selfReport == note && differentiateWithoutColor {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.bold))
                            }
                            Label(note.title, systemImage: note.icon)
                                .font(.caption2.weight(.medium))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(paint.fill))
                        .overlay {
                            if let border = paint.border {
                                Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                            }
                        }
                        .foregroundStyle(paint.ink)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
    }

    // MARK: - AI findings

    /// Findings are an overlay, never a source: the chart renders without any analysis
    /// at all. A chip jumps to the event it cites; if the clip is gone the jump still
    /// works, because the citation is about the moment, not the file.
    @ViewBuilder
    private func findingsCard(_ data: NightChartData) -> some View {
        if let analysis = stored?.analysis, !analysis.findings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "From the analysis")
                ForEach(analysis.findings.indices, id: \.self) { index in
                    let finding = analysis.findings[index]
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(finding.label).font(.subheadline.weight(.medium))
                            Spacer()
                            Text("\(Int((finding.confidence * 100).rounded()))%")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if let locals = finding.localEventIDs, !locals.isEmpty {
                            // At most four chips, then a count. A finding that cites
                            // twenty events used to demand ~860 pt here, which stretched
                            // the whole page to 862 pt and clipped both screen edges.
                            let pairs = Array(zip(finding.eventIDs, locals).prefix(4))
                            HStack(spacing: 6) {
                                ForEach(pairs, id: \.1) { pair in
                                    let event = data.events.first { $0.id == pair.1 }
                                    let paint = PillResolver.paint(.chip(.finding(.gold)),
                                                                   .app(scheme, contrast: contrast))
                                    Button {
                                        jump(to: pair.1, in: data)
                                    } label: {
                                        Label(
                                            "Event \(pair.0)",
                                            systemImage: event.map { icon(for: $0.type) } ?? "questionmark.circle"
                                        )
                                        .font(.caption2)
                                        .lineLimit(1)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(paint.fill))
                                        .overlay {
                                            if let border = paint.border {
                                                Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                                            }
                                        }
                                        .foregroundStyle(paint.ink)
                                    }
                                    .buttonStyle(.plain)
                                }
                                if locals.count > pairs.count {
                                    Text("+\(locals.count - pairs.count)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
            .card()
        }
    }

    // MARK: - Diagnostics (HealthKit)

    private func diagnosticsCard(_ data: NightChartData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Cross-check")
            if HealthSleepStages.isAvailable {
                Toggle(isOn: Binding(
                    get: { showsHealthOverlay },
                    set: { on in
                        showsHealthOverlay = on
                        if on { Task { await loadHealthOverlay(data) } }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Compare with Apple Health").font(.subheadline)
                        Text("Read-only. Apple's stages come from another device, not from this estimate.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Theme.indigo)
                if let healthMessage {
                    Text(healthMessage).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Label(
                    "Apple Health is compiled in but not enabled in this build: the HealthKit entitlement "
                    + "needs a paid Apple Developer account. The chart works without it.",
                    systemImage: "lock.slash"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var explainerCard: some View {
        DisclosureGroup(isExpanded: $showsExplainer) {
            VStack(alignment: .leading, spacing: 8) {
                Text("This app has a 1 Hz accelerometer and the sounds it heard — no EEG, no heart rate. "
                     + "So the phases are inferred: stillness plus the time of night (deep sleep clusters early, "
                     + "REM later, in ~90-minute cycles). That is real actigraphy, and it is still an estimate.")
                Text("How to use it: read the chart for correlation, not diagnosis. \"I moved a lot and snored "
                     + "heavily at 03:20, then lay still until 06:30\" is a fact. \"You were in REM\" is a guess "
                     + "with a number attached — the number is the fill opacity.")
                Text("Gaps are drawn as gaps. A stretch without data is never smoothed over, and percentages are "
                     + "of the covered time only.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 6)
        } label: {
            Label("How to read this chart", systemImage: "info.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .tint(Theme.indigo)
        .card()
    }

    // MARK: - Loading

    private func load(sessionID: UUID?, resetWindow: Bool) {
        guard let sessionID,
              let session = nights.first(where: { $0.id == sessionID }) ?? sessionManager.currentSession
        else { return }

        // Data state only: no transaction here. The switcher's date and chevrons must
        // land, not animate, and the crossfade lives on the tile text (see `statTile`).
        selectedSessionID = session.id
        isLoading = true
        // After the guard on purpose: an id that resolves to nothing must leave the
        // rendered chart and its pill untouched rather than blank them on the way out.
        scoreState = .pending
        loadError = nil
        healthSegments = []
        healthMessage = nil
        highlightedEventID = nil

        // Captured before the hop: the score's consistency window needs the other
        // nights, and reading the manager from a detached task would make the input
        // depend on whichever thread got there first.
        let history = nights
        Task.detached(priority: .userInitiated) {
            let report = MorningNoteStore.note(for: session.id)
            // 28 000 samples: bucketing is cheap but it is not a view update.
            let prepared = InsightsStore.chartData(for: session, selfReport: report)
            // Read here, not before the hop: the note, the analysis and the chart are the
            // same night's, and committing them separately let an analysis from the newly
            // selected night sit under the previous night's chart for a frame.
            let storedAnalysis = AnalysisStore.load(for: session.id)
            // Scored from the very summary the plot is drawn from, so identity with the
            // chart is structural rather than inferred through a cache read — and no path
            // on this screen can run the estimator a second time. A night with no end has
            // no score at all, which is `.running`, not `.ready(nil)`. The input itself
            // comes from the store, the same function the card and the widget use.
            let score = SleepScore.score(
                InsightsStore.scoreInput(for: session, summary: prepared.summary, history: history)
            )
            let resolved: ScoreState = session.endedAt == nil ? .running : .ready(score)
            await MainActor.run {
                // One commit: the chart, its analysis and the id they belong to land
                // together, so no render can pair one night's analysis with another's
                // chart.
                chart = prepared
                selfReport = report
                stored = storedAnalysis
                storedSessionID = session.id
                scoreState = resolved
                isLoading = false
                if resetWindow {
                    fitWholeNight(prepared)
                } else {
                    clampWindow()
                }
                if let pendingEventID {
                    self.pendingEventID = nil
                    jump(to: pendingEventID, in: prepared)
                }
                if !probeApplied,
                   UserDefaults.standard.bool(forKey: "insights.probe"),
                   let first = prepared.events.first {
                    probeApplied = true
                    jump(to: first.id, in: prepared)
                    // Second flag on purpose: playing a clip is what a tap does, and it
                    // needs a real file — the jump alone does not touch the player.
                    if UserDefaults.standard.bool(forKey: "insights.probePlay") {
                        play(first, in: prepared)
                    }
                }
            }
        }
    }

    private func fitWholeNight(_ data: NightChartData) {
        visibleStart = data.startedAt
        visibleLength = max(60, data.endedAt.timeIntervalSince(data.startedAt))
        selection = nil
    }

    // MARK: - Window control

    private func setLength(_ length: TimeInterval) {
        guard chart != nil else { return }
        let anchor = selection ?? visibleStart.addingTimeInterval(visibleLength / 2)
        let clamped = min(max(length, 600), nightDuration)
        visibleLength = clamped
        centerWindow(on: anchor)
    }

    private func centerWindow(on date: Date) {
        let length = min(visibleLength, nightDuration)
        var start = date.addingTimeInterval(-length / 2)
        start = min(max(start, nightStart), nightEnd.addingTimeInterval(-length))
        visibleStart = start
        visibleLength = length
    }

    private func setWindow(around range: ClosedRange<Date>) {
        let length = min(max(range.upperBound.timeIntervalSince(range.lowerBound), 600), nightDuration)
        visibleLength = length
        centerWindow(on: range.lowerBound.addingTimeInterval(length / 2))
    }

    private func clampWindow() {
        let length = min(max(visibleLength, 600), nightDuration)
        visibleLength = length
        visibleStart = min(max(visibleStart, nightStart), nightEnd.addingTimeInterval(-length))
    }

    private func zoom(by magnification: CGFloat) {
        guard magnification > 0 else { return }
        let target = visibleLength / Double(magnification)
        setLength(target)
    }

    // MARK: - Actions

    private func play(_ event: ChartEvent, in data: NightChartData) {
        guard let session = selected,
              let audio = session.events.first(where: { $0.id == event.id })
        else { return }
        selection = event.time
        Task { await playback.toggle(event: audio) }
    }

    private func jump(to eventID: UUID, in data: NightChartData) {
        guard let event = data.events.first(where: { $0.id == eventID }) else { return }
        highlightedEventID = eventID
        selection = event.time
        setWindow(around: event.time.addingTimeInterval(-300)...event.time.addingTimeInterval(300))
    }

    /// Deep link from History: select the night, then the event. The chart is prepared
    /// off the main thread, so the jump is parked in `pendingEventID` and applied the
    /// moment the chart for that night arrives — no polling loop, no race on a timer.
    private func applyRouterFocus() {
        guard let focus = router.focus else { return }
        if chart?.sessionID != focus.sessionID {
            pendingEventID = focus.eventID
            load(sessionID: focus.sessionID, resetWindow: true)
        } else if let eventID = focus.eventID, let chart {
            jump(to: eventID, in: chart)
        }
    }

    private func loadHealthOverlay(_ data: NightChartData) async {
        healthMessage = "Reading Apple Health…"
        do {
            let segments = try await HealthSleepStages.segments(for: data.startedAt...data.endedAt)
            healthSegments = segments
            healthMessage = segments.isEmpty
                ? "Apple Health has no sleep samples for this night. Nothing to compare."
                : "Apple Health stages are drawn as thin mint ticks."
        } catch {
            showsHealthOverlay = false
            healthSegments = []
            healthMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Small helpers

    private func icon(for type: String) -> String {
        switch type {
        case "snoring": return "waveform"
        case "talking": return "bubble.left"
        case "breathing": return "wind"
        case "noise": return "exclamationmark.triangle"
        default: return "questionmark.circle"
        }
    }

    private func durationLabel(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "<1 min" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
    }
}

/// One of the two night arrows.
///
/// They were two copies of the same styling that had drifted apart: the left circle
/// carried a fill *and* a shadow *and* a hairline, the right one only the fill — so on
/// the light surface one sat flush while the other popped out as a white disc with an
/// edge, 30 pt apart, doing the same job. One view, one style.
///
/// The visual circle stays 36 pt; the target is 44, because this is the only way to
/// reach the other nights with a finger or a switch and 36 pt is under the minimum.
private struct SwitcherChevron: View {
    enum Direction { case newer, older }

    let direction: Direction
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: direction == .newer ? "chevron.left" : "chevron.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink(.indigo, scheme))
                .frame(width: 36, height: 36)
                .background {
                    Circle()
                        .fill(Theme.surface(scheme))
                        .shadow(color: Theme.shadow(scheme), radius: 7, y: 3)
                }
                .overlay {
                    Circle().strokeBorder(Theme.hairline(scheme), lineWidth: 1)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel(direction == .newer ? "Newer night" : "Older night")
    }
}

/// Cross-tab deep links: "show this night/event on the graph" from History.
///
/// `request` changes on every call, even for the same night, so tapping the same chip
/// twice re-centres the chart instead of doing nothing.
@MainActor
final class InsightsRouter: ObservableObject {
    struct Focus: Equatable {
        var sessionID: UUID
        var eventID: UUID?
    }

    @Published private(set) var focus: Focus?
    @Published private(set) var request = UUID()

    func open(sessionID: UUID, eventID: UUID? = nil) {
        focus = Focus(sessionID: sessionID, eventID: eventID)
        request = UUID()
    }
}