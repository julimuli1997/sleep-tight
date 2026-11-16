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

    private enum Mode: String, CaseIterable {
        case nights = "Nights"
        case graph = "Graph"
    }

    @State private var mode: Mode

    init() {
        // Diagnostic only, inert without the flag: `-ui.history graph` opens the graph at
        // launch, because a headless device cannot be tapped into the second segment.
        let wantsGraph = UserDefaults.standard.string(forKey: "ui.history") == "graph"
        _mode = State(initialValue: wantsGraph ? .graph : .nights)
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
                    List {
                        ForEach(sessionManager.savedSessions) { session in
                            NavigationLink(destination: SessionDetailView(session: session)) {
                                SessionRowView(session: session)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                        }
                        .onDelete { indexSet in
                            // Resolve the rows first: every delete removes an element, so
                            // reading `savedSessions[index]` inside the loop deletes the
                            // wrong night as soon as two are selected in one swipe.
                            let doomed = indexSet.compactMap { index in
                                sessionManager.savedSessions.indices.contains(index)
                                    ? sessionManager.savedSessions[index] : nil
                            }
                            var failed = false
                            for session in doomed {
                                sessionManager.deleteSession(session)
                                // Still in the list means the swipe did not take — the
                                // same test for an incomplete purge and for a record the
                                // disk refused.
                                if sessionManager.savedSessions.contains(where: { $0.id == session.id }) {
                                    failed = true
                                }
                            }
                            // A failed swipe is silent by nature: the row simply stays
                            // where it was. For a VoiceOver user that is no feedback at
                            // all, so the error the sighted user sees is spoken too.
                            if failed, let message = sessionManager.storageError {
                                UIAccessibility.post(notification: .announcement, argument: message)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle(mode == .graph ? "Insights" : "History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $mode) {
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
                    .foregroundStyle(Theme.coral)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }
        }
        .padding(.bottom, 40)
    }
}

struct SessionRowView: View {
    let session: SleepSession

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.13))
                    .frame(width: 42, height: 42)
                Image(systemName: statusIcon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(session.startedAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                Text(metaText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            StatusPill(text: statusText, color: statusColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface(colorScheme))
                .shadow(color: Theme.shadow(colorScheme), radius: 10, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.hairline(colorScheme), lineWidth: 1)
        }
    }

    @Environment(\.colorScheme) private var colorScheme

    private var metaText: String {
        let count = session.events.count
        return "\(count) \(count == 1 ? "event" : "events") · \(session.durationLabel)"
    }

    /// Two states and one question, because that is what the data can answer:
    /// recording, recorded, and "has an analysis" (which is not a status — a night can
    /// be re-analysed without changing how it was recorded).
    ///
    /// The question is asked of the **file**, not of `session.analyzedAt`. The timestamp
    /// says an analysis was written once; only the file says one is here. Derived from
    /// the timestamp, a night whose analysis was deleted — or whose backup was restored
    /// without it — reads "Analysed" and then dead-ends in the detail view.
    private var hasAnalysis: Bool { AnalysisStore.exists(for: session.id) }

    private var statusText: String {
        if session.status == "recording" { return "Recording" }
        return hasAnalysis ? "Analyzed" : "Recorded"
    }

    private var statusColor: Color {
        if session.status == "recording" { return Theme.coral }
        return hasAnalysis ? Theme.mint : Theme.goldInk
    }

    private var statusIcon: String {
        if session.status == "recording" { return "moon.fill" }
        return hasAnalysis ? "sparkles" : "waveform"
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(finding.label).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int((finding.confidence * 100).rounded()))%")
                    .font(.caption2)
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
                        .background(Color.accentColor.opacity(citation.isPlayable ? 0.15 : 0.07))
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
    private var hasEvidence: Bool { !session.events.isEmpty || !session.motionSamples.isEmpty }

    /// Below this the model itself said the evidence is thin, so a 1–10 score would
    /// read as a verdict it did not give. The number is still shown as "not enough
    /// data" instead of a bar the user would misread.
    private var scoreIsMeaningful: Bool { (analysis?.confidence ?? 0) >= 0.4 }

    var body: some View {
        List {
            Section("Session") {
                LabeledContent("Started", value: session.startedAt.formatted(date: .abbreviated, time: .shortened))
                if let ended = session.endedAt {
                    LabeledContent("Ended", value: ended.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("Duration", value: session.durationLabel)
                Button {
                    insights.open(sessionID: session.id)
                } label: {
                    Label("View night graph", systemImage: "chart.xyaxis.line")
                }
            }
            Section("Detected Events (\(session.events.count))") {
                if session.events.isEmpty {
                    Text("No events detected").foregroundStyle(.secondary)
                } else {
                    ForEach(session.events) { event in
                        Button {
                            Task { await playback.toggle(event: event) }
                        } label: {
                            eventRow(event)
                        }
                        .buttonStyle(.plain)
                        .disabled(!playback.isPlayable(event))
                    }
                }
            }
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
            // An analysis started from the Sleep tab finishes while this screen is
            // open: refresh instead of showing the state from before it ran.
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
                        onShowOnGraph: { eventID in insights.open(sessionID: session.id, eventID: eventID) }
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
                Button {
                    Task { await analyze() }
                } label: {
                    HStack {
                        Label(analysis == nil ? "Analyze with AI" : "Ask again", systemImage: "sparkles")
                        if isAnalyzing { Spacer(); ProgressView() }
                    }
                }
                .disabled(isAnalyzing)

                Button {
                    preview()
                } label: {
                    Label("Preview what would be sent", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(isAnalyzing)
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("AI Summary")
        } footer: {
            Text("Only the fields enabled in Settings → AI Model → What gets sent leave this iPhone.")
        }
    }

    @ViewBuilder
    private func scoreRow(_ analysis: SessionAnalysis) -> some View {
        if scoreIsMeaningful {
            HStack {
                Text("Sleep quality").font(.subheadline)
                Spacer()
                Text("\(analysis.qualityScore)/10")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(analysis.qualityScore >= 7 ? .green : (analysis.qualityScore >= 4 ? .orange : .red))
            }
        } else {
            Label("Not enough evidence for a quality score", systemImage: "questionmark.circle")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Cited index → local event, paired so the chip can show "Event 3" while opening
    /// the clip by its UUID.
    private func citations(for finding: AnalysisFinding) -> [EventCitation] {
        let locals = finding.localEventIDs ?? []
        return zip(finding.eventIDs, locals).map { pair in
            EventCitation(
                index: pair.0,
                id: pair.1,
                isPlayable: session.events.first { $0.id == pair.1 }.map { playback.isPlayable($0) } ?? false
            )
        }
    }

    private func loadStoredAnalysis() {
        stored = AnalysisStore.load(for: session.id)
        isLoadingAnalysis = false
    }

    private func analyze() async {
        errorMessage = nil
        do {
            _ = try await sessionManager.analyzeSession(session)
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
            let prepared = PayloadBuilder.build(session: session, policy: LocalSettings.policy())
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
                .foregroundStyle(playback.isSelected(event) ? Color.accentColor : Theme.indigo)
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
                Text("\(event.durationSeconds)s").font(.caption).foregroundStyle(.secondary)
            }
        }
        .opacity(playable ? 1 : 0.55)
        .contentShape(Rectangle())
    }

    /// The player appears once something is loaded and stays put while the user
    /// scrolls through findings — navigating must not drop the audio session.
    @ViewBuilder
    private var playerSection: some View {
        if playback.isPlayerVisible {
            Section {
                ClipPlayerView(
                    player: playback.player,
                    timer: playback.timer,
                    title: playback.loadedTitle ?? "Clip",
                    subtitle: playback.loadedSubtitle ?? ""
                )
                if let message = playback.errorMessage {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Replay")
            } footer: {
                Text("Clips are kept on this iPhone: \(ByteCountFormatter.string(fromByteCount: playback.cachedBytes, countStyle: .file)) of 500 MB.")
            }
        }
    }

    private func playFinding(_ eventID: UUID) {
        guard let event = session.events.first(where: { $0.id == eventID }) else { return }
        Task { await playback.toggle(event: event) }
    }
}
