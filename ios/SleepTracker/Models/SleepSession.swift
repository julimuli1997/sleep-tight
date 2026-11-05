import Foundation

/// A single detected audio event during a sleep session.
struct AudioEvent: Identifiable, Codable {
    let id: UUID
    let occurredAt: Date
    let durationSeconds: Int
    var eventType: String
    var clipURL: URL?
    var remoteID: Int?
    var transcript: String?

    init(
        id: UUID = UUID(),
        occurredAt: Date,
        durationSeconds: Int = 30,
        eventType: String = "unknown",
        clipURL: URL? = nil,
        remoteID: Int? = nil,
        transcript: String? = nil
    ) {
        self.id = id
        self.occurredAt = occurredAt
        self.durationSeconds = durationSeconds
        self.eventType = eventType
        self.clipURL = clipURL
        self.remoteID = remoteID
        self.transcript = transcript
    }
}

/// A complete sleep session from start to stop.
struct SleepSession: Identifiable, Codable {
    let id: UUID
    let startedAt: Date
    var endedAt: Date?
    var status: String
    var events: [AudioEvent]
    var remoteID: Int?

    init(
        id: UUID = UUID(),
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        status: String = "recording",
        events: [AudioEvent] = [],
        remoteID: Int? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.events = events
        self.remoteID = remoteID
    }

    var durationMinutes: Double {
        guard let ended = endedAt else { return 0 }
        return ended.timeIntervalSince(startedAt) / 60
    }
}
