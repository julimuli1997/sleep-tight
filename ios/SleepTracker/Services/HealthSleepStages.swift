import Foundation
import HealthKit

enum HealthSleepError: LocalizedError {
    case notEnabled
    case unavailable
    case denied(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notEnabled:
            return "This build has no HealthKit entitlement. On a free Apple ID that capability cannot be "
                + "signed — the chart works without it."
        case .unavailable:
            return "Apple Health is not available on this device."
        case .denied(let detail):
            return "Apple Health refused read access: \(detail)"
        case .failed(let detail):
            return "Apple Health could not be read: \(detail)"
        }
    }
}

/// Read-only Apple Health sleep stages — a diagnostic overlay, never a claim.
///
/// This is **not** part of the estimate. It exists to answer one private question:
/// "how far off is this phone's guess?" Apple's stages come from another device (a
/// Watch, or a third-party app) and are rendered as a thin comparison line.
///
/// **Why it ships switched off.** HealthKit needs the
/// `com.apple.developer.healthkit` entitlement, which a free Apple ID (Personal Team)
/// cannot provision: the device build fails at signing. The code therefore compiles
/// in every build and only runs when `SleepTightHealthKitEnabled` is true in
/// Info.plist *and* the entitlement is present. See `docs/insights.md` for the
/// two-line change a paid team makes.
enum HealthSleepStages {
    /// Set to `true` in Info.plist only together with the HealthKit entitlement; a
    /// flip without the entitlement would crash on the first HealthKit call.
    static var isEnabledInBuild: Bool {
        Bundle.main.object(forInfoDictionaryKey: "SleepTightHealthKitEnabled") as? Bool == true
    }

    static var isAvailable: Bool {
        isEnabledInBuild && HKHealthStore.isHealthDataAvailable()
    }

    /// Stages overlapping `range`, clipped to it and merged into runs.
    ///
    /// `PhaseSegment.confidence` is set to 1 there because the chart's phase marks
    /// read it as opacity — the overlay's own marks are drawn at a fixed weight, so
    /// the number is never shown as "our confidence".
    static func segments(for range: ClosedRange<Date>) async throws -> [PhaseSegment] {
        guard isEnabledInBuild else { throw HealthSleepError.notEnabled }
        guard HKHealthStore.isHealthDataAvailable(),
              let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)
        else { throw HealthSleepError.unavailable }

        let store = HKHealthStore()
        do {
            try await store.requestAuthorization(toShare: Set<HKSampleType>(), read: [type])
        } catch {
            throw HealthSleepError.denied(error.localizedDescription)
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: range.lowerBound,
            end: range.upperBound,
            options: []
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: type, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )

        let samples: [HKCategorySample]
        do {
            samples = try await descriptor.result(for: store)
        } catch {
            throw HealthSleepError.failed(error.localizedDescription)
        }

        var segments: [PhaseSegment] = []
        for sample in samples {
            guard let phase = phase(for: sample.value) else { continue }
            let start = max(sample.startDate, range.lowerBound)
            let end = min(sample.endDate, range.upperBound)
            guard end > start else { continue }
            if var last = segments.last, last.phase == phase,
               abs(last.end.timeIntervalSince(start)) < 1 {
                last = PhaseSegment(start: last.start, end: end, phase: phase, confidence: 1)
                segments[segments.count - 1] = last
            } else {
                segments.append(PhaseSegment(start: start, end: end, phase: phase, confidence: 1))
            }
        }
        return segments
    }

    /// One HealthKit sleep value as one of our phases. Kept separate and pure so the
    /// mapping is reviewable without a device: `inBed` is not a phase and an unknown
    /// value is not guessed.
    static func phase(for value: Int) -> SleepPhase? {
        guard let analysis = HKCategoryValueSleepAnalysis(rawValue: value) else { return nil }
        switch analysis {
        case .awake:
            return .awake
        case .asleepCore, .asleepUnspecified:
            return .light
        case .asleepDeep:
            return .deep
        case .asleepREM:
            return .rem
        case .inBed:
            return nil
        @unknown default:
            return nil
        }
    }
}
