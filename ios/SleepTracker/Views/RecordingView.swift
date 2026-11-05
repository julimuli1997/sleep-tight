import SwiftUI

struct RecordingView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @EnvironmentObject var apiClient: APIClient

    var body: some View {
        NavigationStack {
            VStack(spacing: 32) {
                Spacer()
                ZStack {
                    Circle().stroke(lineWidth: 4).frame(width: 200, height: 200).foregroundStyle(.tertiary)
                    if sessionManager.isRecording {
                        Circle().fill(.red.opacity(0.15)).frame(width: 180, height: 180).overlay { Circle().stroke(.red, lineWidth: 3).frame(width: 180, height: 180) }
                    }
                    VStack(spacing: 8) {
                        Image(systemName: sessionManager.isRecording ? "stop.circle.fill" : "moon.fill").font(.system(size: 50)).foregroundStyle(sessionManager.isRecording ? .red : .indigo)
                        Text(sessionManager.isRecording ? "Recording" : "Ready").font(.headline).foregroundStyle(.secondary)
                    }
                }
                .onTapGesture { if sessionManager.isRecording { sessionManager.stopSession() } else { Task { await sessionManager.startSession() } } }


                if sessionManager.isRecording {
                    VStack(spacing: 12) {
                        HStack {
                            Label("\(sessionManager.detectedEventCount)", systemImage: "waveform.badge.exclamationmark")
                                .font(.title2.monospacedDigit())
                            Spacer()
                            // The measured value instead of a glyph: this is the level the
                            // microphone is picking up right now, in dBFS.
                            Text("\(dbText(sessionManager.currentLevel)) dB")
                                .font(.title2.monospacedDigit())
                                .foregroundStyle(levelColor(normalizeLevel(sessionManager.currentLevel)))
                            Spacer()
                            Label(levelLabel, systemImage: "speaker.wave.2")
                                .font(.title2.monospacedDigit())
                        }
                        .padding(.horizontal, 40)
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 4).fill(.gray.opacity(0.2)).overlay(alignment: .leading) {
                                let normalized = normalizeLevel(sessionManager.currentLevel)
                                RoundedRectangle(cornerRadius: 4).fill(levelColor(normalized)).frame(width: geo.size.width * normalized)
                            }
                        }.frame(height: 8).padding(.horizontal, 40)
                        gateLine
                    }
                }

                if let lastSession = sessionManager.savedSessions.first, lastSession.status == "ready_to_upload" || sessionManager.uploadStatus != .idle {
                    uploadCard(for: lastSession)
                }
                Spacer()
            }
            .navigationTitle("Sleep").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func uploadCard(for session: SleepSession) -> some View {
        VStack(spacing: 12) {
            switch sessionManager.uploadStatus {
            case .idle:
                if session.status == "ready_to_upload" {
                    VStack(spacing: 8) {
                        Text("Session ready to upload").font(.headline)
                        Text("\(session.events.count) events detected • \(Int(session.durationMinutes)) min").font(.caption).foregroundStyle(.secondary)
                        Button("Upload & Analyze") { Task { await sessionManager.uploadSession(session, apiClient: apiClient) } }.buttonStyle(.borderedProminent).tint(.indigo)
                    }
                }
            case .uploading(let progress):
                VStack(spacing: 8) { ProgressView(value: progress); Text("Uploading... \(Int(progress * 100))%").font(.caption).foregroundStyle(.secondary) }
            case .success:
                Label("Uploaded — analysis started on the backend", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(let msg):
                VStack(spacing: 4) {
                    Label("Upload failed", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    Text(msg).font(.caption).foregroundStyle(.secondary)
                    Button("Retry") { Task { await sessionManager.uploadSession(session, apiClient: apiClient) } }
                }
            }
        }
        .padding().background(.regularMaterial).clipShape(RoundedRectangle(cornerRadius: 16)).padding(.horizontal, 24)
    }

    /// Calibration state and the numbers behind the gate, so the level bar is
    /// not the only feedback: "Quiet" only means something next to the floor.
    @ViewBuilder
    private var gateLine: some View {
        VStack(spacing: 2) {
            if sessionManager.calibrationSecondsRemaining > 0 {
                Label("Calibrating noise floor… \(sessionManager.calibrationSecondsRemaining)s", systemImage: "waveform.badge.mic")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let floor = sessionManager.noiseFloorDb {
                Text("Noise floor \(dbText(floor)) dBFS · gate \(dbText(sessionManager.activeThreshold)) dBFS")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("Gate \(dbText(sessionManager.activeThreshold)) dBFS (fixed)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            // Still visible, but no longer as a walking figure next to the dB value:
            // the accelerometer count is not a level and does not belong in that slot.
            if sessionManager.motionSampleCount > 0 {
                Text("\(sessionManager.motionSampleCount) motion samples")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
            }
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

    private func levelColor(_ value: CGFloat) -> Color {
        if value < 0.4 { return .green }
        if value < 0.7 { return .yellow }
        return .red
    }
}
