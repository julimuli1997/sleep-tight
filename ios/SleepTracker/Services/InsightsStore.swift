import Foundation

/// Prepared chart data per night, cached beside the analysis.
///
/// `sessions.json` carries the raw motion samples (~28 000 a night) and is written
/// atomically on every change; chart input does not belong in it. The cache lives in
/// `Application Support/SleepTracker/Insights/<session>.json`, is keyed by a
/// fingerprint of the session, and is deleted with the session.
///
/// The personal stillness baseline is the one piece that outlives a night. It is
/// learned once per night (`taughtBy`), so opening the same chart twice cannot drift
/// the thresholds.
enum InsightsStore {
    private static let baselineKey = "insights.baseline.v1"
    private static let taughtKey = "insights.baseline.taught.v1"

    // MARK: - Loading

    /// Cache-first. `recompute` is for the debug affordance in Settings.
    static func chartData(
        for session: SleepSession,
        selfReport: NightSelfReport?,
        recompute: Bool = false
    ) -> NightChartData {
        let fingerprint = fingerprint(for: session, selfReport: selfReport)
        if !recompute,
           let cached = load(for: session.id),
           cached.fingerprint == fingerprint,
           cached.estimatorVersion == SleepPhaseEstimator.version {
            return cached
        }

        let input = input(for: session, selfReport: selfReport)
        let result = SleepPhaseEstimator.estimate(input, baseline: loadBaseline())
        // Teach only after the estimate: a night is evidence, and evidence arrives
        // after the question is asked. Once per session, so a re-opened chart is not
        // a second night of data.
        if let learned = result.learnedBaseline, learned.nights > 0, !hasTaught(session.id) {
            save(baseline: learned, taughtBy: session.id)
        }

        let data = NightChartData(
            sessionID: session.id,
            startedAt: session.startedAt,
            endedAt: input.end,
            segments: result.segments,
            motion: result.motion,
            gaps: result.gaps,
            events: session.events
                .sorted { $0.occurredAt < $1.occurredAt }
                .map { ChartEvent(id: $0.id, time: $0.occurredAt, type: $0.eventType, durationSeconds: $0.durationSeconds) },
            summary: result.summary,
            estimatorVersion: SleepPhaseEstimator.version,
            fingerprint: fingerprint,
            generatedAt: Date()
        )
        // A running night gets a new fingerprint every second; caching it would churn
        // the file for a chart nobody reopens.
        if session.endedAt != nil {
            save(data)
        }
        return data
    }

    // MARK: - Session → estimator input

    static func input(
        for session: SleepSession,
        selfReport: NightSelfReport?
    ) -> SleepPhaseEstimator.Input {
        // An unfinished night ends *now*: the chart shows the recording, not a
        // guessed ending. A finished night ends when it was stopped, even if the
        // motion stream stopped earlier — that tail is a gap and is drawn as one.
        let end = session.endedAt
            ?? session.motionSamples.last?.timestamp
            ?? Date()
        return SleepPhaseEstimator.Input(
            start: session.startedAt,
            end: max(end, session.startedAt),
            samples: session.motionSamples.map {
                .init(time: $0.timestamp, magnitude: $0.magnitude)
            },
            events: session.events.map {
                .init(
                    time: $0.occurredAt,
                    type: $0.eventType,
                    duration: TimeInterval($0.durationSeconds)
                )
            },
            selfReport: selfReport
        )
    }

    // MARK: - Fingerprint

    /// What makes a cached chart stale: a changed session, a changed morning note, or
    /// a new estimator. Deliberately **not** the baseline — a night's chart must not
    /// change because a later night taught a better baseline.
    static func fingerprint(for session: SleepSession, selfReport: NightSelfReport?) -> String {
        let end = session.endedAt ?? session.motionSamples.last?.timestamp ?? Date()
        var canonical = "\(SleepPhaseEstimator.version)|\(session.id.uuidString)|"
        canonical += "\(session.startedAt.timeIntervalSince1970)|\(end.timeIntervalSince1970)|"
        canonical += "\(session.motionSamples.count)|"
        canonical += "\(session.motionSamples.first?.timestamp.timeIntervalSince1970 ?? 0)|"
        canonical += "\(session.motionSamples.last?.timestamp.timeIntervalSince1970 ?? 0)|"
        canonical += "\(session.events.count)|"
        for event in session.events.sorted(by: { $0.occurredAt < $1.occurredAt }) {
            canonical += "\(event.id.uuidString)\(event.occurredAt.timeIntervalSince1970)\(event.eventType);"
        }
        canonical += "|\(selfReport?.rawValue ?? "-")"
        return hash(canonical)
    }

    private static func hash(_ text: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325      // FNV-1a, 64 bit
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01b3
        }
        return String(value, radix: 16)
    }

    // MARK: - Cache files

    static func directory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let url = base.appendingPathComponent("SleepTracker/Insights", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(for sessionID: UUID) -> URL? {
        directory()?.appendingPathComponent("\(sessionID.uuidString).json")
    }

    static func load(for sessionID: UUID) -> NightChartData? {
        guard let url = url(for: sessionID),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(NightChartData.self, from: data)
    }

    @discardableResult
    static func save(_ data: NightChartData) -> Bool {
        guard let url = url(for: data.sessionID),
              let encoded = try? JSONEncoder().encode(data) else { return false }
        return (try? encoded.write(to: url, options: .atomic)) != nil
    }

    /// Called when a night is deleted. The cache is derived data, but a deleted night
    /// must not leave a readable chart of itself behind.
    static func delete(for sessionID: UUID) {
        guard let url = url(for: sessionID) else { return }
        try? FileManager.default.removeItem(at: url)
        var taught = taughtSessions()
        taught.removeAll { $0 == sessionID.uuidString }
        UserDefaults.standard.set(taught, forKey: taughtKey)
    }

    // MARK: - Personal baseline

    static func loadBaseline() -> PhaseBaseline? {
        guard let data = UserDefaults.standard.data(forKey: baselineKey) else { return nil }
        return try? JSONDecoder().decode(PhaseBaseline.self, from: data)
    }

    static func resetBaseline() {
        UserDefaults.standard.removeObject(forKey: baselineKey)
        UserDefaults.standard.removeObject(forKey: taughtKey)
    }

    private static func save(baseline: PhaseBaseline, taughtBy sessionID: UUID) {
        if let data = try? JSONEncoder().encode(baseline) {
            UserDefaults.standard.set(data, forKey: baselineKey)
        }
        var taught = taughtSessions()
        taught.append(sessionID.uuidString)
        // The list only matters for the last few hundred nights, and UserDefaults is
        // not a database.
        if taught.count > 400 { taught.removeFirst(taught.count - 400) }
        UserDefaults.standard.set(taught, forKey: taughtKey)
    }

    private static func hasTaught(_ sessionID: UUID) -> Bool {
        taughtSessions().contains(sessionID.uuidString)
    }

    private static func taughtSessions() -> [String] {
        UserDefaults.standard.stringArray(forKey: taughtKey) ?? []
    }
}
