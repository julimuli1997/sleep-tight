import Foundation

/// One headline number per analysed night — `0…100`, or an explicit absence.
///
/// The score is a weighted sum of three things this app can actually measure:
/// how long you slept, how uninterrupted it was, and whether the phase mix looks
/// like sleep at all. It is **not** a measurement of sleep quality in the medical
/// sense; the phases themselves are estimated from movement (see
/// `SleepPhaseEstimator`), so the number inherits that humility:
///
/// - **`nil` is a first-class result.** A missing score means "no usable
///   estimate", and the UI renders it as `—` / "No score yet". It is never `0`
///   and never coral: "no data" is not "slept badly".
/// - **Fractions are of *covered* time, never of session length.** A night with
///   three hours of missing recording must not report "50 % deep" for the part
///   that was measured — same rule as the chart summary.
/// - **Only absolute time.** Arithmetic goes through `timeIntervalSince`; there
///   is no calendar, no wall-clock bucketing, no midnight special case. A DST
///   fall-back night is scored on the nine hours it really contained.
/// - **Missing data never scores.** A low-signal night (almost no movement at all)
///   is scored on duration alone: the estimator detects neither phases nor
///   wake-ups there, so a 0 % awake reading is an absence, not a perfect night.
///   Round 1 handed such nights 30 free continuity points, which is what pushed
///   every long-enough real night into the "Excellent" band.
/// - **The UI never computes or repairs a value.** Views consume
///   `SleepScore.score(_:)` and `SleepScore.band(for:)` as-is.
///
/// Deliberately framework-free — no SwiftUI, no CoreMotion — so the arithmetic
/// can be compiled and asserted by `scripts/verify-sleep-score.swift` without a
/// simulator. Keep it that way: a SwiftUI import here would silently remove the
/// only executable proof this formula has.
enum SleepScore {
    /// Bumped when the arithmetic changes meaning. Not persisted anywhere (the
    /// score is derived on demand), so this is documentation for the harness and
    /// for whoever compares two builds — like `SleepPhaseEstimator.version`, but
    /// without a cache to invalidate.
    ///
    /// - 1: duration, continuity and phase balance over every finished night.
    /// - 2: continuity is excluded on low-signal nights (duration alone).
    static let version = 2

    /// What the formula is allowed to see: plain values, no session, no files.
    struct Input {
        var startedAt: Date
        var endedAt: Date?
        var summary: SleepStageSummary?

        init(startedAt: Date, endedAt: Date?, summary: SleepStageSummary?) {
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.summary = summary
        }
    }

    /// Band of the score. The verdict **word** carries the meaning; colour is the
    /// second encoding (same pattern as the hypnogram), so Excellent and Good
    /// deliberately share a colour.
    enum Band: String, CaseIterable, Sendable {
        case excellent
        case good
        case fair
        case low

        var verdictWord: String {
            switch self {
            case .excellent: return "Excellent"
            case .good: return "Good"
            case .fair: return "Fair"
            case .low: return "Low"
            }
        }
    }

    // MARK: - Formula constants

    /// v1 plateaus at eight hours: reaching it scores full marks, oversleeping is
    /// not punished (and not rewarded either). Modelling "too much sleep" is a
    /// later round, if ever.
    static let targetSleepSeconds: TimeInterval = 8 * 3600

    private static let durationWeight = 40.0
    private static let continuityWeight = 30.0
    private static let phaseWeight = 30.0

    /// Awake share at which continuity hits zero. Below `noAwakeAllowance` it is
    /// already full marks — nobody is asleep without brief wake-ups.
    private static let awakeTolerated = 0.05
    private static let awakeZeroAt = 0.25

    /// Phase mix that earns full credit. Both edges exist on purpose: too little
    /// deep sleep is the familiar problem, too much of it (over 25–30 %) is far
    /// more likely an estimator error than a person.
    private static let deepIdeal: ClosedRange<Double> = 0.10...0.25
    private static let remIdeal: ClosedRange<Double> = 0.18...0.30
    /// Credit falls to zero this far *above* each ideal band: deep at 40 %,
    /// REM at 45 %.
    private static let phaseFalloff = 0.15

