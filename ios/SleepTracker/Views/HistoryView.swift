import SwiftUI
import UIKit

/// Nights and their graph, in one tab.
///
/// The graph used to own a tab. It answers the same question the list does ("how did
/// last night go?"), so it is a mode of this screen now — and the tab bar has room for
/// Sounds. The switch is a `Picker`, because two views of the same data are a choice,
/// not a navigation step.
struct HistoryView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @EnvironmentObject private var insights: InsightsRouter
    @Environment(\.colorScheme) private var scheme

    private enum Mode: String, CaseIterable {
        case nights = "Nights"
        case graph = "Graph"
    }

    @State private var mode: Mode
    /// True once the user picked a segment themselves. From then on the tab keeps their
    /// choice: the graph-on-open default is applied only while they have not chosen.
    @State private var userChoseMode = false
    /// The batch's own outcome. `sessionManager.storageError` cannot carry it: the next
    /// successful save clears that, and the failure would go silent.
    @State private var deleteNotice: String?
    /// The night whose detail is open.
    ///
    /// The row used to be a `NavigationLink`, which draws the system's disclosure
    /// chevron *outside* the row's label — and the label is the card, so the chevron
    /// floated in the gutter next to it and two layers visibly overlapped. A plain
    /// `Button` plus this state removes the system indicator; the card draws its own
    /// (see `SessionRowView`), which is the only way both can be one shape.
    @State private var openNightID: UUID?

    init() {
        // Diagnostic only, inert without the flag: `-ui.history graph` opens the graph at
        // launch — a headless simulator cannot be tapped into the second segment — and
        // `-ui.history session` opens the newest night's detail, which is the screen a
        // row tap reaches. Nothing is captured or claimed without one of them.
        let wantsGraph = UserDefaults.standard.string(forKey: "ui.history") == "graph"
        _mode = State(initialValue: wantsGraph ? .graph : .nights)
    }

    /// The picker's selection, with the one side effect the default needs: a deliberate
    /// tap is the moment the user overrules the tab's own choice of opening view.
    private var modeBinding: Binding<Mode> {
        Binding(
            get: { mode },
            set: { chosen in
                userChoseMode = true
                mode = chosen
            }
        )
    }

    /// `-ui.history session`: open the newest night's detail on appear. The push is
    /// `navigationDestination(item:)` now (see `openNightID`), so it needs an end-to-end
    /// check — a destination attached in the wrong place fails by doing nothing at all.
    private var opensNewestNight: Bool {
        UserDefaults.standard.string(forKey: "ui.history") == "session"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                if mode == .graph {
                    InsightsContent()
                } else if sessionManager.savedSessions.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 0) {
                        // A failed swipe leaves the row where it was, which is feedback a
                        // sighted user gets for free and nobody else does. The banner is
                        // the same sentence that is spoken, and it lives in the list mode
                        // too — `emptyState` only renders when nothing is left.
                        if let deleteNotice {
                            Label(deleteNotice, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(Theme.ink(.coral, scheme))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 320)
                                .padding(.horizontal, 20)
                                .padding(.bottom, 10)
                                .onTapGesture { self.deleteNotice = nil }
                                .accessibilityAddTraits(.isStaticText)
                        }
                        List {
                        ForEach(sessionManager.savedSessions) { session in
                            Button {
                                openNightID = session.id
                            } label: {
                                SessionRowView(
                                    session: session,
                                    presence: sessionManager.presence(for: session.id)
                                )
                            }
                            .buttonStyle(PressScaleStyle())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                            .accessibilityHint("Opens this night's details")
                        }
                        .onDelete { indexSet in
                            // Resolve the rows first: every delete removes an element, so
                            // reading `savedSessions[index]` inside the loop deletes the
                            // wrong night as soon as two are selected in one swipe.
                            let doomed = indexSet.compactMap { index in
                                sessionManager.savedSessions.indices.contains(index)
                                    ? sessionManager.savedSessions[index] : nil
                            }
                            var failures: [String] = []
                            for session in doomed {
                                sessionManager.deleteSession(session)
                                guard sessionManager.savedSessions.contains(where: { $0.id == session.id })
                                else { continue }
                                // Read the message *now*. A later night that deletes
                                // cleanly sets `storageError` back to nil, so a batch whose
                                // outcome were read afterwards would leave a failed row
                                // with no banner and no announcement at all.
                                failures.append(sessionManager.storageError
                                    ?? "Couldn't delete this night. It is still listed — swipe again.")
                            }
                            guard !failures.isEmpty else {
                                deleteNotice = nil
                                return
                            }
                            // One batch, one message: each row keeps its own reason, the
                            // user gets a single sentence and a single announcement.
                            let message = failures.count == 1
                                ? failures[0]
                                : "Couldn't delete \(failures.count) nights. They are still listed — swipe again."
                            deleteNotice = message
                            UIAccessibility.post(notification: .announcement, argument: message)
                        }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .navigationTitle(mode == .graph ? "Insights" : "History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: modeBinding) {
                        ForEach(Mode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                    .accessibilityLabel("History view")
                }
            }
            // A finding chip in a night's detail asks for the graph: same tab, other mode.
            .onChange(of: insights.request) { _, _ in
                mode = .graph
            }
            // The row's own state decides the push: a `NavigationLink` would draw the
            // system chevron outside the row's label, which is the card.
            .navigationDestination(item: $openNightID) { id in
                if let night = sessionManager.savedSessions.first(where: { $0.id == id }) {
                    SessionDetailView(session: night)
                }
            }
            .onAppear {
                // The tab opens on the graph once there is a night to look at, and on
                // the list while there is none. The launch argument wins, and a choice
                // the user already made is never overruled.
                if !userChoseMode,
                   UserDefaults.standard.string(forKey: "ui.history") == nil,
                   !sessionManager.savedSessions.isEmpty,
                   mode == .nights {
                    mode = .graph
                }
                // See `opensNewestNight`: the sessions are already in memory by the time
                // this view appears, they are read in the manager's init.
                if opensNewestNight, openNightID == nil {
                    openNightID = sessionManager.savedSessions.first?.id
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Theme.violet.opacity(0.20), Theme.violet.opacity(0)],
                                         center: .center, startRadius: 6, endRadius: 62))
                    .frame(width: 130, height: 130)
                Image(systemName: "moon.zzz")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.accent)
            }

            VStack(spacing: 6) {
                Text("No nights yet")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                Text("Tap the moon on the Sleep tab to start your first night.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }

            // An unreadable file is not an empty history. Saying so is the difference
            // between "I never recorded anything" and "my nights are still there".
            if let storageError = sessionManager.storageError {
                Label(storageError, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.ink(.coral, scheme))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }
        }
        .padding(.bottom, 40)
    }
}

