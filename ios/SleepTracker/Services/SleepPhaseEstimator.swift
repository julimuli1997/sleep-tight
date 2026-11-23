import Foundation

/// Estimates sleep phases from a 1 Hz accelerometer — nothing else.
///
/// **What this cannot do.** Actigraphy sees stillness and movement; it does not see
/// EEG. Deep sleep and REM are both still, so telling them apart relies on *when*
/// they occur (deep clusters early, REM later, in ~90-minute cycles), not on a
/// measurement. Every segment therefore carries a confidence, deep/REM are capped
/// below the phases that movement can actually support, and the UI renders that
/// confidence instead of hiding it.
///
/// The pipeline is deterministic and side-effect free, so the whole thing runs in a
/// macOS harness without a simulator (`scripts/verify-phase-estimator.swift`):
///
/// 1. bucket 1 Hz samples into 30 s epochs (`mean`, `p95`, burst count, density)
/// 2. learn the night's own stillness level; blend it with a stored personal baseline
/// 3. label epochs awake / light / still against thresholds derived from that level
/// 4. resolve still stretches into deep or REM by night progress and sleep cycles
/// 5. smooth: no phase shorter than 10 minutes (awake: 60 s), transitions merge into
///    their longer neighbour
/// 6. score every surviving segment 0…1 from data density, distance to the decision
///    boundary, duration and how well the personal baseline is established
///
/// Pitfalls the code guards against, explicitly:
/// * **Phone placement changes the magnitude scale.** A resting level far from the
///   stored baseline is treated as a new placement, not as a restless night: the
///   baseline resets and the UI says so.
/// * **A pickup produces one huge spike.** Epoch p95 is winsorised at the night's own
///   99th percentile, so one artefact cannot poison the pass.
/// * **A snore shakes the phone.** A burst that coincides with an audio event and has
///   no sustained movement does not become an awakening. Events never vote a phase
///   into existence; they can only dampen a claim.
/// * **A recording gap is not deep sleep.** Missing epochs become `.unknown`
///   segments and are excluded from the percentage denominators.
enum SleepPhaseEstimator {
    /// Bump when the arithmetic changes: the cache key includes it, so old cached
    /// charts are recomputed instead of silently surviving a fix.
    ///
    /// - 2: low-signal nights, per-segment confidence, wake-run floor.
    /// - 3: the summary counts wake bouts (`awakeEpisodes`). The phases are unchanged,
    ///      but v2 caches decode that field as `nil` — a night would then be scored
    ///      without its fragmentation term purely because its chart was opened
    ///      earlier. Recompute instead of scoring two vintages of the same night
    ///      differently.
    static let version = 3

    static let epochSeconds: TimeInterval = 30
    /// No phase shorter than this survives smoothing. Awake is exempt (a real
    /// awakening is often short) but still has a 60 s floor against one bed shake.
    static let minimumDwell: TimeInterval = 10 * 60
    static let awakeMinimumDwell: TimeInterval = 60
    /// An awake stretch counts as one wake-up from five minutes up: below that it is
    /// a turn-over or a stretch, the thing `awakeMinimumDwell` already refuses to
    /// smooth away but the score should not count as an interruption. Five minutes is
    /// also the usual sleep-medicine threshold for a wake bout.
    static let wakeBoutMinimum: TimeInterval = 5 * 60
    /// Same burst threshold the event detector uses (`|a| - 1 > 0.15`).
    static let burstMagnitude: Double = 0.15
    /// An epoch needs this many samples to count as data at all.
    static let minimumEpochSamples = 5
    /// Below this much data the night gets an "unknown" band instead of a guess.
    static let minimumEpochs = 8
    static let maximumMotionBuckets = 360
    static let cycleSeconds: TimeInterval = 90 * 60
    /// A phase movement can support may claim more than one it cannot.
    static let maximumClaimConfidence = 0.85
    static let maximumStillConfidence = 0.60

    // MARK: - Input / output

    /// Plain values only: no `SleepSession`, no files, no CoreMotion. The mapping
    /// from a session lives in `InsightsStore`, so this file compiles anywhere.
    struct Input {
        struct Sample {
            var time: Date
            /// `|a| - 1`, as measured. May be negative for a very still phone.
            var magnitude: Double
        }

