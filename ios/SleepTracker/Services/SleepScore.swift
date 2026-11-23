import Foundation

/// One headline number per analysed night — `0…100`, or an explicit absence.
///
/// **v3: allowance × quality.** The score answers two questions and multiplies
/// them, because a night cannot be better than the sleep it contained:
///
/// ```
/// score     = allowance × quality
/// allowance = 100 × min(1, sleepSeconds / 8 h)      "how much did I sleep"
/// quality   = Σ(wᵢ · creditᵢ) / Σ wᵢ                "how well did it go"  (0…1)
/// ```
///
/// The two halves exist because they fail differently. An additive average let a
/// clean four-hour night read `Good` (v2: 71) — the short half of the night was
/// outvoted by saturated terms. Here four hours cannot exceed an allowance of 50,
/// whatever the rest says. In the other direction, `quality` is the only thing that
/// can pull a full-length night down: 8 h covered with a third of it awake scores
/// 54, not 70.
///
/// **Weights are the *relative* trust in each measure** (sum 70, renormalised over
/// whichever components survive):
///
/// | component | weight | what it measures | where it comes from |
/// | --- | --- | --- | --- |
/// | efficiency | 20 | sleep as a share of *covered* time | `awake` vs `coveredSeconds` |
/// | fragmentation | 15 | awake *episodes* per hour | `awakeEpisodes` (≥ 5 min bouts) |
/// | phases | 15 | deep/REM mix inside its plausible bands | `deep` / `rem` shares |
/// | consistency | 15 | spread of the sleep midpoint across nights | caller's midpoints |
/// | subjective | 5 | the one-tap morning note — **penalty only** | `NightSelfReport` |
///
/// Efficiency outranks the rest because it is the one number actigraphy measures
/// directly (stillness vs movement) rather than infers. Fragmentation and the phase
/// mix are equal at 15: both are estimated, and the phase mix is the weaker of the
/// two (it is capped at 0.60 confidence by `SleepPhaseEstimator`). Consistency is
/// equal again at 15 — it is measured, but it is about the week, not the night.
/// The morning note gets 5 and can only ever subtract, which is the same rule
/// `NightSelfReport` already states: a self-report is not evidence about REM, so it
/// may not raise a number the sensor produced.
///
/// **A full-length night still tops out at 100**, so the `Excellent` band needs
/// ≈ 6.8 h of measured sleep (85 / 100 × 8 h) and a quality above 0.85. That is
/// deliberate: the band table is unchanged from v2 and now means what it says.
///
/// **What this is not.** The phases are estimated from movement
/// (see `SleepPhaseEstimator`), so the number inherits that humility:
///
/// - **`nil` is a first-class result.** A missing score means "no usable
///   estimate", and the UI renders it as `—` / "No score yet". It is never `0`
///   and never coral: "no data" is not "slept badly".
/// - **Fractions are of *covered* time, never of session length.** A night with
///   three hours of missing recording must not report "50 % deep" for the part
///   that was measured — same rule as the chart summary. The *allowance*, however,
///   counts only measured sleep: hours nobody recorded may or may not have been
///   sleep, and this formula refuses to assume either.
/// - **Missing components are excluded, never zeroed.** No episode count, a
///   low-signal night, fewer than three nights of history: the component drops out
///   and the weights renormalise. Zeroing would turn "not measured" into
///   "measured badly", which is the one error this file exists to prevent.
/// - **Only absolute time.** Arithmetic goes through `timeIntervalSince`; there is
///   no calendar in the score, no wall-clock bucketing, no midnight special case. A
///   DST fall-back night is scored on the nine hours it really contained. Consistency
///   is the one circadian measure, so the *caller* hands over clock minutes of day
///   (`InsightsStore` owns the `Calendar`) and the circular arithmetic below never
///   needs a time zone.
/// - **The UI never computes or repairs a value.** Views consume
///   `SleepScore.score(_:)` and `SleepScore.band(for:)` as-is.
///
/// Deliberately framework-free — no SwiftUI, no CoreMotion — so the arithmetic
/// can be compiled and asserted by `scripts/verify-sleep-score.swift` without a
/// simulator. Keep it that way: a SwiftUI import here would silently remove the
/// only executable proof this formula has. The design note is `docs/sleep-score.md`.
enum SleepScore {
    /// Bumped when the arithmetic changes meaning. Not persisted anywhere (the
    /// score is derived on demand), so this is documentation for the harness and
    /// for whoever compares two builds — like `SleepPhaseEstimator.version`, but
    /// without a cache to invalidate.
    ///
    /// - 1: duration, continuity and phase balance over every finished night.
    /// - 2: continuity is excluded on low-signal nights (duration alone).
    /// - 3: duration becomes a multiplicative allowance; efficiency, fragmentation
    ///      (awake episodes), midpoint consistency and the morning note join the
    ///      quality average; sub-15-minute sleeps get no number at all.
    static let version = 3

