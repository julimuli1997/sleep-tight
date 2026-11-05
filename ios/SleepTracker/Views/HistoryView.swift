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
                        HStack {
                            Image(systemName: eventIcon(event.eventType)).foregroundStyle(.indigo)
                            VStack(alignment: .leading) {
                                Text(event.eventType.capitalized).font(.subheadline)
                                Text(event.occurredAt, format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(event.durationSeconds)s").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Session Detail").navigationBarTitleDisplayMode(.inline)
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
}