        struct Event {
            var time: Date
            var type: String
            /// A clip covers this much of the night; used only to decide whether an
            /// epoch was audible, never to invent a phase.
            var duration: TimeInterval = 30
        }

        var start: Date
        var end: Date
        var samples: [Sample] = []
        var events: [Event] = []
        /// Optional one-tap morning note. It may lower confidence, never raise it.
        var selfReport: NightSelfReport?

        init(
            start: Date,
            end: Date,
            samples: [Sample] = [],
            events: [Event] = [],
            selfReport: NightSelfReport? = nil
        ) {
            self.start = start
            self.end = end
            self.samples = samples
            self.events = events
            self.selfReport = selfReport
        }
    }

    struct Result {
        var segments: [PhaseSegment]
        var motion: [MotionBucket]
        var gaps: [ChartGap]
        var summary: SleepStageSummary
        /// The baseline this night supports. The caller decides whether to store it
        /// (a night that was never prepared must not teach anything).
        var learnedBaseline: PhaseBaseline?
        var placementChanged: Bool
    }

    // MARK: - Entry point

    static func estimate(_ input: Input, baseline: PhaseBaseline?, now: Date = Date()) -> Result {
        let start = input.start
        let end = max(input.end, input.start)
        let total = end.timeIntervalSince(start)
        let events = input.events.filter { $0.time >= start && $0.time <= end }

        var epochs = makeEpochs(input: input, end: end, events: events)
        let dataEpochs = epochs.filter { $0.count >= minimumEpochSamples }

        guard total >= 120, dataEpochs.count >= minimumEpochs else {
            return degraded(
                start: start,
                end: end,
                events: events,
                baseline: baseline,
                now: now
            )
        }

        // Winsorise p95 at the night's own near-maximum: a phone picked up once
        // produces a multi-g scale spike that would otherwise push a whole epoch —
        // and with it the awake threshold — off the map. 99.5% rather than 99%: with
        // a 30-second epoch grid, one hand is one or two epochs out of hundreds, and
        // a 99th percentile is still the spike itself.
        let p995 = percentile(dataEpochs.map(\.p95).sorted(), 0.995)
        if p995 > 0 {
            for index in epochs.indices {
                epochs[index].p95 = min(epochs[index].p95, max(p995, 0.02))
            }
        }

        // "Your stillness" is the stillest fifth of the night, not its middle: a
        // night that is 50% movement has a median that describes the movement. Using
        // the median here raised the resting level by 4x on a mixed night and made
        // every later threshold too generous.
        let tonight = percentile(
            epochs.filter { $0.count >= minimumEpochSamples }.map(\.mean).sorted(),
            0.20
        )
        var resting = tonight
        var nights = 1
        var placementChanged = false
        if let baseline, baseline.restingLevel > 0, baseline.nights > 0 {
            let ratio = tonight / baseline.restingLevel
            if ratio >= 0.35 && ratio <= 2.8 {
                // Nights are weighted like a running mean with a cap: the fifth night
                // and the fiftieth both move the level, neither redefines it.
                let weight = min(Double(baseline.nights), 5)
                resting = (baseline.restingLevel * weight + tonight) / (weight + 1)
                nights = min(baseline.nights + 1, 30)
            } else {
                // A phone moved from the mattress to the nightstand changes the scale
                // by more than any sleeper does. Reset instead of averaging two devices.
                placementChanged = true
            }
        }

        let restingLevel = max(resting, 0.01)
        let stillLevel = min(max(restingLevel * 2.0, 0.015), 0.10)
        let lightLevel = min(max(restingLevel * 8.0, 0.12), 0.45)

        classify(&epochs, stillLevel: stillLevel, lightLevel: lightLevel)
        resolveStill(&epochs, start: start, total: total)
        var runs = makeRuns(epochs: epochs, start: start, end: end)
        runs = smooth(runs)

        let baselineFactor: Double
        if nights >= 3 {
            baselineFactor = 1.0
        } else if nights == 2 {
            baselineFactor = 0.85
        } else {
            baselineFactor = 0.70
        }

        // A night with almost no movement has almost no evidence: sleep cycles show up
        // as movement, and without them deep and REM are pure clock. Measured on a real
        // 7-hour night: 24 155 samples, one burst, "deep 49 %". The phases stay — they
        // are the best reading of stillness — but at 60 % of the confidence.
        let hours = total / 3600
        let bursts = epochs.reduce(0) { $0 + $1.bursts }
        let lowSignal = hours >= 2 && Double(bursts) / max(hours, 0.01) < 3
        let signalFactor = lowSignal ? 0.60 : 1.0

        var segments: [PhaseSegment] = []
        var gaps: [ChartGap] = []
        for (index, run) in runs.enumerated() {
            guard let phase = run.phase else {
                segments.append(PhaseSegment(start: run.start, end: run.end, phase: .unknown, confidence: 0))
                if run.duration >= 60 {
                    gaps.append(ChartGap(start: run.start, end: run.end))
                }
                continue
            }
            let overlapping = epochs.filter {
                $0.count >= minimumEpochSamples
                    && $0.start < run.end
                    && $0.end > run.start
            }
            let nearGap = (index > 0 && runs[index - 1].phase == nil)
                || (index + 1 < runs.count && runs[index + 1].phase == nil)
            let value = confidence(
                phase: phase,
                run: run,
                epochs: overlapping,
                stillLevel: stillLevel,
                lightLevel: lightLevel,
                baselineFactor: baselineFactor * signalFactor,
                nearGap: nearGap,
                selfReport: input.selfReport
            )
            segments.append(PhaseSegment(start: run.start, end: run.end, phase: phase, confidence: value))
        }

        let summary = summarise(
            segments: segments,
            events: events,
            epochs: epochs,
            nights: nights,
            placementChanged: placementChanged,
            lowSignal: lowSignal
        )
        let learned = PhaseBaseline(restingLevel: resting, nights: nights, updatedAt: now)

        return Result(
            segments: segments,
            motion: motionBuckets(epochs),
            gaps: gaps,
            summary: summary,
            learnedBaseline: learned,
            placementChanged: placementChanged
        )
    }