    /// What the formula is allowed to see: plain values, no session, no files.
    struct Input {
        var startedAt: Date
        var endedAt: Date?
        var summary: SleepStageSummary?
        /// Local-clock minutes of day (`0..<1440`) of the sleep midpoint for **this
        /// night and the nights before it**, this night included. Fewer than three
        /// entries: consistency is excluded rather than guessed. The caller decides
        /// the window (`InsightsStore.consistencyWindow`); the arithmetic below only
        /// needs the numbers.
        var midpointsOfDay: [Double]
        /// The one-tap morning note, if the user left one. Penalty only — see the
        /// weight table above.
        var selfReport: NightSelfReport?

        init(
            startedAt: Date,
            endedAt: Date?,
            summary: SleepStageSummary?,
            midpointsOfDay: [Double] = [],
            selfReport: NightSelfReport? = nil
        ) {
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.summary = summary
            self.midpointsOfDay = midpointsOfDay
            self.selfReport = selfReport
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

    /// One term of the quality average. Raw values are stable strings so a future
    /// breakdown sheet can key copy off them without an ordering assumption.
    enum Component: String, CaseIterable, Sendable {
        case efficiency
        case fragmentation
        case phases
        case consistency
        case subjective
    }

    /// The working, not just the verdict: every component that survived, its credit
    /// `0…1`, its weight, the allowance it was multiplied into, and the result.
    ///
    /// This is what makes the number contestable. A user who disagrees with a score
    /// can ask which term moved, and a reviewer can check a weight without
    /// re-deriving the whole formula. `score(_:)` is `breakdown(_:)?.score`, so the
    /// two can never disagree.
    struct Breakdown {
        struct Part {
            let component: Component
            /// `0…1`. For `.subjective` this is always `0` — the note is a penalty.
            let credit: Double
            let weight: Double
        }

        /// `0…100`: what the night's length allows.
        let allowance: Double
        /// `0…1`: the weighted mean of `parts`. `1` when no component survived —
        /// the night is then graded on length alone.
        let quality: Double
        let parts: [Part]
        /// `allowance × quality`, rounded — identical to `SleepScore.score(_:)`.
        let score: Int

        var band: Band { SleepScore.band(for: score) }
    }

    // MARK: - Formula constants

    /// The duration allowance plateaus at eight hours: reaching it scores full
    /// marks, oversleeping is not punished (and not rewarded either). Modelling
    /// "too much sleep" is a later round, if ever.
    static let targetSleepSeconds: TimeInterval = 8 * 3600

    /// Below this much *measured sleep* there is no number at all. Fifteen minutes:
    /// roughly one estimator dwell (10 min) plus smoothing, so a shorter recording
    /// cannot contain a phase, let alone a night. This is the answer to the
    /// credibility question `docs/PLAN.md` §8.1 left open — a 60-second "night" used
    /// to read `60 · Fair` under v2.
    static let minimumSleepSeconds: TimeInterval = 15 * 60

    private static let efficiencyWeight = 20.0
    private static let fragmentationWeight = 15.0
    private static let phasesWeight = 15.0
    private static let consistencyWeight = 15.0
    private static let subjectiveWeight = 5.0

    /// Sleep as a share of covered time. Full credit at 90 % (the usual clinical
    /// threshold for normal efficiency), none at 60 %.
    private static let efficiencyZeroAt = 0.60
    private static let efficiencyFullAt = 0.90

    /// Awake episodes per hour of covered time. Half an hour's worth of wake-ups
    /// per hour is still full marks — everybody wakes briefly — and four per hour is
    /// a broken night.
    private static let episodesFullAt = 0.5
    private static let episodesZeroAt = 4.0

    /// Phase mix that earns full credit. Both edges exist on purpose: too little
    /// deep sleep is the familiar problem, too much of it (over 25–30 %) is far
    /// more likely an estimator error than a person.
    private static let deepIdeal: ClosedRange<Double> = 0.10...0.25
    private static let remIdeal: ClosedRange<Double> = 0.18...0.30
    /// Credit falls to zero this far *above* each ideal band: deep at 40 %,
    /// REM at 45 %.
    private static let phaseFalloff = 0.15

    /// Spread of the sleep midpoint across nights. Full credit at half an hour,
    /// none at two hours; beyond four hours the circular mean stops being meaningful
    /// and the spread is clamped there.
    private static let spreadFullAtHours = 0.5
    private static let spreadZeroAtHours = 2.0
    private static let maximumSpreadHours = 4.0

    /// A night is only scored when at least this share of it was estimated. Below
    /// it the summary describes a minority of the night, and a headline number
    /// would be a claim about time nobody measured.
    private static let minimumCoverage = 0.5

    private static let minutesPerDay = 1440.0

    // MARK: - Score

    /// The night's score, or `nil` when there is nothing honest to report.
    static func score(_ input: Input) -> Int? {
        breakdown(input)?.score
    }

    /// The score together with the terms that produced it.
    static func breakdown(_ input: Input) -> Breakdown? {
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

        // Sleep, not time in bed. A non-finite awake duration is a corrupt summary:
        // nothing downstream can be trusted, so the night gets no number.
        let sleepSeconds = covered - summary.seconds(.awake)
        guard sleepSeconds.isFinite, sleepSeconds >= minimumSleepSeconds else { return nil }

        let allowance = 100 * clamp(sleepSeconds / targetSleepSeconds, 0, 1)

        var weightedSum = 0.0
        var totalWeight = 0.0
        var parts: [Breakdown.Part] = []

        func add(_ component: Component, weight: Double, credit: Double) {
            guard credit.isFinite else { return }
            let bounded = clamp(credit, 0, 1)
            parts.append(Breakdown.Part(component: component, credit: bounded, weight: weight))
            weightedSum += weight * bounded
            totalWeight += weight
        }

        // 1. Efficiency — sleep as a share of the measured night. Excluded on a
        //    low-signal night (round 2's rule, kept): with almost no movement the
        //    estimator detects no wake-ups at all, so "100 % efficiency" there is an
        //    absence of evidence, not a perfect night.
        if !summary.lowSignal {
            let efficiency = sleepSeconds / covered
            add(
                .efficiency,
                weight: efficiencyWeight,
                credit: (efficiency - efficiencyZeroAt) / (efficiencyFullAt - efficiencyZeroAt)
            )
        }

        // 2. Fragmentation — how often the night broke, independent of how long the
        //    breaks were. `nil` episodes (a cache written before v3, a degraded night)
        //    exclude the term instead of scoring it as zero wakes.
        if !summary.lowSignal, let episodes = summary.awakeEpisodes {
            let hours = covered / 3600
            let perHour = Double(episodes) / max(hours, 0.01)
            add(
                .fragmentation,
                weight: fragmentationWeight,
                credit: (episodesZeroAt - perHour) / (episodesZeroAt - episodesFullAt)
            )
        }

        // 3. Phase mix — excluded when actigraphy cannot support the verdict: a
        //    low-signal night (almost no movement at all) or one that claims no deep
        //    and no REM. Grading clock guesses as if they were phases would be the
        //    one thing this score must not do.
        let deepFraction = summary.fraction(.deep)
        let remFraction = summary.fraction(.rem)
        if !summary.lowSignal, (deepFraction + remFraction) > 0,
           deepFraction.isFinite, remFraction.isFinite {
            let balance = (
                credit(of: deepFraction, ideal: deepIdeal, falloff: phaseFalloff)
                    + credit(of: remFraction, ideal: remIdeal, falloff: phaseFalloff)
            ) / 2
            add(.phases, weight: phasesWeight, credit: balance)
        }

        // 4. Consistency — the circular spread of the sleep midpoint over this night
        //    and up to six before it. Fewer than three nights cannot show a habit, so
        //    the term is excluded (never "perfect" by default).
        if let spread = midpointSpreadHours(input.midpointsOfDay) {
            add(
                .consistency,
                weight: consistencyWeight,
                credit: (spreadZeroAtHours - spread) / (spreadZeroAtHours - spreadFullAtHours)
            )
        }

        // 5. Subjective — penalty only. "Woke often" subtracts, "Felt rested" adds
        //    nothing: the note may lower the number the sensor produced, never raise
        //    it. A `nil` note is not a component at all.
        if input.selfReport == .restless {
            add(.subjective, weight: subjectiveWeight, credit: 0)
        }

        // Nothing but length survived: grade on length alone (v2's low-signal rule).
        let quality = totalWeight > 0 ? weightedSum / totalWeight : 1
        guard quality.isFinite else { return nil }

        let raw = allowance * quality
        guard raw.isFinite else { return nil }
        // `.rounded()` is "nearest, halves away from zero" — the documented rule.
        let score = min(100, max(0, Int(raw.rounded())))
        return Breakdown(allowance: allowance, quality: quality, parts: parts, score: score)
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
        of fraction: Double,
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

    /// Circular standard deviation of clock minutes of day, in hours.
    ///
    /// Minutes of day live on a 24-hour circle: 23:55 and 00:05 are ten minutes
    /// apart, but their linear difference is 1 430 minutes. Converting each minute
    /// to an angle and averaging the unit vectors keeps the two neighbours near each
    /// other — the same reason a "sleep midpoint" is a time of day and not a
    /// timestamp. `sqrt(-2 ln R)` is the circular standard deviation (Mardia), with
    /// `R` the mean resultant length.
    ///
    /// Returns `nil` for fewer than three values (no habit to measure) or any
    /// non-finite value (a corrupt caller), never a fabricated spread.
    private static func midpointSpreadHours(_ minutesOfDay: [Double]) -> Double? {
        guard minutesOfDay.count >= 3 else { return nil }
        var sumCos = 0.0
        var sumSin = 0.0
        for minutes in minutesOfDay {
            guard minutes.isFinite else { return nil }
            let angle = 2 * Double.pi * minutes / minutesPerDay
            sumCos += cos(angle)
            sumSin += sin(angle)
        }
        let count = Double(minutesOfDay.count)
        let resultant = min(1, max(0, (sumCos * sumCos + sumSin * sumSin).squareRoot() / count))
        // Antipodal nights (12 h apart) have no circular mean; call it maximal spread.
        guard resultant > 0 else { return maximumSpreadHours }
        let spread = (-2 * log(resultant)).squareRoot() * (24 / (2 * Double.pi))
        guard spread.isFinite else { return maximumSpreadHours }
        return min(spread, maximumSpreadHours)
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }
}
