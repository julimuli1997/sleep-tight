import SwiftUI
import UIKit

struct RecordingView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @EnvironmentObject var apiClient: APIClient
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSchedule = false
    /// Upload card dismissed by the user. Keyed by session id, so a new night (or
    /// a retried upload) brings the card back on its own.
    @State private var dismissedUpload: UUID?

    private var isRecording: Bool { sessionManager.isRecording }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                // The sky the moon lives in: still dust when idle, drifting while
                // the night is live. Faded out before the cards so body text keeps
                // its contrast.
                Starfield(isActive: isRecording)
                    .ignoresSafeArea()
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.34),
                            .init(color: .white.opacity(0), location: 0.58)
                        ], startPoint: .top, endPoint: .bottom)
                    }

                ScrollView {
                    VStack(spacing: 24) {
                        VStack(spacing: 16) {
                            MoonButton(isRecording: isRecording,
                                       level: normalizeLevel(sessionManager.currentLevel)) {
                                toggleRecording()
                            }

                            statusBlock

                            if let issue = startIssue {
                                startIssueCard(issue)
                            }

                            if let notice = sessionManager.missedNightNotice {
                                missedNightCard(notice)
                            }
                        }

                        if isRecording {
                            meterCard
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }

                        uploadSection
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: isRecording)
                }
                // Centres content that is shorter than the viewport, and — unlike a
                // GeometryReader plus minHeight and two Spacers — it does so on the
                // first layout pass. Before, the measured height was taken before
                // the safe area resolved, so the moon sat off centre until the
                // first tap forced a re-layout.
                .defaultScrollAnchor(.center)
                .scrollBounceBehavior(.basedOnSize)
            }
            .navigationTitle("Sleep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // iOS 26 puts every toolbar button in a shared Liquid Glass
                // capsule. The chip already carries its own surface, so two
                // containers stack into a circle around a square — opt out on 26+,
                // keep the plain item on older systems.
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarTrailing) {
                        nightWindowButton
                    }
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        nightWindowButton
                    }
                }
            }
            .sheet(isPresented: $showSchedule) {
                ScheduleSheet()
                    .environmentObject(sessionManager)
            }
            // Coming back from Settings must re-read the permission, otherwise the
            // banner survives a fix the user just made.
            .onAppear { sessionManager.refreshMicrophonePermission() }
            .onChange(of: sessionManager.uploadStatus) { _, status in
                // A new attempt is the user asking again — the dismissal no longer applies.
                if case .uploading = status { dismissedUpload = nil }
            }
            .onChange(of: scenePhase) { _, _ in sessionManager.refreshMicrophonePermission() }
        }
    }

    // MARK: - Why the moon did nothing

    /// A denied microphone is not an exception anywhere in AVFoundation: the
    /// session activates, `record()` returns false, and the screen stays put.
    /// This is the sentence that turns that into an explanation.
    private var startIssue: String? {
        if sessionManager.microphoneDenied {
            return "Microphone access is off — nothing can be recorded."
        }
        return sessionManager.errorMessage
    }

    private func startIssueCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Label(message, systemImage: "mic.slash.fill")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.coral)
            if sessionManager.microphoneDenied {
                Button("Open Settings") { openSystemSettings() }
                    .buttonStyle(SoftButtonStyle())
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(Theme.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        .transition(.opacity)
    }

    /// An armed night that never recorded is not "no data" — it is a broken
    /// promise, and the only honest response is to say so.
    private func missedNightCard(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .transition(.opacity)
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - Status under the moon

    private var statusBlock: some View {
        VStack(spacing: 7) {
            if let plan = sessionManager.armedPlan {
                armedStatus(plan)
            } else if isRecording {
                HStack(spacing: 8) {
                    LiveDot()
                    Text("Listening")
                        .font(.system(.headline, design: .rounded))
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(elapsedText)
                            .font(.system(.subheadline, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Tap the moon to stop")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Tap the moon to start")
                    .font(.system(.headline, design: .rounded))

                Text("It listens for snoring, talking and breathing — the audio never leaves this iPhone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 290)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isRecording)
    }

    /// Armed: the night is booked, nothing is captured yet. The countdown is the
    /// whole point — "armed" without a visible time is a promise nobody can check.
    private func armedStatus(_ plan: NightPlan) -> some View {
        VStack(spacing: 9) {
            Label("Armed \(plan.window.startLabel)–\(plan.window.endLabel)", systemImage: "moon.zzz.fill")
                .font(.system(.headline, design: .rounded))

            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Starts \(countdown(to: plan.start, from: context.date))")
                    .font(.system(.subheadline, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let alarm = plan.alarm {
                Text("Alarm \(clockText(alarm)) · stops early when you get up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // A refused alarm is worth saying out loud: the night still ends at the
            // window's edge, but it will not wake you.
            if let notice = sessionManager.alarmNotice {
                Label(notice, systemImage: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(Theme.coral)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button("Start now") { sessionManager.startNow() }
                    .buttonStyle(SoftButtonStyle())
                Button("Disarm") { sessionManager.disarm() }
                    .buttonStyle(SoftButtonStyle())
            }
        }
    }

    /// 06:45 for an alarm date — local clock, the only reading that matters here.
    private func clockText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func countdown(to deadline: Date, from now: Date) -> String {
        let remaining = Int(deadline.timeIntervalSince(now))
        guard remaining > 0 else { return "any moment now" }
        let hours = remaining / 3600
        let minutes = (remaining % 3600) / 60
        let seconds = remaining % 60
        if hours > 0 { return "in \(hours)h \(minutes)m" }
        if minutes > 0 { return "in \(minutes)m \(seconds)s" }
        return "in \(seconds)s"
    }


    private var elapsedText: String {
        guard let start = sessionManager.currentSession?.startedAt else { return "00:00" }
        let seconds = max(0, Int(Date().timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// One chip, two placements (iOS 26 opts out of the shared glass background).
    private var nightWindowButton: some View {
        NightWindowButton(isArmed: sessionManager.armedPlan != nil) {
            showSchedule = true
        }
    }

    // MARK: - Live meter

    private var meterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(dbText(sessionManager.currentLevel))
                    .font(.system(size: 38, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text("dBFS")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Label("\(sessionManager.detectedEventCount)", systemImage: "waveform")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.indigo)
            }

            meterBar

            HStack {
                Text(levelLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(gateSummary)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            // Honest about truncation: past the cap the night keeps recording but
            // stops producing events, and a frozen counter would look like a bug.
            if sessionManager.eventLimitReached {
                Label("Event limit for this night reached — still recording", systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .card()
    }

    private var meterBar: some View {
        let normalized = normalizeLevel(sessionManager.currentLevel)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))

                Capsule()
                    .fill(Theme.level)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: max(10, geo.size.width * normalized))
                    }
                    .animation(.linear(duration: 0.18), value: normalized)
            }
        }
        .frame(height: 10)
    }

    /// Calibration state and the numbers behind the gate, so the level bar is
    /// not the only feedback: "Quiet" only means something next to the floor.
    private var gateSummary: String {
        if sessionManager.calibrationSecondsRemaining > 0 {
            return "calibrating \(sessionManager.calibrationSecondsRemaining)s"
        }
        if let floor = sessionManager.noiseFloorDb {
            return "floor \(dbText(floor)) · gate \(dbText(sessionManager.activeThreshold))"
        }
        return "gate \(dbText(sessionManager.activeThreshold)) fixed"
    }

    // MARK: - Upload

    @ViewBuilder
    private var uploadSection: some View {
        if let lastSession = sessionManager.savedSessions.first,
           lastSession.id != dismissedUpload,
           lastSession.status == "ready_to_upload" || sessionManager.uploadStatus != .idle {
            uploadCard(for: lastSession)
        }
    }

    private func uploadCard(for session: SleepSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.indigo.opacity(0.12)).frame(width: 40, height: 40)
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.indigo)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(uploadTitle)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    Text("\(session.events.count) \(session.events.count == 1 ? "event" : "events") · \(session.durationLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if session.status != "ready_to_upload", case .success = sessionManager.uploadStatus {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.mint)
                }

                // A failed or partial upload used to sit there until it succeeded.
                // The night is not lost by dismissing it — it stays in History and
                // on disk — so the notice is closable.
                if canDismissUpload {
                    Button {
                        dismissedUpload = session.id
                        sessionManager.clearUploadStatus()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss upload notice")
                }
            }

            switch sessionManager.uploadStatus {
            case .idle:
                if session.status == "ready_to_upload" {
                    Button("Upload & analyze") {
                        Task { await sessionManager.uploadSession(session, apiClient: apiClient) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            case .uploading(let progress):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: progress)
                        .tint(Theme.indigo)
                    Text("Uploading \(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            case .success:
                Label("Uploaded — analysis is running on the backend", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.mint)
            case .partial(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Label(message, systemImage: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.coral)
                    Button("Retry upload") {
                        Task { await sessionManager.uploadSession(session, apiClient: apiClient) }
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }
        }
        .card()
    }

    /// Only the states that block a decision are closable; a running upload is not.
    private var canDismissUpload: Bool {
        switch sessionManager.uploadStatus {
        case .failed, .partial: return true
        default: return false
        }
    }

    private var uploadTitle: String {
        if case .failed = sessionManager.uploadStatus { return "Upload failed" }
        if case .partial = sessionManager.uploadStatus { return "Night uploaded (partial)" }
        if case .uploading = sessionManager.uploadStatus { return "Sending your night" }
        if case .success = sessionManager.uploadStatus { return "Night uploaded" }
        return "Night ready to upload"
    }

    // MARK: - Behaviour

    private func toggleRecording() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        if isRecording {
            sessionManager.stopSession()
        } else if sessionManager.armedUntil != nil {
            // The moon while armed means "just start", not "disarm" — cancelling is
            // its own button, so a stray tap cannot silently lose the night.
            sessionManager.startNow()
        } else if sessionManager.armingEnabled {
            Task { await sessionManager.armSession() }
        } else {
            Task { await sessionManager.startSession() }
        }
    }

    private func dbText(_ value: Float) -> String {
        String(format: "%.0f", value)
    }

    /// Bands are relative to the measured floor once it exists: the gate sits 8 dB
    /// above it, so "Quiet" is exactly the range that will not trigger an event.
    private var levelLabel: String {
        let db = sessionManager.currentLevel
        if let floor = sessionManager.noiseFloorDb {
            if db < floor + 2 { return "Silent" }
            if db < floor + 8 { return "Quiet" }
            if db < floor + 20 { return "Moderate" }
            return "Loud"
        }
        if db < -60 { return "Silent" }
        if db < -35 { return "Quiet" }
        if db < -15 { return "Moderate" }
        return "Loud"
    }

    private func normalizeLevel(_ db: Float) -> CGFloat {
        // Before calibration: fixed -60…0 dBFS scale. Afterwards: floor-6 … +30, so
        // the bar actually moves instead of sitting near zero all night.
        guard let floor = sessionManager.noiseFloorDb else {
            let clamped = max(-60, min(0, db))
            return CGFloat((clamped + 60) / 60)
        }
        let low = floor - 6
        let high = low + 36
        let clamped = max(low, min(high, db))
        return CGFloat((clamped - low) / (high - low))
    }
}

/// Slow blinking dot: "live" without a spinner's urgency.
private struct LiveDot: View {
    @State private var on = false

    var body: some View {
        Circle()
            .fill(Theme.coral)
            .frame(width: 8, height: 8)
            .opacity(on ? 1 : 0.35)
            .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}