    // MARK: - Epochs

    private struct Epoch {
        var start: Date
        var end: Date
        var count: Int = 0
        var mean: Double = 0
        var p95: Double = 0
        var bursts: Int = 0
        var nearbyEvent = false
        var label: Label = .gap
        /// Set only for a still epoch that was resolved to deep or REM.
        var resolved: SleepPhase?
    }

    private enum Label {
        case awake
        case light
        case still
        case gap
    }

    private static func makeEpochs(input: Input, end: Date, events: [Input.Event]) -> [Epoch] {
        let total = end.timeIntervalSince(input.start)
        guard total > 0 else { return [] }
        let count = max(1, Int(ceil(total / epochSeconds)))
        var buckets = Array(repeating: [Double](), count: count)

        for sample in input.samples {
            let offset = sample.time.timeIntervalSince(input.start)
            guard offset >= 0, offset < total else { continue }
            let index = min(count - 1, Int(offset / epochSeconds))
            // Clamp the sample, not just the epoch statistic: a 4 g spike is an
            // artefact of a hand, a 6 g one is not more of a sleeper.
            buckets[index].append(min(max(sample.magnitude, 0), 4))
        }

        return (0..<count).map { index in
            let start = input.start.addingTimeInterval(Double(index) * epochSeconds)
            let epochEnd = min(start.addingTimeInterval(epochSeconds), end)
            let values = buckets[index].sorted()
            var epoch = Epoch(start: start, end: epochEnd, count: values.count)
            if !values.isEmpty {
                // Trimmed mean: one sample out of thirty cannot lift the epoch into
                // "moving". Without this a single 4 g pickup sample reads as a mean of
                // 0.13 — above the restless band — and one hand on the bed becomes a
                // wake-up. The full set is still used for p95 and the burst count.
                let trimmed = values.count >= 10 ? values.dropLast() : values[...]
                epoch.mean = trimmed.reduce(0, +) / Double(trimmed.count)
                epoch.p95 = percentile(values, 0.95)
                epoch.bursts = values.filter { $0 > burstMagnitude }.count
            }
            // "Shared disturbance": movement while something audible was happening is
            // more likely the bed or the room than a change of sleep phase.
            epoch.nearbyEvent = events.contains { event in
                event.time <= epoch.start.addingTimeInterval(epochSeconds + 30)
                    && event.time.addingTimeInterval(event.duration) >= epoch.start.addingTimeInterval(-30)
            }
            return epoch
        }
    }

