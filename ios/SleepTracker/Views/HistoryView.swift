import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                if sessionManager.savedSessions.isEmpty {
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
                            for index in indexSet { sessionManager.deleteSession(sessionManager.savedSessions[index]) }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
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

    private var statusText: String {
        switch session.status {
        case "recording": return "Recording"
        case "recorded", "ready_to_upload": return "Ready"
        case "uploaded": return "Uploaded"
        case "analyzed": return "Analyzed"
        default: return session.status
        }
    }

    private var statusColor: Color {
        switch session.status {
        case "recording": return Theme.coral
        case "recorded", "ready_to_upload": return Theme.goldInk
        case "uploaded": return Theme.indigo
        case "analyzed": return Theme.mint
        default: return .secondary
        }
    }

    private var statusIcon: String {
        switch session.status {
        case "recording": return "moon.fill"
        case "recorded", "ready_to_upload": return "arrow.up.circle"
        case "uploaded": return "icloud"
        case "analyzed": return "sparkles"
        default: return "moon"
        }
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
                LabeledContent("Duration", value: session.durationLabel)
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
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Session Detail")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.indigo)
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
                .foregroundStyle(playback.isSelected(event) ? Color.accentColor : Theme.indigo)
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
