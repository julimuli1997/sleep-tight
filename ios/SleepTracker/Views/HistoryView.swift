import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager

    var body: some View {
        NavigationStack {
            List {
                if sessionManager.savedSessions.isEmpty {
                    ContentUnavailableView("No sessions yet", systemImage: "moon.zzz", description: Text("Start recording to track your sleep"))
                } else {
                    ForEach(sessionManager.savedSessions) { session in
                        NavigationLink(destination: SessionDetailView(session: session)) { SessionRowView(session: session) }
                    }
                    .onDelete { indexSet in for index in indexSet { sessionManager.deleteSession(sessionManager.savedSessions[index]) } }
                }
            }
            .navigationTitle("History")
        }
    }
}

struct SessionRowView: View {
    let session: SleepSession

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.startedAt, format: .dateTime.month().day().hour().minute()).font(.headline)
                HStack(spacing: 12) {
                    Label("\(session.events.count)", systemImage: "waveform").font(.caption)
                    Label("\(Int(session.durationMinutes)) min", systemImage: "clock").font(.caption)
                }.foregroundStyle(.secondary)
            }
            Spacer()
            statusBadge(session.status)
        }
    }

    private func statusBadge(_ status: String) -> some View {
        let (text, color): (String, Color) = {
            switch status {
            case "recording": return ("Recording", .red)
            case "recorded", "ready_to_upload": return ("Ready", .orange)
            case "uploaded": return ("Uploaded", .blue)
            case "analyzed": return ("Analyzed", .green)
            default: return (status, .gray)
            }
        }()
        return Text(text).font(.caption2).padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.15)).foregroundStyle(color).clipShape(Capsule())
    }
}

struct SessionDetailView: View {
    let session: SleepSession
    @EnvironmentObject var apiClient: APIClient

    @State private var run: AgentRun?
    @State private var isLoadingRun = false
    @State private var isRunning = false
    @State private var errorMessage: String?
    @State private var previewPayload: JSONValue?
    @StateObject private var playback = ClipPlaybackController()

    private var hasRemoteCopy: Bool { session.remoteID != nil }

    /// Below this the model itself said the evidence is thin, so a 1–10 score
    /// would read as a verdict it did not give. The number is still shown as
    /// "not enough data" instead of a bar the user would misread.
    private var scoreIsMeaningful: Bool { (run?.result?.confidence ?? 0) >= 0.4 }

