import Foundation

/// The reply validator — the app's actual security boundary.
///
/// The system prompt *asks* the model to answer in one shape; this is what enforces it.
/// The key set is closed (an invented key is an error, not a field to ignore), citations
/// are filtered against what was sent, and everything that reaches the UI has been
/// through the sanitiser. All of it is framework-free, so none of it needs a simulator.
///
///     swiftc -parse-as-library -O -o /tmp/verify-parse \
///       scripts/verify-analysis-parse.swift \
///       ios/SleepTracker/Services/AnalysisEngine.swift \
///       ios/SleepTracker/Services/ProviderClient.swift \
///       ios/SleepTracker/Services/PayloadBuilder.swift \
///       ios/SleepTracker/Services/LLMSettings.swift \
///       ios/SleepTracker/Services/AudioFeatures.swift \
///       ios/SleepTracker/Models/SleepSession.swift && /tmp/verify-parse
@main
struct VerifyAnalysisParse {
    static var failures = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    /// True when the validator refuses the reply for the expected reason.
    static func rejects(_ raw: String, mentioning needle: String, allowed: Set<Int> = [1]) -> Bool {
        do {
            _ = try AnalysisEngine.parse(raw, allowed: allowed, model: "test-model")
            return false
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return text.localizedCaseInsensitiveContains(needle)
        }
    }

    static let good = """
    {
      "summary": "A quiet night with one talking episode.",
      "quality_score": 7,
      "confidence": 0.6,
      "findings": [
        {"label": "Some talking", "detail": "Short speech near 01:10.", "confidence": 0.8, "event_ids": [1]}
      ],
      "recommendations": ["Keep the room cool."]
    }
    """

    static func main() {
        // The happy path.
        do {
            let analysis = try AnalysisEngine.parse(good, allowed: [1], model: "test-model")
            check("a valid reply parses", analysis.qualityScore == 7 && analysis.confidence == 0.6)
            check("findings survive", analysis.findings.count == 1 && analysis.findings[0].label == "Some talking")
            check("recommendations survive", analysis.recommendations == ["Keep the room cool."])
            check("the model is recorded", analysis.model == "test-model")
        } catch {
            check("a valid reply parses", false, "\(error)")
        }

        // Models like to wrap JSON in fences even when told not to. A fence *at the
        // start* is tolerated; prose before it is not — the reply contract is "one JSON
        // object", and the one retry exists to say so in the model's own words.
        do {
            let fenced = "```json\n" + good + "\n```"
            let analysis = try AnalysisEngine.parse(fenced, allowed: [1], model: "m")
            check("a reply that starts with a fence parses", analysis.qualityScore == 7)
        } catch {
            check("a reply that starts with a fence parses", false, "\(error)")
        }
        check("prose before the fence is refused",
              rejects("Here you go:\n```json\n" + good + "\n```", mentioning: "JSON"))

        // Closed key set: extra keys are an error, not something to ignore.
        let extraKey = """
        {"summary":"s","quality_score":5,"confidence":0.5,"findings":[],"recommendations":[],"debug":"x"}
        """
        check("an extra key is refused", rejects(extraKey, mentioning: "unexpected keys"))
        let missingKey = """
        {"summary":"s","quality_score":5,"confidence":0.5,"findings":[]}
        """
        check("a missing key is refused", rejects(missingKey, mentioning: "missing keys"))

        // Ranges, not just types.
        let highQuality = """
        {"summary":"s","quality_score":11,"confidence":0.5,"findings":[],"recommendations":[]}
        """
        check("quality 11 is refused", rejects(highQuality, mentioning: "quality_score"))
        let zeroQuality = """
        {"summary":"s","quality_score":0,"confidence":0.5,"findings":[],"recommendations":[]}
        """
        check("quality 0 is refused", rejects(zeroQuality, mentioning: "quality_score"))
        let overConfident = """
        {"summary":"s","quality_score":5,"confidence":1.5,"findings":[],"recommendations":[]}
        """
        check("confidence 1.5 is refused", rejects(overConfident, mentioning: "confidence"))
        let emptySummary = """
        {"summary":"","quality_score":5,"confidence":0.5,"findings":[],"recommendations":[]}
        """
        check("an empty summary is refused", rejects(emptySummary, mentioning: "summary"))
        check("prose is refused", rejects("Looks like a good night!", mentioning: "JSON"))

        // A citation to an event that was never sent is dropped, not remapped.
        let fabricated = """
        {"summary":"s","quality_score":5,"confidence":0.5,
         "findings":[{"label":"l","detail":"d","confidence":0.5,"event_ids":[1,9,42]}],
         "recommendations":[]}
        """
        do {
            let analysis = try AnalysisEngine.parse(fabricated, allowed: [1, 2], model: "m")
            check("a fabricated citation is dropped",
                  analysis.findings[0].eventIDs == [1],
                  "eventIDs \(analysis.findings[0].eventIDs)")
        } catch {
            check("a fabricated citation is dropped", false, "\(error)")
        }

        // Everything that reaches the UI goes through the sanitiser.
        let hostile = """
        {"summary":"A night \\u202Edesrever","quality_score":5,"confidence":0.5,
         "findings":[{"label":"snor\\u200Bing","detail":"d","confidence":0.5,"event_ids":[]}],
         "recommendations":[]}
        """
        do {
            let analysis = try AnalysisEngine.parse(hostile, allowed: [1], model: "m")
            check("a bidi override in the summary is stripped",
                  !analysis.summary.unicodeScalars.contains { $0.value == 0x202E },
                  "summary \(analysis.summary.debugDescription)")
            check("a zero-width character in a label is stripped",
                  analysis.findings[0].label == "snoring",
                  "label \(analysis.findings[0].label.debugDescription)")
        } catch {
            check("hostile text is sanitised", false, "\(error)")
        }

        // The raw reply is kept for audit, but capped: a runaway model must not fill the disk.
        let longSummary = String(repeating: "x", count: 6_000)
        let long = """
        {"summary":"\(longSummary)","quality_score":5,"confidence":0.5,"findings":[],"recommendations":[]}
        """
        do {
            let analysis = try AnalysisEngine.parse(long, allowed: [], model: "m")
            check("the summary is capped", analysis.summary.count <= 2_000, "\(analysis.summary.count)")
            check("the raw reply is capped at 4 kB", analysis.rawReply.count <= AnalysisEngine.maximumRAWCharacters,
                  "\(analysis.rawReply.count)")
        } catch {
            check("a very long reply is capped", false, "\(error)")
        }

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        if failures > 0 { exit(1) }
    }
}