struct SessionRowView: View {
    let session: SleepSession
    /// Computed once per list change by the manager — the row must not decode JSON while
    /// it draws, and the weaker claim is the safe default.
    let presence: AnalysisStore.Presence

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Three text runs never share a baseline at accessibility sizes. They did: date,
        // meta and status competed for one 311-pt line, the date got ~30 pt of it, and
        // AX5 rendered "Tue 10. Nov" as one character per line next to a chip that broke
        // as "Re-cord-ed". Stacked, each run gets the full width; the chip is
        // `.fixedSize()` because a truncated status is the one truncation that destroys
        // meaning.
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        statusIcon
                        Text(dateText)
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(timeRangeText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(metaText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        // The chevron sits with the pill, not next to the date: on a
                        // 320-pt column at AX5 the date needs every point it can get, and
                        // "Wed 18. Nov" truncated to "Wed 18...." the moment the arrow
                        // shared that line.
                        HStack(spacing: 8) {
                            StatusPill(text: statusText, role: statusRole)
                                .fixedSize()
                            Spacer(minLength: 0)
                            chevron
                        }
                    }
                    // Aligned with the date, not with the icon: the card reads as one
                    // column of facts under the night's name. Derived from the circle so
                    // the column keeps its alignment once the circle scales up at AX sizes.
                    .padding(.leading, statusCircleSize + 12)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 14) {
                    statusIcon
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dateText)
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            // Yields last: the date losing width is what broke the row.
                            .layoutPriority(1)
                        Text(timeRangeText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(metaText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    StatusPill(text: statusText, role: statusRole)
                        .fixedSize()
                    chevron
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                .fill(Theme.surface(colorScheme))
                .shadow(color: Theme.shadow(colorScheme), radius: 10, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                .strokeBorder(Theme.hairline(colorScheme), lineWidth: 1)
        }
    }

    /// The card's own disclosure indicator. The row is a `Button`, not a
    /// `NavigationLink`, so nothing else would draw one — and the system's version lives
    /// outside the card (see `HistoryView`), which read as two overlapping layers.
    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    /// The row's status circle scales with the text beside it, so the row grows evenly
    /// instead of wrapping around a fixed icon.
    @ScaledMetric(relativeTo: .subheadline) private var statusCircleBase: CGFloat = 42

    private var statusCircleSize: CGFloat { min(max(statusCircleBase, 42), 56) }
    private var statusGlyphSize: CGFloat { (statusCircleSize * 17) / 42 }

    private var statusIcon: some View {
        let paint = PillResolver.paint(statusRole, .app(colorScheme, contrast: contrast))
        return ZStack {
            Circle()
                .fill(paint.fill)
                .frame(width: statusCircleSize, height: statusCircleSize)
            Image(systemName: statusIconName)
                .font(.system(size: statusGlyphSize, weight: .medium))
                .foregroundStyle(paint.ink)
        }
    }

    private var dateText: String {
        session.startedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "00:12–08:03". The row carried only the calendar day, so two nights that both
    /// began on Mon 16. Nov were two identical lines. The window is already on the
    /// session; `metaText` still summarises the length.
    private var timeRangeText: String {
        let start = session.startedAt.formatted(date: .omitted, time: .shortened)
        guard let end = session.endedAt else { return "\(start) · recording" }
        return "\(start)–\(end.formatted(date: .omitted, time: .shortened))"
    }

    private var metaText: String {
        let count = session.events.count
        return "\(count) \(count == 1 ? "event" : "events") · \(session.durationLabel)"
    }

    /// Two states and one question, because that is what the data can answer:
    /// recording, recorded, and "has an analysis" (which is not a status — a night can
    /// be re-analysed without changing how it was recorded).
    ///
    /// The question is answered by `AnalysisStore.presence`, not by
    /// `session.analyzedAt != nil`: the timestamp only records that an analysis was
    /// written once, so a restored backup or a lost file reads "Analysed" and then
    /// dead-ends in the detail view. `unknown` — a file that will not decode — is the
    /// weaker claim too: "Recorded", with the recovery path the detail view already has.
    private var hasAnalysis: Bool { presence == .analyzed }

    private var statusText: String {
        if session.status == "recording" { return "Recording" }
        return hasAnalysis ? "Analyzed" : "Recorded"
    }

    /// The row's status is a *verdict role*, like the score pill: the icon circle and the
    /// capsule then carry the same solved pair instead of two independent tints.
    private var statusRole: PillRole {
        if session.status == "recording" { return .verdict(.live) }
        return hasAnalysis ? .verdict(.good) : .verdict(.fair)
    }

    private var statusIconName: String {
        if session.status == "recording" { return "moon.fill" }
        return hasAnalysis ? "sparkles" : "waveform"
    }
}

/// Press feedback for the night row: a 1 → 0.985 squeeze while the finger is down.
/// The scale is the state change; the spring only smooths the two ends.
struct PressScaleStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(Motion.animation(.press, reduceMotion: reduceMotion),
                       value: configuration.isPressed)
    }
}

