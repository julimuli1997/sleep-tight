import Foundation

/// One sleep phase as this app can know it: **estimated** from movement.
///
/// There is no EEG in this project, so "deep sleep" here means "the phone lay
/// still, at a time of night when deep sleep is likely". That is why a phase is
/// never stored or shown without its confidence, and why `unknown` is a real
/// value rather than an absence: a recording gap is a fact, and a chart that
/// silently bridges it is a lie generator.
enum SleepPhase: String, Codable, CaseIterable, Sendable {
    case awake
    case light
    case deep
    case rem
    /// No motion data for this stretch: a gap in the recording, not a phase.
    case unknown

    /// Title case for legends and summaries.
    var title: String {
        switch self {
        case .awake: return "Awake"
        case .light: return "Light"
        case .deep: return "Deep"
        case .rem: return "REM"
        case .unknown: return "No data"
        }
    }

    /// Vertical level in the hypnogram. Position is the primary encoding, so the
    /// chart is readable without relying on hue (colour blindness): a phase's
    /// band is where its label sits on the axis.
    var level: Double? {
        switch self {
        case .deep: return 3
        case .light: return 4
        case .rem: return 5
        case .awake: return 6
        case .unknown: return nil
        }
    }

    /// Only the phases the estimator actually claims.
    static let estimated: [SleepPhase] = [.awake, .rem, .light, .deep]

    /// Spoken form, for VoiceOver: "unknown" must not be read as a phase.
    var spoken: String {
        self == .unknown ? "no data" : title.lowercased()
    }
}

/// One continuous stretch of one phase. `confidence` is the honesty requirement:
/// 0 means "nothing is claimed here", 1 would mean a measurement this sensor
/// cannot make — in practice the estimator caps itself well below that.
struct PhaseSegment: Codable, Equatable, Identifiable {
    let start: Date
    let end: Date
    let phase: SleepPhase
    let confidence: Double

    /// Segments never share a start, so the start is a stable identity.
    var id: Date { start }

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// One block of the motion strip. Intensity is normalised **within the night**
/// (the strip answers "was this stretch restless for you, tonight"), which is
/// why it is not comparable between nights; the summary is what compares.
struct MotionBucket: Codable, Equatable, Identifiable {
    let start: Date
    let end: Date
    /// 0…1 within this night's own scale.
    let intensity: Double
    let isBurst: Bool

    var id: Date { start }
}

/// A recording gap, drawn as a gap and named in the UI.
struct ChartGap: Codable, Equatable, Identifiable {
    let start: Date
    let end: Date

    var id: Date { start }
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// One audio event as the chart needs it. It carries the event id only: whether
/// the clip still exists is a fact about the file system, looked up at render
/// time, never frozen into a cache.
struct ChartEvent: Codable, Equatable, Identifiable {
    let id: UUID
    let time: Date
    let type: String
    let durationSeconds: Int
}

/// What the night amounts to, in numbers the UI can print without inventing any.
struct SleepStageSummary: Codable, Equatable {
    /// Keyed by `SleepPhase.rawValue` (a `[SleepPhase: TimeInterval]` would put
    /// the enum in the JSON cache format for no gain).
    var durations: [String: TimeInterval]
    /// Time covered by an estimate. Fractions are of this, never of the session
    /// length: a night with three hours missing must not report "50% deep".
    var coveredSeconds: TimeInterval
    var gapSeconds: TimeInterval
    /// Duration-weighted mean confidence of the estimated part.
    var averageConfidence: Double
    /// False until a personal stillness baseline exists (first nights).
    var usesPersonalBaseline: Bool
    /// The phone's stillness scale differs from the stored baseline — mattress vs
    /// nightstand. The estimate still runs, more humbly, and the UI says so.
    var placementChanged: Bool
    /// Set when the night contains almost no movement at all. Stillness alone then
    /// cannot show sleep cycles, so the phases are computed but drawn much paler and
    /// the UI says why. Measured on a real 7-hour night: 24 155 samples, one burst.
    var lowSignal: Bool
    var eventCounts: [String: Int]
    var burstCount: Int
    var longestDeepSeconds: TimeInterval
    /// Awake stretches long enough to count as a wake-up — each at least
    /// `SleepPhaseEstimator.wakeBoutMinimum` long — taken from the same segments the
    /// chart draws. `nil` means **not counted** (a summary written before v3, or a
    /// degraded night with no estimate), which is not the same as "no wake-ups": the
    /// score excludes the term on `nil` instead of crediting a perfect night.
    var awakeEpisodes: Int? = nil

    func seconds(_ phase: SleepPhase) -> TimeInterval { durations[phase.rawValue] ?? 0 }

    /// Share of *covered* time. Returns 0 when nothing is covered, so callers
    /// cannot print a percentage of a night that has no estimate at all.
    func fraction(_ phase: SleepPhase) -> Double {
        guard coveredSeconds > 0 else { return 0 }
        return seconds(phase) / coveredSeconds
    }
}

/// A learned stillness level, one number per user (per phone placement).
///
/// Stored separately from the sessions because it outlives any single night.
/// `nights` is the number of nights behind the value; below three the estimate
/// says so and renders with reduced confidence.
struct PhaseBaseline: Codable, Equatable {
    /// Median epoch magnitude of a still night, in g deviation from gravity.
    var restingLevel: Double
    var nights: Int
    var updatedAt: Date

    var isPersonal: Bool { nights >= 3 }
}

/// The one-tap morning note. One direction only: it can lower the night's
/// confidence, never raise it — a self-report is not evidence about REM.
enum NightSelfReport: String, Codable, CaseIterable, Sendable {
    case rested
    case restless

    var title: String {
        switch self {
        case .rested: return "Felt rested"
        case .restless: return "Woke often"
        }
    }

    var icon: String {
        switch self {
        case .rested: return "sunrise.fill"
        case .restless: return "arrow.triangle.2.circlepath"
        }
    }
}

/// Everything the chart needs, prepared once per night and cached next to the
/// analysis (`SleepTracker/Insights/<session>.json`), never inside `sessions.json`
/// — that file already carries the raw motion samples.
struct NightChartData: Codable, Equatable {
    let sessionID: UUID
    let startedAt: Date
    let endedAt: Date
    /// Contiguous from `startedAt` to `endedAt`, gaps included as `.unknown`.
    let segments: [PhaseSegment]
    let motion: [MotionBucket]
    let gaps: [ChartGap]
    let events: [ChartEvent]
    let summary: SleepStageSummary
    let estimatorVersion: Int
    /// Session shape at prepare time; a changed session means a stale cache.
    let fingerprint: String
    let generatedAt: Date

    func segment(at date: Date) -> PhaseSegment? {
        segments.first { date >= $0.start && date < $0.end }
    }

    /// Events within `window` seconds of `date`, nearest first — what the scrub
    /// card shows next to the cursor.
    func events(near date: Date, within window: TimeInterval = 300) -> [ChartEvent] {
        events
            .filter { abs($0.time.timeIntervalSince(date)) <= window }
            .sorted { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
    }
}