    private static func classify(_ epochs: inout [Epoch], stillLevel: Double, lightLevel: Double) {
        for index in epochs.indices {
            guard epochs[index].count >= minimumEpochSamples else {
                epochs[index].label = .gap
                continue
            }
            let epoch = epochs[index]
            let burstRate = Double(epoch.bursts) / Double(max(epoch.count, 1))
            // Awake needs *sustained* movement: either the epoch's average level is
            // above the restless band, or most of its samples are moving. One sharp
            // spike is not a wake-up — a snore, a passing car or a hand on the bed all
            // produce one, and none of them mean the sleeper opened their eyes.
            let sustained = epoch.mean >= lightLevel || burstRate >= 0.25
            let shake = epoch.p95 >= lightLevel * 2
            var label: Label
            if sustained {
                label = .awake
            } else if shake {
                // A hard shake without sustained movement is a shared disturbance when
                // something audible was happening (the snorer next to you, or you).
                label = epoch.nearbyEvent ? .light : .awake
            } else if epoch.p95 >= stillLevel * 2 || epoch.mean >= stillLevel || burstRate >= 0.08 {
                label = .light
            } else {
                label = .still
            }
            epochs[index].label = label
        }
    }

    /// Stillness is not a phase. Deep and REM are both still; only the clock tells
    /// them apart, and only weakly.
    private static func resolveStill(_ epochs: inout [Epoch], start: Date, total: TimeInterval) {
        guard let onsetIndex = epochs.firstIndex(where: { $0.label == .light || $0.label == .still }) else {
            return
        }
        let onset = epochs[onsetIndex].start
        for index in epochs.indices where epochs[index].label == .still {
            let epoch = epochs[index]
            let sinceOnset = epoch.start.timeIntervalSince(onset)
            let progress = total > 0 ? epoch.start.timeIntervalSince(start) / total : 0
            let cycle = sinceOnset / cycleSeconds
            let inCycle = sinceOnset.truncatingRemainder(dividingBy: cycleSeconds) / cycleSeconds

            let phase: SleepPhase
            if sinceOnset < 10 * 60 {
                // Falling asleep is not stage-3 sleep; the 10-minute dwell would merge
                // this into the following run anyway, but do not claim it in the first
                // place.
                phase = .light
            } else if cycle < 2 && inCycle < 0.55 {
                phase = .deep
            } else if progress < 0.5 {
                phase = .deep
            } else if cycle >= 2 && inCycle >= 0.55 {
                phase = .rem
            } else if progress > 0.75 {
                phase = .rem
            } else {
                phase = .light
            }
            epochs[index].resolved = phase == .light ? nil : phase
            if phase == .light { epochs[index].label = .light }
        }
    }

    // MARK: - Runs and smoothing

    private struct Run {
        var start: Date
        var end: Date
        var phase: SleepPhase?

        var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
    }

    private static func makeRuns(epochs: [Epoch], start: Date, end: Date) -> [Run] {
        var runs: [Run] = []
        for epoch in epochs {
            let phase = phase(of: epoch)
            if var last = runs.last, last.phase == phase {
                last.end = epoch.end
                runs[runs.count - 1] = last
            } else {
                runs.append(Run(start: epoch.start, end: epoch.end, phase: phase))
            }
        }
        guard !runs.isEmpty else {
            return [Run(start: start, end: end, phase: nil)]
        }
        // A session can start before the first sample and end after the last one;
        // both are gaps, not phases.
        if runs[0].start > start {
            runs.insert(Run(start: start, end: runs[0].start, phase: nil), at: 0)
        }
        if let lastEnd = runs.last?.end, lastEnd < end {
            runs.append(Run(start: lastEnd, end: end, phase: nil))
        }
        return coalesce(runs)
    }

    private static func phase(of epoch: Epoch) -> SleepPhase? {
        switch epoch.label {
        case .gap: return nil
        case .awake: return .awake
        case .light: return .light
        case .still: return epoch.resolved ?? .deep
        }
    }

    private static func minimumDwell(for phase: SleepPhase?) -> TimeInterval {
        guard let phase else { return 0 }
        return phase == .awake ? awakeMinimumDwell : minimumDwell
    }