/// One finding as a card. The citations were filtered against the payload that was
/// actually sent, and mapped to local event ids, so a chip can only ever point at a
/// clip the model was shown — and only at one that exists on this phone.
struct EventCitation: Identifiable {
    let index: Int
    let id: UUID
    /// The event the citation points at is still on this phone.
    let isPlayable: Bool
}

struct FindingCard: View {
    let finding: AnalysisFinding
    let citations: [EventCitation]
    let onPlay: (UUID) -> Void
    /// Jump to the cited moment on the hypnogram. A citation is about a time, not a
    /// file: it still works after the clip was deleted.
    let onShowOnGraph: (UUID) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(finding.label).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int((finding.confidence * 100).rounded()))%")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text(finding.detail).font(.callout).foregroundStyle(.secondary)
            if !citations.isEmpty {
                // Four chips, then a count: an unbounded row of citations is wider than
                // the screen and SwiftUI stretches the whole row (and the list cell) to
                // its ideal width instead of clipping it.
                let shown = Array(citations.prefix(4))
                HStack(spacing: 6) {
                    ForEach(shown) { citation in
                        let paint = PillResolver.paint(
                            citation.isPlayable ? .chip(.citation(.brand)) : .chip(.quiet),
                            .app(scheme, contrast: contrast)
                        )
                        HStack(spacing: 0) {
                            Button {
                                onPlay(citation.id)
                            } label: {
                                Label("Event \(citation.index)", systemImage: citation.isPlayable ? "play.fill" : "waveform.slash")
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .padding(.leading, 6)
                                    .padding(.trailing, 5)
                                    .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                            .disabled(!citation.isPlayable)

                            Button {
                                onShowOnGraph(citation.id)
                            } label: {
                                Image(systemName: "chart.xyaxis.line")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Show event \(citation.index) on the graph")
                        }
                        // Fill and ink from one call: the chip used to inherit its ink and
                        // tint the system accent underneath it (3.30:1 on the blue).
                        .foregroundStyle(paint.ink)
                        .background(Capsule().fill(paint.fill))
                        .overlay {
                            if let border = paint.border {
                                Capsule().strokeBorder(border, lineWidth: paint.borderWidth)
                            }
                        }
                        .clipShape(Capsule())
                    }
                    if citations.count > shown.count {
                        Text("+\(citations.count - shown.count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct SessionDetailView: View {
    let session: SleepSession
    @EnvironmentObject var sessionManager: SleepSessionManager
    @EnvironmentObject var insights: InsightsRouter
    @Environment(\.colorScheme) private var scheme

    /// What was produced for this night, read from disk. The old version asked the
    /// server for the last agent run; there is no server and no run table any more,
    /// only the analysis file next to the clips.
    @State private var stored: StoredAnalysis?
    @State private var isLoadingAnalysis = true
    @State private var previewPayload: JSONValue?
    @State private var errorMessage: String?
    @StateObject private var playback = ClipPlaybackController()

    private var analysis: SessionAnalysis? { stored?.analysis }
    private var isAnalyzing: Bool { sessionManager.analyzingSessionID == session.id }
    /// The stored copy, not the value this screen was pushed with: a manual transcript
    /// is written into the manager's array, and the row, the payload preview and the
    /// next analysis must all see it without leaving and reopening the night.
    private var liveSession: SleepSession {
        sessionManager.savedSessions.first { $0.id == session.id } ?? session
    }
    private var hasEvidence: Bool { !liveSession.events.isEmpty || !liveSession.motionSamples.isEmpty }

    /// Below this the model itself said the evidence is thin, so a 1–10 score would
    /// read as a verdict it did not give. The number is still shown as "not enough
    /// data" instead of a bar the user would misread.
    private var scoreIsMeaningful: Bool { (analysis?.confidence ?? 0) >= 0.4 }

    var body: some View {
        List {
            Section {
                LabeledContent("Started", value: liveSession.startedAt.formatted(date: .abbreviated, time: .shortened))
                if let ended = liveSession.endedAt {
                    LabeledContent("Ended", value: ended.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("Duration", value: liveSession.durationLabel)
                Button {
                    insights.open(sessionID: liveSession.id)
                } label: {
                    Label("View night graph", systemImage: "chart.xyaxis.line")
                }
            } header: {
                SectionLabel(text: "Session")
            }
            .formSurface()
            Section {
                if liveSession.events.isEmpty {
                    Text("No events detected").foregroundStyle(.secondary)
                } else {
                    ForEach(liveSession.events) { event in
                        Button {
                            Task { await playback.toggle(event: event) }
                        } label: {
                            eventRow(event)
                        }
                        .buttonStyle(.plain)
                        .disabled(!playback.isPlayable(event))
                    }
                }
            } header: {
                SectionLabel(text: "Detected Events (\(liveSession.events.count))")
            }
            .formSurface()
            playerSection
            analysisSection
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Session Detail")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.indigo)
        .task { loadStoredAnalysis() }
        .onChange(of: sessionManager.analyzingSessionID) { _, running in
            // An analysis started from the graph (or automatically) finishes while this
            // screen is open: refresh instead of showing the state from before it ran.
            if running == nil { loadStoredAnalysis() }
        }
        .onDisappear { playback.handleDisappear() }
        .sheet(isPresented: Binding(
            get: { previewPayload != nil },
            set: { if !$0 { previewPayload = nil } }
        )) {
            NavigationStack {
                if let payload = previewPayload {
                    PayloadView(payload: payload, caption: "Nothing was sent. This is exactly what would go to the model with your current settings.")
                }
            }
        }
    }

    // MARK: - Analysis

    @ViewBuilder
    private var analysisSection: some View {
        Section {
            if let analysis {
                scoreRow(analysis)

                Text(analysis.summary).font(.callout)

                ForEach(analysis.findings.indices, id: \.self) { index in
                    let finding = analysis.findings[index]
                    FindingCard(
                        finding: finding,
                        citations: citations(for: finding),
                        onPlay: { eventID in playFinding(eventID) },
                        onShowOnGraph: { eventID in insights.open(sessionID: liveSession.id, eventID: eventID) }
                    )
                }

                ForEach(analysis.recommendations, id: \.self) { recommendation in
                    Label(recommendation, systemImage: "lightbulb").font(.callout)
                }

                LabeledContent("Model", value: analysis.model)
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent(
                    "Analysed",
                    value: analysis.createdAt.formatted(date: .abbreviated, time: .shortened)
                )
                .font(.caption).foregroundStyle(.secondary)

                if let inner = stored.flatMap({ JSONValue.decode(jsonText: $0.payloadJSON) }) {
                    NavigationLink("What was sent") {
                        PayloadView(
                            payload: .object(["untrusted_session_data": inner]),
                            caption: "This is the payload that was sent for this session."
                        )
                    }
                }
            } else if isLoadingAnalysis {
                HStack {
                    Text("Reading the analysis…").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
            } else {
                Text(hasEvidence
                     ? "No analysis yet."
                     : "Nothing to analyse: this night has no events and no movement data.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if hasEvidence {
                // One analysis per night (see `AnalysisOneShot`): a night that already
                // has a stored result is not run again from here. The button that used to
                // say "Ask again" would now come back with the stored result and send
                // nothing, so it is not offered. A *failed* attempt stores nothing, so its
                // retry still finds this button, as does a night never analysed at all.
                if analysis == nil {
                    Button {
                        Task { await analyze() }
                    } label: {
                        HStack {
                            Label("Analyze with AI", systemImage: "sparkles")
                            if isAnalyzing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isAnalyzing)
                }

                Button {
                    preview()
                } label: {
                    Label("Preview what would be sent", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(isAnalyzing)
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(Theme.ink(.coral, scheme))
            }
        } header: {
            SectionLabel(text: "AI Summary")
        } footer: {
            Text("Only the fields enabled in Settings → AI Model → What gets sent leave this iPhone.")
        }
        .formSurface()
    }

    @ViewBuilder
    private func scoreRow(_ analysis: SessionAnalysis) -> some View {
        if scoreIsMeaningful {
            HStack {
                Text("Sleep quality").font(.subheadline)
                Spacer()
                Text("\(analysis.qualityScore)/10")
                    .font(.subheadline.weight(.semibold))
                    // The app's own score (`SleepScore.band`) is mint / goldInk / coral.
                    // This is the *model's* 1–10, a different scale, but painting it with
                    // `.green/.orange/.red` put a traffic light next to a brand that says
                    // it has none — 76 read mint on one screen and 8/10 bright green on
                    // the next. Same bands, brand ink.
                    .foregroundStyle(qualityColor(analysis.qualityScore))
            }
        } else {
            Label("Not enough evidence for a quality score", systemImage: "questionmark.circle")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func qualityColor(_ score: Int) -> Color {
        if score >= 7 { return Theme.ink(.mint, scheme) }
        if score >= 4 { return Theme.ink(.goldInk, scheme) }
        return Theme.ink(.coral, scheme)
    }

    /// Cited index → local event, paired so the chip can show "Event 3" while opening
    /// the clip by its UUID.
    private func citations(for finding: AnalysisFinding) -> [EventCitation] {
        let locals = finding.localEventIDs ?? []
        return zip(finding.eventIDs, locals).map { pair in
            EventCitation(
                index: pair.0,
                id: pair.1,
                isPlayable: liveSession.events.first { $0.id == pair.1 }.map { playback.isPlayable($0) } ?? false
            )
        }
    }

    private func loadStoredAnalysis() {
        stored = AnalysisStore.load(for: liveSession.id)
        isLoadingAnalysis = false
    }

    private func analyze() async {
        errorMessage = nil
        do {
            _ = try await sessionManager.analyzeSession(liveSession)
            loadStoredAnalysis()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Builds the payload exactly the way the real run does, and shows it. Nothing is
    /// sent — this is the one place the user can check the egress rule for themselves.
    private func preview() {
        errorMessage = nil
        do {
            let prepared = PayloadBuilder.build(session: liveSession, policy: LocalSettings.policy())
            guard let inner = JSONValue.decode(object: prepared.json) else {
                throw AnalysisError.payloadEncoding
            }
            previewPayload = .object(["untrusted_session_data": inner])
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func eventIcon(_ type: String) -> String {
        switch type {
        case "snoring": return "waveform"
        case "talking": return "bubble.left"
        case "breathing": return "wind"
        case "noise": return "exclamationmark.triangle"
        default: return "questionmark.circle"
        }
    }

    private func eventRow(_ event: AudioEvent) -> some View {
        let playable = playback.isPlayable(event)
        return HStack {
            Image(systemName: playback.isSelected(event)
                  ? "waveform.circle.fill"
                  : (playable ? eventIcon(event.eventType) : "waveform.slash"))
                // One accent source: the selected clip is marked by the filled glyph,
                // not by a second blue.
                .foregroundStyle(Theme.ink(.indigo, scheme))
            VStack(alignment: .leading) {
                Text(event.eventType.capitalized).font(.subheadline)
                Text(event.occurredAt, format: .dateTime.hour().minute().second())
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if playback.preparingEventID == event.id {
                ProgressView()
            } else if let transcript = event.transcript, !transcript.isEmpty {
                // The audio is gone after one night; the transcript is what is left.
                Text(transcript)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 120, alignment: .trailing)
            } else {
                Text("\(event.durationSeconds)s").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .opacity(playable ? 1 : 0.55)
        .contentShape(Rectangle())
    }

    /// The player appears once something is loaded and stays put while the user
    /// scrolls through findings — navigating must not drop the audio session.
    @ViewBuilder
    private var playerSection: some View {
        if playback.isPlayerVisible, let eventID = playback.selectedEventID {
            Section {
                ClipPlayerView(
                    player: playback.player,
                    timer: playback.timer,
                    sessionID: liveSession.id,
                    eventID: eventID,
                    title: playback.loadedTitle ?? "Clip",
                    subtitle: playback.loadedSubtitle ?? "",
                    isPlayerVisible: playback.isPlayerVisible
                )
                if let message = playback.errorMessage {
                    Text(message).font(.caption).foregroundStyle(Theme.ink(.coral, scheme))
                }
            } header: {
                SectionLabel(text: "Replay")
            } footer: {
                Text("Clips are kept on this iPhone: \(ByteCountFormatter.string(fromByteCount: playback.cachedBytes, countStyle: .file)) of 500 MB.")
            }
            .formSurface()
        }
    }

    private func playFinding(_ eventID: UUID) {
        guard let event = liveSession.events.first(where: { $0.id == eventID }) else { return }
        Task { await playback.toggle(event: event) }
    }
}