    /// A night is only scored when at least this share of it was estimated. Below
    /// it the summary describes a minority of the night, and a headline number
    /// would be a claim about time nobody measured.
    private static let minimumCoverage = 0.5

    // MARK: - Score

    /// The night's score, or `nil` when there is nothing honest to report.
    static func score(_ input: Input) -> Int? {
        // A running night has no end. It is not a zero-sleep night; it is not a
        // night yet.
        guard let endedAt = input.endedAt else { return nil }
        let sessionSeconds = endedAt.timeIntervalSince(input.startedAt)
        guard sessionSeconds.isFinite, sessionSeconds > 0 else { return nil }
        guard let summary = input.summary else { return nil }

        // The coverage gate needs a real denominator. A non-finite covered time
        // means the summary is corrupt, not that the night was well covered.
        let covered = summary.coveredSeconds
        guard covered.isFinite, covered > 0 else { return nil }
        guard covered >= sessionSeconds * minimumCoverage else { return nil }

        var weightedSum = 0.0
        var totalWeight = 0.0

        // 1. Duration — sleep, not time in bed.
        let sleepSeconds = covered - summary.seconds(.awake)
        if sleepSeconds.isFinite {
            let share = min(1, max(0, sleepSeconds / targetSleepSeconds))
            weightedSum += durationWeight * (100 * share)
            totalWeight += durationWeight
        }

        // 2. Continuity — how little of the estimated night was awake.
        //
        //    Excluded on a low-signal night (round 2). With almost no movement the
        //    estimator detects neither phases nor wake-ups — every real night so far
        //    read 0.0 % awake — so a perfect continuity score there would be an
        //    artifact of missing data, not a good night. Duration still subtracts any
        //    awake seconds the estimator does claim.
        let awakeFraction = summary.fraction(.awake)
        if !summary.lowSignal, awakeFraction.isFinite {
            let credit = clamp(
                (awakeZeroAt - awakeFraction) / (awakeZeroAt - awakeTolerated),
                0, 1
            )
            weightedSum += continuityWeight * (100 * credit)
            totalWeight += continuityWeight
        }

        // 3. Phase mix — excluded, with the weights renormalised, when actigraphy
        //    cannot support the verdict: a low-signal night (almost no movement at
        //    all) or one that claims no deep and no REM. Grading clock guesses as
        //    if they were phases would be the one thing this score must not do.
        let deepFraction = summary.fraction(.deep)
        let remFraction = summary.fraction(.rem)
        let claimsPhases = (deepFraction + remFraction) > 0
        if !summary.lowSignal, claimsPhases, deepFraction.isFinite, remFraction.isFinite {
            let balance = (
                credit(deepFraction, ideal: deepIdeal, falloff: phaseFalloff)
                    + credit(remFraction, ideal: remIdeal, falloff: phaseFalloff)
            ) / 2
            weightedSum += phaseWeight * (100 * balance)
            totalWeight += phaseWeight
        }

        guard totalWeight > 0 else { return nil }
        let raw = weightedSum / totalWeight
        guard raw.isFinite else { return nil }
        // `.rounded()` is "nearest, halves away from zero" — the documented rule.
        return min(100, max(0, Int(raw.rounded())))
    }

    /// Band for any integer, not just `0…100`: a total function, so a caller can
    /// never fall through to a default that means something else.
    static func band(for score: Int) -> Band {
        switch score {
        case 85...: return .excellent
        case 70...84: return .good
        case 55...69: return .fair
        default: return .low
        }
    }

    // MARK: - Pieces

    /// Credit for one phase's share of covered time: ramps up to the ideal band,
    /// full credit across it, then ramps back down to zero.
    private static func credit(
        _ fraction: Double,
        ideal: ClosedRange<Double>,
        falloff: Double
    ) -> Double {
        if fraction <= 0 { return 0 }
        if fraction < ideal.lowerBound { return fraction / ideal.lowerBound }
        if fraction <= ideal.upperBound { return 1 }
        let zeroAt = ideal.upperBound + falloff
        if fraction >= zeroAt { return 0 }
        return (zeroAt - fraction) / falloff
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }
}