    /// Merges runs that are too short to be a phase into the longer neighbour.
    /// Repeat until stable: a merge can orphan the run next to it.
    private static func smooth(_ runs: [Run]) -> [Run] {
        var runs = runs
        var iterations = 0
        while iterations < 400, runs.count > 2 {
            iterations += 1
            var victim: Int?
            var shortest = Double.greatestFiniteMagnitude
            for index in runs.indices where index > 0 && index < runs.count - 1 {
                guard let phase = runs[index].phase else { continue }
                guard runs[index].duration < minimumDwell(for: phase) else { continue }
                if runs[index].duration < shortest {
                    shortest = runs[index].duration
                    victim = index
                }
            }
            guard let victim else { break }

            let left = runs[victim - 1]
            let right = runs[victim + 1]
            if left.phase == nil && right.phase == nil {
                // Short data island between two gaps: it cannot be a phase, but it is
                // also not a gap. Keep it; the next candidate wins.
                break
            }
            if left.phase == nil {
                runs[victim + 1].start = runs[victim].start
            } else if right.phase == nil {
                runs[victim - 1].end = runs[victim].end
            } else if left.duration >= right.duration {
                runs[victim - 1].end = runs[victim].end
            } else {
                runs[victim + 1].start = runs[victim].start
            }
            runs.remove(at: victim)
            runs = coalesce(runs)
        }
        return runs
    }

    private static func coalesce(_ runs: [Run]) -> [Run] {
        var merged: [Run] = []
        for run in runs {
            if var last = merged.last, last.phase == run.phase {
                last.end = run.end
                merged[merged.count - 1] = last
            } else {
                merged.append(run)
            }
        }
        return merged
    }

    // MARK: - Confidence

    private static func confidence(
        phase: SleepPhase,
        run: Run,
        epochs: [Epoch],
        stillLevel: Double,
        lightLevel: Double,
        baselineFactor: Double,
        nearGap: Bool,
        selfReport: NightSelfReport?
    ) -> Double {
        guard !epochs.isEmpty else { return 0.05 }
        let density = epochs.map { min(1, Double($0.count) / epochSeconds) }.reduce(0, +) / Double(epochs.count)
        // Named `separationCredit`, not `separation`: a local of the same name shadows
        // the function it calls, which older toolchains resolved and current ones
        // reject outright. Same value, compiles everywhere.
        let separationCredit = epochs.map { separation($0, phase: phase, stillLevel: stillLevel, lightLevel: lightLevel) }
            .reduce(0, +) / Double(epochs.count)
        let durationFactor = min(1, run.duration / 1200)

        var value = 0.40 * density + 0.35 * separationCredit + 0.25 * durationFactor
        value *= baselineFactor
        if nearGap { value *= 0.85 }
        if selfReport == .restless { value *= 0.85 }

        let cap = (phase == .deep || phase == .rem) ? maximumStillConfidence : maximumClaimConfidence
        return min(cap, max(0.05, value))
    }

    /// How far this epoch sat from the decision boundary, 0…1. A decision taken just
    /// off the threshold is not worth the same as one taken in the middle of a band.
    private static func separation(
        _ epoch: Epoch,
        phase: SleepPhase,
        stillLevel: Double,
        lightLevel: Double
    ) -> Double {
        switch phase {
        case .awake:
            return clamp((max(epoch.p95, epoch.mean) - lightLevel) / max(lightLevel, 0.05))
        case .light:
            let band = max(lightLevel - stillLevel, 0.01)
            let distance = min(abs(epoch.mean - stillLevel), abs(epoch.mean - lightLevel))
            return clamp(distance / band * 2)
        case .deep, .rem:
            return clamp((stillLevel - epoch.mean) / max(stillLevel, 0.01) * 2)
        case .unknown:
            return 0
        }
    }

    // MARK: - Summary