    var body: some View {
        List {
            Section("Session") {
                LabeledContent("Started", value: session.startedAt.formatted(date: .abbreviated, time: .shortened))
                if let ended = session.endedAt { LabeledContent("Ended", value: ended.formatted(date: .abbreviated, time: .shortened)) }
                LabeledContent("Duration", value: "\(Int(session.durationMinutes)) minutes")
            }
            Section("Detected Events (\(session.events.count))") {
                if session.events.isEmpty {
                    Text("No events detected").foregroundStyle(.secondary)
                } else {
                    ForEach(session.events) { event in
                        Button {
                            Task { await playback.toggle(event: event, session: session, apiClient: apiClient) }
                        } label: {
                            eventRow(event)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            playerSection
            aiSection
        }
        .navigationTitle("Session Detail")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadExistingRun()
            // Warm the cache so the first tap plays immediately instead of
            // waiting on TLS: the plan's <500 ms time-to-play only holds if the
            // bytes are already local.
            if session.remoteID != nil {
                await playback.prefetch(session: session, apiClient: apiClient)
            }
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

    // MARK: - AI summary

    @ViewBuilder
    private var aiSection: some View {
        Section {
            if !hasRemoteCopy {
                Text("Upload this session to the backend before asking the model about it.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if let run {
                if let result = run.result {
                    scoreRow(result)
                    if let summary = result.summary, !summary.isEmpty {
                        Text(summary).font(.callout)
                    }
                    ForEach(result.findings ?? []) { finding in
                        FindingCard(finding: finding) { eventID in
                            playFinding(eventID: eventID, label: finding.label)
                        }
                    }
                    ForEach(result.recommendations ?? [], id: \.self) { recommendation in
                        Label(recommendation, systemImage: "lightbulb").font(.callout)
                    }
                } else if let raw = run.raw, !raw.isEmpty {
                    Text(raw).font(.callout)
                }

                if let error = run.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                if let model = run.model {
                    LabeledContent("Model", value: "\(run.provider ?? "—") · \(model)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let payload = run.payload {
                    NavigationLink("What was sent") {
                        PayloadView(payload: payload, caption: "This is the payload that was sent for this session.")
                    }
                }
            } else if isLoadingRun {
                HStack {
                    Text("Checking for a previous answer…").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
            } else {
                Text("No AI summary yet.").font(.callout).foregroundStyle(.secondary)
            }

            if hasRemoteCopy {
                Button {
                    Task { await analyze() }
                } label: {
                    HStack {
                        Label(run == nil ? "Analyze with AI" : "Ask again", systemImage: "sparkles")
                        if isRunning { Spacer(); ProgressView() }
                    }
                }
                .disabled(isRunning)

                Button {
                    Task { await preview() }
                } label: {
                    Label("Preview what would be sent", systemImage: "doc.text.magnifyingglass")
                }
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("AI Summary")
        } footer: {
            Text("Only the fields enabled in Settings → What gets sent leave this machine.")
        }
    }

    @ViewBuilder
    private func scoreRow(_ result: AgentResult) -> some View {
        if scoreIsMeaningful, let score = result.qualityScore {
            HStack {
                Text("Sleep quality").font(.subheadline)
                Spacer()
                Text("\(score)/10")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(score >= 7 ? .green : (score >= 4 ? .orange : .red))
            }
        } else {
            Label("Not enough evidence for a quality score", systemImage: "questionmark.circle")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func loadExistingRun() async {
        guard let remoteID = session.remoteID, run == nil else { return }
        isLoadingRun = true
        defer { isLoadingRun = false }
        run = try? await apiClient.latestAgentRun(sessionID: remoteID)
    }

    private func analyze() async {
        guard let remoteID = session.remoteID else { return }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            run = try await apiClient.runAgent(sessionID: remoteID)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func preview() async {
        guard let remoteID = session.remoteID else { return }
        errorMessage = nil
        do {
            previewPayload = try await apiClient.previewAgentPayload(sessionID: remoteID)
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
        HStack {
            Image(systemName: playback.isSelected(event) ? "waveform.circle.fill" : eventIcon(event.eventType))
                .foregroundStyle(playback.isSelected(event) ? Color.accentColor : .indigo)
            VStack(alignment: .leading) {
                Text(event.eventType.capitalized).font(.subheadline)
                Text(event.occurredAt, format: .dateTime.hour().minute().second())
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if playback.preparingEventID == event.id {
                ProgressView()
            } else {
                Text("\(event.durationSeconds)s").font(.caption).foregroundStyle(.secondary)
            }
        }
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
                Text("Clips are cached on this device: \(ByteCountFormatter.string(fromByteCount: playback.cachedBytes, countStyle: .file)) of 500 MB.")
            }
        }
    }

    /// A finding cites a remote event id. Prefer the local copy when the session
    /// was recorded here, so replay works without a network.
    private func playFinding(eventID: Int, label: String) {
        guard let remoteSessionID = session.remoteID else { return }
        if let local = session.events.first(where: { $0.remoteID == eventID }) {
            Task { await playback.toggle(event: local, session: session, apiClient: apiClient) }
            return
        }
        Task {
            await playback.playRemote(
                sessionID: remoteSessionID,
                eventID: eventID,
                title: label,
                subtitle: "Event \(eventID)",
                apiClient: apiClient
            )
        }
    }
}

/// One finding as a card. `event_ids` are already validated server-side, so a
/// chip can only ever point at a clip the model was actually shown.
struct FindingCard: View {
    let finding: AgentFinding
    let onPlay: (Int) -> Void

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
            if let ids = finding.eventIds, !ids.isEmpty {
                HStack(spacing: 6) {
                    ForEach(ids, id: \.self) { id in
                        Button {
                            onPlay(id)
                        } label: {
                            Label("Event \(id)", systemImage: "play.fill")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.15))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
