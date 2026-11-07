import Foundation

/// A single detected audio event during a sleep session.
struct AudioEvent: Identifiable, Codable {
    let id: UUID
    let occurredAt: Date
    let durationSeconds: Int
    var eventType: String
    var clipURL: URL?
    /// Legacy: the id this event had on the retired backend. Kept so old
    /// `sessions.json` files keep decoding; nothing writes it any more.
    var remoteID: Int?
    var transcript: String?
    /// Acoustic metrics measured on this phone from `clipURL`. Nil until the clip has
    /// been analysed — the payload simply carries no metrics for that event.
    var features: AudioFeatures?


    init(
        id: UUID = UUID(),
        occurredAt: Date,
        durationSeconds: Int = 30,
        eventType: String = "unknown",
        clipURL: URL? = nil,
        remoteID: Int? = nil,
        transcript: String? = nil,
        features: AudioFeatures? = nil
    ) {
        self.id = id
        self.occurredAt = occurredAt
        self.durationSeconds = durationSeconds
        self.eventType = eventType
        self.clipURL = clipURL
        self.remoteID = remoteID
        self.transcript = transcript
        self.features = features
    }
}

/// A complete sleep session from start to stop.
struct SleepSession: Identifiable, Codable {
    let id: UUID
    let startedAt: Date
    var endedAt: Date?
    var status: String
    var events: [AudioEvent]
    var motionSamples: [MotionSampleData]
    /// Legacy: the id this night had on the retired backend. Kept for decoding old
    /// files; nothing writes it any more.
    var remoteID: Int?
    /// Diagnostics for the armed path: when the night was armed, if it was. Never
    /// sent to the backend — arming is none of the server's business.
    var armedAt: Date?
    /// When this night was analysed on the phone. Cheap enough for a list badge; the
    /// analysis itself lives in `AnalysisStore`, not in this file.
    var analyzedAt: Date?


    init(
        id: UUID = UUID(),
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        status: String = "recording",
        events: [AudioEvent] = [],
        motionSamples: [MotionSampleData] = [],
        remoteID: Int? = nil,
        armedAt: Date? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.events = events
        self.motionSamples = motionSamples
        self.remoteID = remoteID
        self.armedAt = armedAt
    }

    var durationMinutes: Double {
        guard let ended = endedAt else { return 0 }
        return ended.timeIntervalSince(startedAt) / 60
    }

    /// "7h 13m" once a night is longer than an hour, "<1 min" for a night that is
    /// shorter than a minute (a test night, or a recording stopped immediately — "0 min"
    /// reads like a bug rather than a short night).
    var durationLabel: String {
        let minutes = Int(durationMinutes)
        if minutes < 1 { return "<1 min" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
    }
}

/// Accelerometer sample for sleep phase analysis (Phase 3).
struct MotionSampleData: Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let accX: Double
    let accY: Double
    let accZ: Double

    init(id: UUID = UUID(), timestamp: Date, accX: Double, accY: Double, accZ: Double) {
        self.id = id
        self.timestamp = timestamp
        self.accX = accX
        self.accY = accY
        self.accZ = accZ
    }

    /// Deviation from gravity (1G). Higher = more movement.
    var magnitude: Double {
        sqrt(accX * accX + accY * accY + accZ * accZ) - 1.0
    }
}
