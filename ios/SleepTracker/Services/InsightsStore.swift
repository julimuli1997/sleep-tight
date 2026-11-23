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

    /// The consistency window — this night plus up to six before it, each between one
    /// and sixteen hours long and no older than a fortnight. See `consistencyWindow`.
    private static let consistencyWindowSize = 7
    private static let consistencyNightMinimum: TimeInterval = 3600
    private static let consistencyNightMaximum: TimeInterval = 16 * 3600
    private static let consistencyLookback: TimeInterval = 14 * 24 * 3600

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

    // MARK: - Sleep score

    /// The night's headline score, or `nil` when there is nothing honest to report.
    ///
    /// Derived, never stored: the score is a few dozen arithmetic operations over a
    /// summary that already exists in the chart cache. A stored copy would be a
    /// second thing to keep in step with the estimator — the same reason the chart
    /// carries `estimatorVersion` instead of trusting old output.
    ///
    /// A finished night whose chart was never opened is prepared here **once** (the
    /// same call the graph makes, writing the same cache). Without that, every
    /// analysed night would read "No score yet" until the user happened to look at
    /// its chart — the number would be missing on exactly the card that shows it.
    ///
    /// Call this once per night view, not from a `body` that re-evaluates per level
    /// update: the first call for an uncached night runs the phase estimator.
    ///
    /// `history` is every session the caller already holds in memory — the score reads
    /// it for the consistency window (this night plus up to six before it). It is a
    /// required argument on purpose: a default of `[]` would let one screen silently
    /// drop the consistency term and print a different number than another screen for
    /// the same night.
    static func score(for session: SleepSession, history: [SleepSession]) -> Int? {
        // The morning note changes the estimate, and the fingerprint is built from
        // it. Reading the note here instead of taking it as an argument means the
        // score can never be computed against a different note than the chart was.
        let report = MorningNoteStore.note(for: session.id)

        let summary: SleepStageSummary?
        if let cached = load(for: session.id),
           cached.estimatorVersion == SleepPhaseEstimator.version,
           cached.fingerprint == fingerprint(for: session, selfReport: report) {
            summary = cached.summary
        } else if session.endedAt != nil {
            summary = chartData(for: session, selfReport: report).summary
        } else {
            // A running night has no end and no score. Preparing a chart for it would
            // churn the cache — its fingerprint changes every second.
            summary = nil
        }

        return SleepScore.score(
            scoreInput(for: session, summary: summary, history: history)
        )
    }

    /// Everything `SleepScore` is allowed to see, assembled from the app's own data:
    /// the session's own window, the cached summary the chart drew, and the morning
    /// note.
    ///
    /// Kept here rather than in the view so there is exactly one place that decides
    /// how a night maps to a score input — the graph screen, the Sleep tab card and
    /// the widget all come through this function, and therefore cannot disagree.
    static func scoreInput(
        for session: SleepSession,
        summary: SleepStageSummary?,
        history: [SleepSession],
        timeZone: TimeZone = .current
    ) -> SleepScore.Input {
        let window = consistencyWindow(for: session, history: history)
        return SleepScore.Input(
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            summary: summary,
            midpointsOfDay: window.compactMap { midpointMinutes(of: $0, timeZone: timeZone) },
            // The same note the chart's fingerprint was built from.
            selfReport: MorningNoteStore.note(for: session.id)
        )
    }

    // MARK: - Consistency window

    /// The nights the consistency term is measured over: **this night first, then up
    /// to six completed nights before it**, newest first.
    ///
    /// Backwards only, and that is the point: a night's score must never change
    /// because a later night was recorded. Regularity is a fact about the week that
    /// led to a night, so two builds (and two screens) agree on a past night forever.
    ///
    /// Nights are dropped from the window when they cannot describe a habit: a
    /// recording shorter than an hour or longer than sixteen (a test night, a phone
    /// left running), a night more than a fortnight older than this one (a gap that
    /// long is not a routine), and the session itself is never counted twice.
    static func consistencyWindow(for session: SleepSession, history: [SleepSession]) -> [SleepSession] {
        guard hasScoreableLength(session) else { return [] }
        let prior = history
            .filter { candidate in
                candidate.id != session.id
                    && hasScoreableLength(candidate)
                    && candidate.startedAt < session.startedAt
                    && session.startedAt.timeIntervalSince(candidate.startedAt) <= consistencyLookback
            }
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(consistencyWindowSize - 1)
        return [session] + prior
    }

    /// A recording that can carry a midpoint: finished, and between one and sixteen
    /// hours long. A five-minute test night and a phone left recording for a day both
    /// have a midpoint that says nothing about a routine.
    private static func hasScoreableLength(_ session: SleepSession) -> Bool {
        guard let endedAt = session.endedAt else { return false }
        let length = endedAt.timeIntervalSince(session.startedAt)
        return length >= consistencyNightMinimum && length <= consistencyNightMaximum
    }

    /// The sleep midpoint as **local-clock minutes of day** (`0..<1440`).
    ///
    /// Minutes of day, not a timestamp: two nights whose midpoints sit either side of
    /// midnight are ten minutes apart, and only an angle can express that (see
    /// `SleepScore`'s circular spread). This is the one place the score's inputs touch
    /// a `Calendar`, and it stays here so the arithmetic needs no time zone.
    static func midpointMinutes(of session: SleepSession, timeZone: TimeZone = .current) -> Double? {
        guard let endedAt = session.endedAt else { return nil }
        let midpoint = session.startedAt.addingTimeInterval(
            endedAt.timeIntervalSince(session.startedAt) / 2
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: midpoint)
        guard let hour = parts.hour, let minute = parts.minute else { return nil }
        return Double(hour) * 60 + Double(minute)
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
        return StableHash.fnv1a(canonical)
    }

    // MARK: - Cache files

    static func directory() -> URL {
        AppPaths.ensure(AppPaths.insights)
    }

    static func url(for sessionID: UUID) -> URL {
        directory().appendingPathComponent("\(sessionID.uuidString).json")
    }

    static func load(for sessionID: UUID) -> NightChartData? {
        JSONFileStore.load(NightChartData.self, from: url(for: sessionID))
    }

    @discardableResult
    static func save(_ data: NightChartData) -> Bool {
        JSONFileStore.save(data, to: url(for: data.sessionID))
    }

    /// Called when a night is deleted. The cache is derived data, but a deleted night
    /// must not leave a readable chart of itself behind.
    static func delete(for sessionID: UUID) {
        JSONFileStore.delete(at: url(for: sessionID))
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
