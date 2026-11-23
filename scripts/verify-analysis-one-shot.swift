import Foundation

/// One analysis per night — eligibility, the durable record and the two guards.
///
/// The Sleep screen's card and the analysis entry point must not be able to disagree
/// about whether a night is already analysed, and a repeat invocation must come back
/// with the stored result *before* anything is enriched, built or sent. This harness
/// drives the real `AnalysisOneShot` and the real `AnalysisStore` against a temporary
/// tree, with a spy standing in for the provider, and asserts what the report asked for:
///
///   * a finished night with no stored analysis is eligible;
///   * a successful analysis makes it ineligible — the card and its slot are gone;
///   * a *fresh* instance (the relaunch path) still sees it;
///   * a programmatic repeat spends no inference at all;
///   * a rapid duplicate of the *same* night is refused while it is in flight, and a
///     *different* night is not blocked by it;
///   * a failed attempt is not a completed analysis — it leaves the night eligible and
///     releases the in-flight guard, so the existing retry still runs.
///
///     swiftc -parse-as-library -O -o /tmp/verify-one-shot \
///       scripts/verify-analysis-one-shot.swift \
///       ios/SleepTracker/Services/AnalysisOneShot.swift \
///       ios/SleepTracker/Services/AnalysisStore.swift \
///       ios/SleepTracker/Services/JSONFileStore.swift \
///       ios/SleepTracker/Services/AnalysisEngine.swift \
///       ios/SleepTracker/Services/ProviderClient.swift \
///       ios/SleepTracker/Services/TransportPolicy.swift \
///       ios/SleepTracker/Services/RequestBudget.swift \
///       ios/SleepTracker/Services/PayloadBuilder.swift \
///       ios/SleepTracker/Services/LLMSettings.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift \
///       ios/SleepTracker/Services/ClipLocator.swift \
///       ios/SleepTracker/Services/AppPaths.swift \
///       ios/SleepTracker/Services/StableHash.swift \
///       ios/SleepTracker/Models/SleepSession.swift && /tmp/verify-one-shot
@main
struct VerifyAnalysisOneShot {
    static var failures = 0
    static var checks = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        checks += 1
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label)\(detail.isEmpty ? "" : " — \(detail)")")
        }
    }

    /// Stands in for `AnalysisEngine.run` + the provider call. It counts how many times
    /// inference was actually started — that count is the quota the report is about.
    @MainActor
    final class SpyProvider {
        private(set) var calls = 0
        private var parked: CheckedContinuation<Void, Never>?
        /// When true the first call parks until `release()`, so the test can knock on the
        /// door a second time while the first run is genuinely in flight.
        var holds = false
        let answer: SessionAnalysis

        init(answer: SessionAnalysis) { self.answer = answer }

        func run() async throws -> SessionAnalysis {
            calls += 1
            if holds, parked == nil {
                await withCheckedContinuation { parked = $0 }
            }
            return answer
        }

        func release() {
            parked?.resume()
            parked = nil
        }
    }

    static func analysis(_ summary: String) -> SessionAnalysis {
        SessionAnalysis(
            summary: summary,
            qualityScore: 7,
            confidence: 0.6,
            findings: [],
            recommendations: [],
            model: "spy",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            rawReply: "{}"
        )
    }

    static func stored(_ analysis: SessionAnalysis) -> StoredAnalysis {
        StoredAnalysis(analysis: analysis, payloadJSON: "{}", promptFingerprint: "spy")
    }

    @MainActor
    static func main() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("sleep-one-shot-\(UUID().uuidString)", isDirectory: true)
        let analysisDirectory = root.appendingPathComponent("Analysis", isDirectory: true)
        try? fm.createDirectory(at: analysisDirectory, withIntermediateDirectories: true)

        let night = UUID()
        let otherNight = UUID()
        let gate = AnalysisOneShot(directory: analysisDirectory)

        // 1. Initial eligibility: a finished night with nothing stored is offered once.
        check("an un-analysed night has no stored result", gate.storedAnalysis(for: night) == nil)
        check("an un-analysed night is eligible", !gate.isAnalyzed(night))

        // 2. Success → the card is gone, decided by the *stored* analysis.
        let firstAnalysis = analysis("first")
        let spy = SpyProvider(answer: firstAnalysis)
        let firstOutcome = try? await gate.runOnce(sessionID: night) { try await spy.run() }
        check("the first call runs the inference once", spy.calls == 1)
        check("the first call reports that it ran", firstOutcome == .ran(firstAnalysis),
              "got \(String(describing: firstOutcome))")
        // Exactly what the manager does after a successful provider reply: store it
        // through the real store, keyed by the session id.
        AnalysisStore.save(stored(firstAnalysis), for: night, in: analysisDirectory)
        check("a stored analysis makes the night ineligible — card gone", gate.isAnalyzed(night))
        check("the stored result is the one that was written",
              gate.storedAnalysis(for: night) == firstAnalysis)

        // 3. Reload → still gone. A relaunch builds a new gate over the same tree.
        let relaunched = AnalysisOneShot(directory: analysisDirectory)
        check("a fresh instance still sees the stored analysis", relaunched.isAnalyzed(night))

        // 4. Programmatic repeat: returns the stored result, spends nothing.
        let repeatSpy = SpyProvider(answer: analysis("must never run"))
        let repeatOutcome = try? await relaunched.runOnce(sessionID: night) { try await repeatSpy.run() }
        check("a programmatic repeat spends no inference", repeatSpy.calls == 0,
              "inference ran \(repeatSpy.calls)×")
        check("a programmatic repeat returns the stored result",
              repeatOutcome == .alreadyStored(firstAnalysis),
              "got \(String(describing: repeatOutcome))")

        // 5. Rapid duplicate of the same night, while that night is in flight.
        let duplicateNight = UUID()
        let slowSpy = SpyProvider(answer: analysis("slow"))
        slowSpy.holds = true
        let inFlight = Task { @MainActor in
            try await gate.runOnce(sessionID: duplicateNight) { try await slowSpy.run() }
        }
        var spins = 0
        while slowSpy.calls == 0, spins < 10_000 {
            spins += 1
            await Task.yield()
        }
        check("the first trigger reached inference", slowSpy.calls == 1)

        var duplicateRefused = false
        do {
            _ = try await gate.runOnce(sessionID: duplicateNight) { try await slowSpy.run() }
        } catch {
            duplicateRefused = true
        }
        check("a rapid duplicate of the same night is refused", duplicateRefused)
        check("the duplicate spends no inference", slowSpy.calls == 1, "inference ran \(slowSpy.calls)×")
        check("an in-flight night is not treated as analysed", !gate.isAnalyzed(duplicateNight))

        // 6. A different night is not blocked by the one in flight.
        let otherSpy = SpyProvider(answer: analysis("other"))
        let otherOutcome = try? await gate.runOnce(sessionID: otherNight) { try await otherSpy.run() }
        check("a different night is still eligible while another is in flight",
              otherOutcome == .ran(analysis("other")), "got \(String(describing: otherOutcome))")
        check("the different night's inference ran once", otherSpy.calls == 1)

        slowSpy.release()
        let slowOutcome = try? await inFlight.value
        check("the in-flight run finishes with its own result", slowOutcome == .ran(analysis("slow")),
              "got \(String(describing: slowOutcome))")
        check("the in-flight guard is released after a success", gate.nightsInFlight.isEmpty,
              "still in flight: \(gate.nightsInFlight)")

        // 7. A failed attempt is not a completed analysis — the retry path stays open.
        let failingNight = UUID()
        let retryGate = AnalysisOneShot(directory: analysisDirectory)
        var attempts = 0
        do {
            _ = try await retryGate.runOnce(sessionID: failingNight) {
                attempts += 1
                throw AnalysisError.provider("the provider timed out")
            }
        } catch {
            check("the failure is reported to the caller", true)
        }
        check("a failed run leaves the night eligible", !retryGate.isAnalyzed(failingNight))
        check("a failed run leaves no stored result", retryGate.storedAnalysis(for: failingNight) == nil)
        check("a failed run releases the in-flight guard", retryGate.nightsInFlight.isEmpty,
              "still in flight: \(retryGate.nightsInFlight)")

        let retryOutcome = try? await retryGate.runOnce(sessionID: failingNight) {
            attempts += 1
            return analysis("retry")
        }
        check("the retry after a failure runs inference again", attempts == 2, "attempts: \(attempts)")
        check("the retry returns its own result", retryOutcome == .ran(analysis("retry")),
              "got \(String(describing: retryOutcome))")

        // 8. A damaged file is not a successful analysis: the weaker claim still wins.
        let damagedNight = UUID()
        try? Data(repeating: 0x7B, count: 40).write(
            to: analysisDirectory.appendingPathComponent("\(damagedNight.uuidString).json")
        )
        check("an unreadable analysis file does not make the night eligible-as-done",
              !gate.isAnalyzed(damagedNight))
        check("an unreadable analysis file is reported as unknown, not analysed",
              AnalysisStore.presence(in: analysisDirectory, for: damagedNight) == .unknown)

        try? fm.removeItem(at: root)

        if failures == 0 {
            print("\nALL PASS — analysis one-shot (\(checks) checks)")
            exit(0)
        } else {
            print("\nFAIL — \(failures) of \(checks) checks failed")
            exit(1)
        }
    }
}