    private static func summarise(
        segments: [PhaseSegment],
        events: [Input.Event],
        epochs: [Epoch],
        nights: Int,
        placementChanged: Bool,
        lowSignal: Bool
    ) -> SleepStageSummary {
        var durations: [String: TimeInterval] = [:]
        for segment in segments {
            durations[segment.phase.rawValue, default: 0] += segment.duration
        }
        let covered = segments.filter { $0.phase != .unknown }.reduce(0) { $0 + $1.duration }
        let gapSeconds = segments.filter { $0.phase == .unknown }.reduce(0) { $0 + $1.duration }
        let weighted = segments
            .filter { $0.phase != .unknown }
            .reduce(0.0) { $0 + $1.confidence * $1.duration }
        var counts: [String: Int] = [:]
        for event in events {
            counts[event.type, default: 0] += 1
        }
        let longestDeep = segments
            .filter { $0.phase == .deep }
            .map(\.duration)
            .max() ?? 0
        // Every surviving wake bout, not their total: "woke four times" and "woke
        // once for forty minutes" are different nights with the same awake seconds.
        let wakeBouts = segments
            .filter { $0.phase == .awake && $0.duration >= wakeBoutMinimum }
            .count

        return SleepStageSummary(
            durations: durations,
            coveredSeconds: covered,
            gapSeconds: gapSeconds,
            averageConfidence: covered > 0 ? weighted / covered : 0,
            usesPersonalBaseline: nights >= 3,
            placementChanged: placementChanged,
            lowSignal: lowSignal,
            eventCounts: counts,
            burstCount: epochs.reduce(0) { $0 + $1.bursts },
            longestDeepSeconds: longestDeep,
            awakeEpisodes: wakeBouts
        )
    }

    // MARK: - Motion strip

    /// Downsampled to at most `maximumMotionBuckets`, never bridging a gap, so the
    /// strip stays cheap to draw at full-night zoom without claiming data it has not
    /// got.
    private static func motionBuckets(_ epochs: [Epoch]) -> [MotionBucket] {
        let data = epochs.filter { $0.count >= minimumEpochSamples }
        guard !data.isEmpty else { return [] }
        let scale = max(percentile(data.map(\.mean).sorted(), 0.95), 0.01)
        let stride = max(1, Int(ceil(Double(data.count) / Double(maximumMotionBuckets))))

        var buckets: [MotionBucket] = []
        var chunk: [Epoch] = []
        func flush() {
            guard let first = chunk.first, let last = chunk.last else { return }
            let mean = chunk.map(\.mean).reduce(0, +) / Double(chunk.count)
            buckets.append(MotionBucket(
                start: first.start,
                end: last.end,
                intensity: min(1, mean / scale),
                isBurst: chunk.contains { $0.bursts > 0 }
            ))
            chunk.removeAll(keepingCapacity: true)
        }
        for epoch in data {
            if let last = chunk.last, epoch.start.timeIntervalSince(last.end) > 1 {
                flush()
            }
            chunk.append(epoch)
            if chunk.count >= stride { flush() }
        }
        flush()
        return buckets
    }

    // MARK: - Degraded night

    private static func degraded(
        start: Date,
        end: Date,
        events: [Input.Event],
        baseline: PhaseBaseline?,
        now: Date
    ) -> Result {
        var counts: [String: Int] = [:]
        for event in events { counts[event.type, default: 0] += 1 }
        let duration = max(0, end.timeIntervalSince(start))
        let summary = SleepStageSummary(
            durations: [SleepPhase.unknown.rawValue: duration],
            coveredSeconds: 0,
            gapSeconds: duration,
            averageConfidence: 0,
            usesPersonalBaseline: (baseline?.nights ?? 0) >= 3,
            placementChanged: false,
            lowSignal: false,
            eventCounts: counts,
            burstCount: 0,
            longestDeepSeconds: 0,
            // No segments, so no wake bouts: `nil` (not counted), never 0.
            awakeEpisodes: nil
        )
        return Result(
            segments: [PhaseSegment(start: start, end: end, phase: .unknown, confidence: 0)],
            motion: [],
            gaps: duration > 0 ? [ChartGap(start: start, end: end)] : [],
            summary: summary,
            learnedBaseline: nil,
            placementChanged: false
        )
    }

    // MARK: - Arithmetic

    private static func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    static func median(_ values: [Double]) -> Double {
        percentile(values.sorted(), 0.5)
    }

    /// Nearest-rank percentile on a **sorted** array. No interpolation: the numbers
    /// here are sensor counts, and a synthetic half-step would look like precision.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let rank = Int((clamp(p) * Double(sorted.count - 1)).rounded())
        return sorted[min(max(rank, 0), sorted.count - 1)]
    }
}
