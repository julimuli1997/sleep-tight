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
                .onTapGesture { if sessionManager.isRecording { sessionManager.stopSession() } else { sessionManager.startSession() } }


                if sessionManager.isRecording {
                    VStack(spacing: 12) {
                        HStack {
                            Label("\(sessionManager.detectedEventCount)", systemImage: "waveform.badge.exclamationmark")
                                .font(.title2.monospacedDigit())
                            Spacer()
                            Label("\(sessionManager.motionSampleCount)", systemImage: "figure.sleep")
                                .font(.title2.monospacedDigit())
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
                Label("Uploaded — ask Hermes to analyze", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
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

    private var levelLabel: String {
        let db = sessionManager.currentLevel
        if db < -60 { return "Silent" }
        if db < -35 { return "Quiet" }
        if db < -15 { return "Moderate" }
        return "Loud"
    }

    private func normalizeLevel(_ db: Float) -> CGFloat {
        let clamped = max(-60, min(0, db))
        return CGFloat((clamped + 60) / 60)
    }

    private func levelColor(_ value: CGFloat) -> Color {
        if value < 0.4 { return .green }
        if value < 0.7 { return .yellow }
        return .red
    }
}
